// SPDX-License-Identifier: GPL-3.0-only
//
//  OrganizerAPIClient.swift
//  Shared transport and wire formats for the Home Screen organizer.
//

import Foundation

enum OrganizerAPIProtocol: String, Codable, CaseIterable {
    case automatic, chatCompletions, responses

    var title: String {
        switch self {
        case .automatic: return L("Auto Detect")
        case .chatCompletions: return "Chat Completions"
        case .responses: return "Responses API"
        }
    }
}

private typealias APIObject = [String: Any]

private struct OrganizerEndpoint {
    let base: URL
    let prefersResponses: Bool

    init(_ raw: String) throws {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: value),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            throw HomeOrganizerError.api(L("Invalid API URL."))
        }
        // Keep provider-specific prefixes (e.g. /api/v1 and /v1beta/openai).
        var path = components.percentEncodedPath.split(separator: "/").map(String.init)
        // A bare host defaults to v1. An explicit unversioned route stays unversioned.
        if path.isEmpty { path = ["v1"] }
        prefersResponses = path.last == "responses"
        if path.suffix(2) == ["chat", "completions"] {
            path.removeLast(2)
        } else if prefersResponses || path.last == "models" {
            path.removeLast()
        }
        while path.suffix(2) == ["v1", "v1"] { path.removeLast() }
        components.percentEncodedPath = "/" + path.joined(separator: "/")
        guard let url = components.url else { throw HomeOrganizerError.api(L("Invalid API URL.")) }
        base = url
    }
}

// A provider may echo credentials, request text or images in any error field.
// Only surface known error codes and local descriptions, never the response body.
private struct OrganizerServiceError: LocalizedError {
    let status: Int
    let code: String
    let detail: String
    let unsupportedEndpoint: Bool

    init(status: Int, error: APIObject) {
        self.status = status
        let value = (error["code"] as? String ?? error["type"] as? String ?? "").lowercased()
        let message = (error["message"] as? String ?? "").lowercased()
        let disabled = ["chat_completions_disabled", "responses_disabled", "responses_api_disabled",
                        "unsupported_endpoint", "endpoint_not_found", "unsupported_protocol"]
        let wrongRoute = disabled.contains(value) || message.contains("chat_completions_disabled")
            || message.contains("use /v1/responses") || message.contains("use /v1/chat/completions")
        let modelError = ["model_not_found", "invalid_model", "model_not_supported"].contains(value)
            || (message.contains("model") && (message.contains("not found") || message.contains("does not exist")))
        let missingRoute = status == 405 || status == 501 || (status == 404 &&
            (value.isEmpty || ["not_found", "not_found_error"].contains(value)))
        unsupportedEndpoint = !modelError && (missingRoute || (wrongRoute && [200, 400, 404, 422].contains(status)))
        code = disabled.contains(value) ? value : ""
        if status == 401 || value == "invalid_api_key" {
            detail = L("Authentication failed. Check the API Key.")
        } else if status == 403 {
            detail = L("Access denied. Check provider and model permissions.")
        } else if status == 429 || value == "insufficient_quota" {
            detail = L("Rate limit or quota exceeded. Check your balance or try later.")
        } else if modelError {
            detail = L("Model unavailable. Check the model ID and access.")
        } else if unsupportedEndpoint || status == 404 {
            detail = L("Endpoint unavailable. Check the Base URL and API protocol.")
        } else if status >= 500 {
            detail = L("The API service is unavailable. Try again later.")
        } else {
            detail = L("Request rejected. Check the model, API protocol and input.")
        }
    }

    var errorDescription: String? {
        [status >= 400 ? "HTTP \(status)" : "", code, detail].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct OrganizerAPIClient {
    struct Prompt {
        let instructions: String
        var history: [(role: String, text: String)] = []
        let message: String
        var images: [Data] = []

        fileprivate func body(model: String, api: OrganizerAPIProtocol) -> APIObject {
            let responses = api == .responses
            var turns: [APIObject] = history.map { ["role": $0.role, "content": $0.text] }
            if images.isEmpty {
                turns.append(["role": "user", "content": message])
            } else {
                var parts: [APIObject] = [["type": responses ? "input_text" : "text", "text": message]]
                for image in images {
                    let url = "data:image/jpeg;base64,\(image.base64EncodedString())"
                    if responses {
                        parts.append(["type": "input_image", "image_url": url])
                    } else {
                        parts.append(["type": "image_url", "image_url": ["url": url]])
                    }
                }
                turns.append(["role": "user", "content": parts])
            }
            if responses {
                // Explicit history keeps multi-turn requests independent of server-side storage.
                return ["model": model, "stream": true, "store": false,
                        "instructions": instructions, "input": turns]
            }
            turns.insert(["role": "system", "content": instructions], at: 0)
            var body: APIObject = ["model": model, "messages": turns, "stream": true]
            let name = model.lowercased()
            if !name.contains("reasoner") && !["o1", "o3", "o4", "gpt-5", "gpt-6"].contains(where: name.hasPrefix) {
                body["temperature"] = 0.3
            }
            return body
        }
    }

    struct Reply {
        let api: OrganizerAPIProtocol
        let text: String
        let reasoning: String
    }

    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    private func request(_ url: URL, key: String, timeout: TimeInterval) throws -> URLRequest {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isNewline }) else {
            throw HomeOrganizerError.api(L("Enter Base URL and API Key first."))
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw HomeOrganizerError.api(L("Invalid API response."))
        }
        if !(200...299).contains(http.statusCode) {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? APIObject ?? [:]
            throw OrganizerServiceError(status: http.statusCode, error: object["error"] as? APIObject ?? object)
        }
    }

    func fetchModels(config: OrganizerAPIConfig) async throws -> [String] {
        let url = try OrganizerEndpoint(config.baseURL).base.appendingPathComponent("models")
        let req = try request(url, key: config.apiKey, timeout: 20)
        let (data, response) = try await session.data(for: req)
        try check(response, data: data)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? APIObject else {
            throw HomeOrganizerError.api(L("Could not parse model list."))
        }
        if let error = obj["error"] as? APIObject { throw OrganizerServiceError(status: 200, error: error) }
        guard let models = obj["data"] as? [APIObject] else {
            throw HomeOrganizerError.api(L("Could not parse model list."))
        }
        let ids = models.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }.sorted()
        guard !ids.isEmpty else { throw HomeOrganizerError.api(L("No models returned by server.")) }
        return ids
    }

    func testConnection(config: OrganizerAPIConfig) async throws -> OrganizerAPIProtocol {
        let prompt = Prompt(instructions: "Reply with OK only.", message: "Connection test")
        return try await send(config: config, prompt: prompt, timeout: 45).api
    }

    func send(config: OrganizerAPIConfig, prompt: Prompt, timeout: TimeInterval = 150,
              onUpdate: @escaping @Sendable (String, String) -> Void = { _, _ in }) async throws -> Reply {
        guard config.isConfigured else {
            throw HomeOrganizerError.api(L("Configure API Base URL, API Key and Model first."))
        }
        let endpoint = try OrganizerEndpoint(config.baseURL)
        let first: OrganizerAPIProtocol = config.apiProtocol == .automatic
            ? (endpoint.prefersResponses ? .responses : .chatCompletions) : config.apiProtocol
        do {
            return try await post(first, endpoint: endpoint, config: config, prompt: prompt,
                                  timeout: timeout, onUpdate: onUpdate)
        } catch let error as OrganizerServiceError where config.apiProtocol == .automatic && error.unsupportedEndpoint {
            try Task.checkCancellation()
            return try await post(first == .responses ? .chatCompletions : .responses,
                                  endpoint: endpoint, config: config, prompt: prompt,
                                  timeout: timeout, onUpdate: onUpdate)
        }
    }

    private func post(_ api: OrganizerAPIProtocol, endpoint: OrganizerEndpoint, config: OrganizerAPIConfig,
                      prompt: Prompt, timeout: TimeInterval,
                      onUpdate: @escaping @Sendable (String, String) -> Void) async throws -> Reply {
        try Task.checkCancellation()
        let url = endpoint.base.appendingPathComponent(api == .responses ? "responses" : "chat/completions")
        var req = try request(url, key: config.apiKey, timeout: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        req.httpBody = try JSONSerialization.data(withJSONObject: prompt.body(model: model, api: api))
        let (bytes, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var data = Data()
            for try await byte in bytes.prefix(65536) { data.append(byte) }
            try check(response, data: data)
        }
        try check(response, data: Data())
        var decoder = OrganizerReplyDecoder(api: api)
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if try decoder.consume(line, onUpdate: onUpdate) { break }
        }
        try Task.checkCancellation()
        return try decoder.finish()
    }
}

// URLSession.AsyncBytes.lines also handles proxies that ignore stream=true and send JSON.
private struct OrganizerReplyDecoder {
    let api: OrganizerAPIProtocol
    private var text = ""
    private var reasoning = ""
    private var plainJSON = ""
    private var sawSSE = false
    private var completed = false
    private var eventName = ""

    // Per-part state avoids repeating deltas when a done or completed event includes the full text.
    private struct Part: Hashable, Comparable {
        let output: Int
        let content: Int
        static func < (lhs: Part, rhs: Part) -> Bool {
            (lhs.output, lhs.content) < (rhs.output, rhs.content)
        }
    }
    private var parts: [Part: String] = [:]

    init(api: OrganizerAPIProtocol) { self.api = api }

    private var invalid: HomeOrganizerError { .api(L("Invalid API response.")) }
    private var incomplete: HomeOrganizerError { .api(L("The reply was incomplete. Try fewer pages or check the output limit.")) }
    private var refused: HomeOrganizerError { .api(L("The model declined the request. Try changing the instructions.")) }

    private func object(_ string: String) throws -> APIObject {
        guard let value = try? JSONSerialization.jsonObject(with: Data(string.utf8)) as? APIObject else {
            throw invalid
        }
        return value
    }

    private func checkError(_ obj: APIObject) throws {
        if let error = obj["error"] as? APIObject {
            let service = OrganizerServiceError(status: 200, error: error)
            // Once output has started it is unsafe to replay the request automatically.
            if !parts.isEmpty || !text.isEmpty || !reasoning.isEmpty { throw HomeOrganizerError.api(service.detail) }
            throw service
        }
        if obj["error"] is String { throw invalid }
    }

    mutating func consume(_ line: String, onUpdate: (String, String) -> Void) throws -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value.hasPrefix(":") || value.hasPrefix("id:") || value.hasPrefix("retry:") { return false }
        if value.hasPrefix("event:") {
            eventName = String(value.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            sawSSE = true
            return false
        }
        guard value.hasPrefix("data:") else {
            if !sawSSE { plainJSON += line + "\n" }
            return false
        }
        sawSSE = true
        let data = String(value.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        if data == "[DONE]" {
            if api == .chatCompletions { completed = true }
            return true
        }
        if data.isEmpty { return false }
        let obj = try object(data)
        try checkError(obj)
        let type = obj["type"] as? String ?? eventName
        eventName = ""
        if type == "error" {
            throw HomeOrganizerError.api(OrganizerServiceError(status: 200, error: obj).detail)
        }
        if api == .chatCompletions {
            try readChat(obj, streaming: true)
        } else {
            let part = Part(output: obj["output_index"] as? Int ?? 0, content: obj["content_index"] as? Int ?? 0)
            switch type {
            case "response.output_text.delta":
                guard let delta = obj["delta"] as? String else { throw invalid }
                parts[part, default: ""] += delta
            case "response.output_text.done":
                if let full = obj["text"] as? String { parts[part] = full }
            case "response.reasoning_summary_text.delta":
                reasoning += obj["delta"] as? String ?? ""
            case "response.refusal.delta", "response.refusal.done":
                throw refused
            case "response.incomplete", "response.cancelled":
                throw incomplete
            case "response.failed":
                let response = obj["response"] as? APIObject ?? obj
                try checkError(response)
                throw invalid
            case "response.completed":
                try readResponse(obj["response"] as? APIObject ?? obj)
                completed = true
                return true
            default:
                // Ignore progress, tool calls and reasoning items when building the plan.
                return false
            }
            text = parts.keys.sorted().compactMap { parts[$0] }.joined()
        }
        let split = HomeOrganizerStore.extractThinking(from: text, explicitReasoning: reasoning)
        onUpdate(split.reasoning, split.cleanContent)
        return false
    }

    private mutating func readChat(_ obj: APIObject, streaming: Bool) throws {
        guard let choice = (obj["choices"] as? [APIObject])?.first else {
            if streaming { return } // e.g. usage-only chunks
            throw invalid
        }
        switch choice["finish_reason"] as? String {
        case "stop": completed = true
        case "length": throw incomplete
        case "content_filter": throw refused
        default: break
        }
        if let message = (choice["delta"] ?? choice["message"]) as? APIObject {
            if let refusal = message["refusal"] as? String, !refusal.isEmpty { throw refused }
            reasoning += message["reasoning_content"] as? String ?? message["reasoning"] as? String ?? ""
            text += message["content"] as? String ?? ""
        }
    }

    private mutating func readResponse(_ response: APIObject) throws {
        try checkError(response)
        if let status = response["status"] as? String, status != "completed" { throw incomplete }
        var result = ""
        var summaries: [String] = []
        for item in response["output"] as? [APIObject] ?? [] {
            switch item["type"] as? String {
            case "reasoning":
                for part in item["summary"] as? [APIObject] ?? [] where part["type"] as? String == "summary_text" {
                    if let summary = part["text"] as? String { summaries.append(summary) }
                }
            case "message":
                guard (item["role"] as? String ?? "assistant") == "assistant" else { continue }
                if let status = item["status"] as? String, status != "completed" { throw incomplete }
                for part in item["content"] as? [APIObject] ?? [] {
                    if part["type"] as? String == "refusal" { throw refused }
                    if part["type"] as? String == "output_text", let piece = part["text"] as? String {
                        result += piece
                    }
                }
            case "output_text":
                result += item["text"] as? String ?? ""
            default: continue
            }
        }
        if !summaries.isEmpty { reasoning = summaries.joined(separator: "\n") }
        if result.isEmpty { result = response["output_text"] as? String ?? "" }
        if !result.isEmpty { text = result }
    }

    mutating func finish() throws -> OrganizerAPIClient.Reply {
        if !sawSSE {
            let obj = try object(plainJSON)
            try checkError(obj)
            if api == .responses { try readResponse(obj) } else { try readChat(obj, streaming: false) }
        } else if !completed {
            // A closed connection or a finished text part alone does not finalize a stream.
            throw incomplete
        }
        let split = HomeOrganizerStore.extractThinking(from: text, explicitReasoning: reasoning)
        guard !split.cleanContent.isEmpty else { throw HomeOrganizerError.api(L("No final text returned by the model.")) }
        return .init(api: api, text: split.cleanContent, reasoning: split.reasoning)
    }
}

// SPDX-License-Identifier: GPL-3.0-only
// Run from the project root with python3 scripts/test-organizer.py.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

func L(_ key: String) -> String { key }
enum IconThemeStore {
    static func friendlyName(for name: String) -> String { name }
}

enum Hotd0g {
    static var files: [String: Data] = [:]
    static func grant(_ path: String) throws {}
    static func ensureDirectory(_ path: String) throws {}
    static func readOptional(_ path: String) throws -> Data? { files[path] }
    static func writeCreating(_ path: String, _ data: Data) throws { files[path] = data }
    static func remove(_ path: String) throws { files[path] = nil }
    static func fileExists(_ path: String) -> Bool { files[path] != nil }
    static func modificationDate(_ path: String) -> Date? { nil }
}

struct FixtureBytes {
    let data: Data
    var lines: AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { stream in
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                stream.yield(String(line))
            }
            stream.finish()
        }
    }
    func prefix(_ count: Int) -> AsyncThrowingStream<UInt8, Error> {
        AsyncThrowingStream { stream in
            for byte in data.prefix(count) { stream.yield(byte) }
            stream.finish()
        }
    }
}

final class FixtureSession {
    static let shared = FixtureSession()
    var requests = [URLRequest]()
    var fixtures: [(Int, String)] = []

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        precondition(!fixtures.isEmpty, "Unexpected request")
        let (status, payload) = fixtures.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(payload.utf8), response)
    }

    func bytes(for request: URLRequest) async throws -> (FixtureBytes, URLResponse) {
        let (data, response) = try await data(for: request)
        return (FixtureBytes(data: data), response)
    }
}

@main
struct Suite {
    typealias Object = [String: Any]
    static let base = "https://api.xingchiapi.com/v1"
    static let model = "gpt-6.3-astra"
    static let credential = UUID().uuidString
    static let ok = #"{"status":"completed","output_text":"OK"}"#
    static let chatOK = #"{"choices":[{"message":{"content":"OK"}}]}"#
    static let disabled = #"{"error":{"code":"chat_completions_disabled","message":"use /v1/responses"}}"#
    static var checks = 0

    static func check(_ passed: Bool, _ description: String, line: Int = #line) {
        precondition(passed, "Check failed on line \(line) — \(description)")
        checks += 1
    }

    static func config(_ api: OrganizerAPIProtocol, _ url: String = base) -> OrganizerAPIConfig {
        OrganizerAPIConfig(baseURL: url, apiKey: credential, model: model, apiProtocol: api)
    }

    static func json(_ obj: Object) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    static func body(_ req: URLRequest) throws -> Object {
        check(req.httpMethod == "POST", "method")
        check(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(credential)", "bearer header")
        check(req.value(forHTTPHeaderField: "Content-Type") == "application/json", "content type")
        check(!String(decoding: req.httpBody!, as: UTF8.self).contains(credential), "no credential in body")
        return try JSONSerialization.jsonObject(with: req.httpBody!) as! Object
    }

    static func expectError(_ fragment: String, _ action: () async throws -> Void) async {
        do {
            try await action()
            preconditionFailure("Expected failure — \(fragment)")
        } catch {
            check(!error.localizedDescription.contains(credential), "error privacy")
            check(error.localizedDescription.contains(fragment), "expected \(fragment)")
        }
    }

    static func endpoints() async throws {
        let session = FixtureSession()
        let store = HomeOrganizerStore(apiClient: OrganizerAPIClient(session: session))
        let legacy = try json(["apiKey": credential, "baseURL": base, "model": model, "stylePrompt": "旧配置"])
        let previous = try JSONDecoder().decode(OrganizerAPIConfig.self, from: Data(legacy.utf8))
        check(previous.apiProtocol == .automatic && previous.stylePrompt == "旧配置" && previous.apiKey == credential, "legacy config")
        for api in OrganizerAPIProtocol.allCases {
            let data = try JSONEncoder().encode(config(api))
            check(try JSONDecoder().decode(OrganizerAPIConfig.self, from: data) == config(api), "config round trip")
        }
        for (input, expected) in [("https://api.xingchiapi.com", base), (" \n\(base)/v1// ", base),
                                  (base + "/chat/completions/", base), (base + "/responses", base), (base + "/models/", base),
                                  ("https://example.com/api/v1/", "https://example.com/api/v1"),
                                  ("https://example.com/chat/completions", "https://example.com"),
                                  ("https://example.com/responses", "https://example.com"),
                                  ("https://example.com/models", "https://example.com"),
                                  ("https://example.com/v1beta/openai", "https://example.com/v1beta/openai")] {
            session.fixtures = [(200, #"{"data":[{"id":"b"},{"id":"a"}]}"#)]
            let models = try await store.fetchModels(config: config(.responses, input))
            let req = session.requests.last!
            check(req.url!.absoluteString == expected + "/models" && req.httpMethod == "GET", "normalized model URL")
            check(models == ["a", "b"], "model list order")
        }
        for (url, payload) in [("https://example.com/chat/completions", chatOK), ("https://example.com/responses", ok)] {
            session.fixtures = [(200, payload)]
            _ = try await store.testConnection(config: config(.automatic, url))
            check(session.requests.last?.url?.absoluteString == url, "preserve explicit unversioned routes")
        }
        let count = session.requests.count
        for url in ["bad", "ftp://example.com", "https://user@example.com", base + "?token=bad", base + "#bad"] {
            await expectError("Invalid API URL") { _ = try await store.testConnection(config: config(.automatic, url)) }
        }
        var empty = config(.responses)
        empty.apiKey = "  "
        await expectError("Configure API") { _ = try await store.testConnection(config: empty) }
        check(count == session.requests.count, "invalid config cannot send")
        session.fixtures = [(200, #"{"data":[]}"#), (200, "bad data")]
        await expectError("No models") { _ = try await store.fetchModels(config: previous) }
        await expectError("parse model list") { _ = try await store.fetchModels(config: previous) }
        print("PASS  Settings migration, model discovery and Base URL normalization")
    }

    static func protocols() async throws {
        let session = FixtureSession()
        let client = OrganizerAPIClient(session: session)
        let prompt = OrganizerAPIClient.Prompt(instructions: "system", history: [("user", "before"), ("assistant", "answer")],
                                               message: "分类", images: [Data([1, 2, 3])])
        session.fixtures = [(400, disabled), (200, ok)]
        var automatic = config(.automatic, base + "/v1/")
        automatic.model = "gpt-4o-mini"
        let result = try await client.send(config: automatic, prompt: prompt)
        check(result.text == "OK" && result.api == .responses, "automatic recovery from disabled Chat")
        check(session.requests.map { $0.url!.absoluteString } == [base + "/chat/completions", base + "/responses"], "one retry")
        let chat = try body(session.requests[0])
        let responses = try body(session.requests[1])
        check(chat["temperature"] as? Double == 0.3 && chat["input"] == nil, "Chat request")
        let messages = chat["messages"] as! [Object]
        check(messages.first?["role"] as? String == "system" && messages.first?["content"] as? String == "system", "Chat system")
        let image = "data:image/jpeg;base64,AQID"
        let oldParts = messages.last!["content"] as! [Object]
        check(oldParts[0]["type"] as? String == "text" && (oldParts[1]["image_url"] as? Object)?["url"] as? String == image, "Chat image")
        check(responses["messages"] == nil && responses["instructions"] as? String == "system", "Responses instructions")
        check(responses["temperature"] == nil && responses["store"] as? Bool == false && responses["stream"] as? Bool == true, "Responses options")
        let turns = responses["input"] as! [Object]
        check(turns.compactMap { $0["role"] as? String } == ["user", "assistant", "user"], "history roles")
        let newParts = turns.last!["content"] as! [Object]
        check(newParts[0]["type"] as? String == "input_text" && newParts[0]["text"] as? String == "分类", "Responses text")
        check(newParts[1]["type"] as? String == "input_image" && newParts[1]["image_url"] as? String == image, "Responses image")
        session.requests = []
        session.fixtures = [(400, disabled), (200, ok), (200, chatOK), (404, ""), (200, chatOK)]
        await expectError("chat_completions_disabled") { _ = try await client.testConnection(config: config(.chatCompletions)) }
        check(session.requests.count == 1, "manual mode never switches")
        check(try await client.testConnection(config: config(.responses)) == .responses, "explicit Responses")
        let test = try body(session.requests.last!)
        let probe = test["input"] as! [Object]
        check(test["model"] as? String == model && probe.count == 1 && probe[0]["content"] as? String == "Connection test", "private probe")
        check(session.requests.last!.timeoutInterval == 45, "test timeout")
        check(try await client.testConnection(config: config(.automatic)) == .chatCompletions, "legacy Chat")
        check(try await client.testConnection(config: config(.automatic, base + "/responses/")) == .chatCompletions, "reverse fallback")
        check(session.requests.map { $0.url!.path } == ["/v1/chat/completions", "/v1/responses", "/v1/chat/completions", "/v1/responses", "/v1/chat/completions"], "switches")
        print("PASS  Chat, Responses, multimodal requests, connection test and protocol switching")
    }

    static func replies() async throws {
        let session = FixtureSession()
        let client = OrganizerAPIClient(session: session)
        let prompt = OrganizerAPIClient.Prompt(instructions: "system", message: "hello")
        let plain = #"{"status":"completed","output":[{"type":"reasoning","summary":[{"type":"summary_text","text":"摘要"}]},{"type":"function_call","arguments":"ignore"},{"type":"message","role":"assistant","content":[{"type":"output_text","text":"你"},{"type":"output_text","text":"好"}]}],"output_text":"你好"}"#
        let stream = """
        : ping
        event: response.reasoning_summary_text.delta
        data: {"delta":"摘要"}
        data: {"type":"response.output_text.delta","delta":"好","output_index":2}
        data: {"type":"response.output_text.delta","delta":"你","output_index":1}
        data: {"type":"response.output_text.done","text":"你","output_index":1}
        data: {"type":"response.completed","response":{"status":"completed"}}
        """
        let chatStream = """
        data: {"choices":[{"delta":{"reasoning_content":"摘要"}}]}
        data: {"choices":[{"delta":{"content":"你"}}]}
        data: {"choices":[{"delta":{"content":"好"},"finish_reason":"stop"}]}
        data: {"choices":[]}
        data: [DONE]
        """
        let final = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"你\"}\ndata: {\"type\":\"response.completed\",\"response\":\(plain)}"
        for (api, input) in [(OrganizerAPIProtocol.responses, plain), (.responses, stream), (.responses, final),
                             (.chatCompletions, chatStream), (.chatCompletions, #"{"choices":[{"message":{"content":"<think>摘要</think>你好"}}]}"#)] {
            session.fixtures = [(200, input)]
            let reply = try await client.send(config: config(api), prompt: prompt)
            check(reply.text == "你好" && reply.reasoning == "摘要", "separate reasoning and ordered final content")
        }
        let chatDelta = #"data: {"choices":[{"delta":{"content":"OK"}}]}"#
        for ending in ["data: [DONE]", #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#] {
            session.fixtures = [(200, chatDelta + "\n\n" + ending)]
            check(try await client.testConnection(config: config(.chatCompletions)) == .chatCompletions, "Chat end marker")
        }
        let leak = try json(["error": ["message": credential, "code": credential]])
        let partial = #"data: {"type":"response.output_text.done","text":"partial"}"#
        let errors: [(OrganizerAPIProtocol, Int, String, String)] = [
            (.chatCompletions, 200, chatDelta, "incomplete"),
            (.automatic, 401, leak, "Authentication"), (.automatic, 403, leak, "Access denied"),
            (.automatic, 429, leak, "quota"), (.automatic, 500, leak, "unavailable"),
            (.automatic, 400, leak, "HTTP 400"), (.automatic, 404, #"{"error":{"code":"model_not_found"}}"#, "Model unavailable"),
            (.responses, 200, leak, "Request rejected"), (.responses, 200, "bad JSON", "Invalid API"),
            (.responses, 200, #"{"status":"incomplete","output_text":"partial"}"#, "incomplete"),
            (.responses, 200, #"{"output":[{"type":"reasoning","summary":[]}]}"#, "No final text"),
            (.responses, 200, #"{"output":[{"type":"message","content":[{"type":"refusal"}]}]}"#, "declined"),
            (.responses, 200, partial + "\ndata: [DONE]", "incomplete"),
            (.responses, 200, partial + "\ndata: {\"type\":\"response.incomplete\"}", "incomplete"),
            (.responses, 200, #"data: {"type":"response.failed","response":{"error":{"code":"invalid_api_key"}}}"#, "Authentication"),
            (.responses, 200, #"data: {"type":"error","code":"insufficient_quota"}"#, "quota"),
            (.responses, 200, "data: {", "Invalid API"),
            (.chatCompletions, 200, #"{"choices":[{"finish_reason":"length","message":{"content":"partial"}}]}"#, "incomplete"),
            (.automatic, 200, "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\ndata: \(disabled)", "Endpoint unavailable")
        ]
        for (api, status, payload, fragment) in errors {
            session.fixtures = [(status, payload)]
            await expectError(fragment) { _ = try await client.send(config: config(api), prompt: prompt) }
        }
        print("PASS  JSON and SSE replies, reasoning summaries, refusals, truncated replies and safe errors")
    }

    static func batch() async throws {
        let session = FixtureSession()
        let store = HomeOrganizerStore(apiClient: OrganizerAPIClient(session: session))
        let ids = (1...148).map { "com.example.app\($0)" }
        var pages: [[Any]] = stride(from: 0, to: ids.count, by: 22).map { Array(ids[$0..<min(ids.count, $0 + 22)]) }
        pages[pages.count - 1].append(["gridSize": "small", "id": "widget"])
        let selected = Array(pages.indices)
        pages.append(["other.page"])
        let plist: Object = ["iconLists": pages, "buttonBar": ["test.dock"]]
        let original = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let path = "/private/var/mobile/Library/SpringBoard/IconState.plist"
        let desired = "/private/var/mobile/Library/SpringBoard/DesiredIconState.plist"
        Hotd0g.files = [path: original, desired: original]
        let before = try store.scanPages()
        let apps = try store.collectApps(on: selected, includeFolders: true)
        check(apps.map(\.bundleID) == ids, "148 source apps")
        let history = [OrganizerChatMessage(isUser: true, text: "先分类"),
                       OrganizerChatMessage(isUser: false, text: "好的", reasoning: "private reasoning"),
                       OrganizerChatMessage(isUser: false, text: "private failure", isError: true)]
        func ask(_ text: String, api: OrganizerAPIProtocol = .responses, streamed: Bool = false) async throws -> (String, OrganizerPlan?, [String]) {
            let reply: Object = api == .responses ? ["output": [["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]]]] : ["choices": [["message": ["content": text]]]]
            if streamed {
                let delta = try json(["type": "response.output_text.delta", "delta": String(text.prefix(50))])
                let end = try json(["type": "response.completed", "response": reply])
                session.fixtures = [(200, "data: \(delta)\n\ndata: \(end)\n\n")]
            } else {
                session.fixtures = [(200, try json(reply))]
            }
            let result = try await store.requestAIOrganize(config: config(api), selectedPages: selected, apps: apps,
                                                            history: history, userMessage: "请整理", widgetPageNumbers: [7]) { _, _ in }
            return (result.reply, result.plan, result.options)
        }
        let folders: [Object] = stride(from: 1, through: ids.count, by: 8).map { ["name": "组\($0)", "apps": Array($0...min($0 + 7, ids.count))] }
        let planText = try json(["reply": "已分类", "action": "group", "dissolveFolders": true, "folders": folders])
        let (reply, maybePlan, _) = try await ask(planText)
        let plan = maybePlan!
        let req = try body(session.requests.first!)
        check(req["instructions"] as? String == HomeOrganizerStore.defaultStylePrompt + "\n\n" + HomeOrganizerStore.fixedProtocol, "style and fixed protocol")
        let input = req["input"] as! [Object]
        let context = input[0]["content"] as! String
        check(context.contains("148. com.example.app148 (com.example.app148)") && context.contains("第 7 页"), "context numbering and widget note")
        check(input.count == 5 && input.last?["content"] as? String == "请整理" && !String(describing: input).contains("private"), "history privacy")
        check(reply == "已分类" && plan.folders.count == 19 && plan.remainingLoose.isEmpty, "19 folders")
        check(plan.folders.flatMap(\.apps).map(\.bundleID).sorted() == ids.sorted(), "all 148 exactly once")
        let preview = HomeOrganizerStore.simulatePreviewPages(plan: plan, currentPages: before)
        check(preview.map(\.totalApps).reduce(0, +) == 148 && preview.map(\.widgetCount).reduce(0, +) == 1, "preview only covers selected pages and retains widget")
        let (_, legacy, _) = try await ask(planText, api: .chatCompletions)
        check(legacy?.folders.flatMap(\.apps).map(\.bundleID).sorted() == ids.sorted(), "same 148 over Chat")
        let (_, streamed, _) = try await ask(planText, streamed: true)
        check(streamed?.folders.count == 19 && streamed?.folders.flatMap(\.apps).map(\.bundleID).sorted() == ids.sorted(), "same 148 over Responses SSE")
        let badIndexes = #"{"action":"group","folders":[{"name":"123456789012345","apps":[0,1,1,"2",-9223372036854775808,149,"x"]},{"name":"dup","apps":[1]}]}"#
        let (_, sanitized, _) = try await ask(badIndexes)
        check(sanitized?.folders.first?.name.count == 12 && sanitized?.folders.count == 1, "sanitize folders")
        check(sanitized?.folders.first?.apps.count == 2 && sanitized?.remainingLoose.count == 146, "invalid and omitted app indices")
        for raw in ["{bad}", "hello", #"{"action":"other"}"#, #"{"action":"group","folders":[]}"#] {
            check(try await ask(raw).1 == nil, "invalid or conversational reply has no plan")
        }
        check(try await ask(#"{"action":"none","options":["a",""," b "]}"#).2 == ["a", "b"], "quick replies")
        check(try await ask(#"{"action":"sort","descending":true}"#).1?.descending == true, "sort")
        check(try await ask(#"{"action":"dissolve"}"#).1?.dissolveFolders == true, "dissolve")
        check(Hotd0g.files[path] == original && !store.hasOriginalBackup, "no write before explicit apply")
        let snapshot = try store.saveSnapshot(name: "before", log: { _ in })
        try store.applyPlan(plan, log: { _ in })
        let after = try store.scanPages()
        let all = try store.collectApps(on: Array(after.indices), includeFolders: true)
        check(all.map(\.bundleID).sorted() == (ids + ["other.page"]).sorted(), "exact app multiset after apply")
        check(after.map(\.folderCount).reduce(0, +) == 19 && after.map(\.widgetCount).reduce(0, +) == 1, "applied folders and widget")
        let written = Hotd0g.files[path]!
        let layout = try PropertyListSerialization.propertyList(from: written, options: [], format: nil) as! Object
        check(layout["buttonBar"] as? [String] == ["test.dock"] && (layout["iconLists"] as! [[Any]]).last as? [String] == ["other.page"], "Dock and unselected page")
        check(written != original && Hotd0g.files[desired] == written, "synced layout")
        check(store.hasOriginalBackup && store.loadSnapshots().contains { $0.isAuto }, "original and auto backup")
        try store.restoreSnapshot(snapshot, log: { _ in })
        check(Hotd0g.files[path] == original, "snapshot restoration")
        try store.applyPlan(plan, log: { _ in })
        try store.restoreOriginal(log: { _ in })
        check(Hotd0g.files[path] == original && Hotd0g.files[desired] == original, "original restoration")
        print("PASS  148 apps in 19 folders on both protocols, JSON checks, preview, apply, backup and restore in memory")
    }

    static func main() async throws {
        try await endpoints()
        try await protocols()
        try await replies()
        try await batch()
        print("PASS  \(checks) checks, no network or device access")
    }
}

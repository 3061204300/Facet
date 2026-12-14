// SPDX-License-Identifier: GPL-3.0-only
//
//  HomeOrganizerTool.swift
//  AI & local Home Screen organizer UI with native iOS 26+ Liquid Glass,
//  reasoning/thinking display, mandatory plan preview, and in-place timestamped backups.
//

import SwiftUI
import PhotosUI

struct HomeOrganizerTool: View {
    @EnvironmentObject private var model: HomeOrganizerModel
    @EnvironmentObject private var app: AppModel

    @State private var promptDraft = ""
    @State private var showAPISettings = false
    @State private var showSnapshots = false
    @State private var showModelPicker = false
    @FocusState private var inputFocused: Bool

    // Reference images attached to the next message (vision models).
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var attachImages: [UIImage] = []

    private var selectedAppCount: Int {
        model.pages
            .filter { model.selectedPages.contains($0.index) }
            .reduce(0) { $0 + (model.includeFoldersForAI ? $1.totalApps : $1.looseApps.count) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    pageGalleryCard
                    conversationArea
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomInputBar
            }
            .onChange(of: model.messages.count) { _ in
                if let lastID = model.messages.last?.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
            .onChange(of: model.isGenerating) { generating in
                if generating {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("streaming-card", anchor: .bottom)
                    }
                }
            }
        }
        .navigationTitle(L("AI Home Organizer"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showAPISettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel(L("AI Settings"))

                Button {
                    model.refreshSnapshots()
                    showSnapshots = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .accessibilityLabel(L("Snapshots & Backup"))

                Menu {
                    Section(L("Quick Local Actions")) {
                        Button {
                            Task { await model.prepareQuickActionPreview(.sort, descending: false) }
                        } label: {
                            Label(L("Sort Apps by Name (A → Z)"), systemImage: "arrow.up")
                        }
                        .disabled(model.busy || model.selectedPages.isEmpty)

                        Button {
                            Task { await model.prepareQuickActionPreview(.sort, descending: true) }
                        } label: {
                            Label(L("Sort Apps by Name (Z → A)"), systemImage: "arrow.down")
                        }
                        .disabled(model.busy || model.selectedPages.isEmpty)

                        Button(role: .destructive) {
                            Task { await model.prepareQuickActionPreview(.dissolve) }
                        } label: {
                            Label(L("Dissolve All Folders on Selected Pages"), systemImage: "folder.badge.minus")
                        }
                        .disabled(model.busy || model.selectedPages.isEmpty)
                    }

                    Section {
                        Button {
                            Task { await model.load(force: true) }
                        } label: {
                            Label(L("Reload Home Screen"), systemImage: "arrow.clockwise")
                        }
                        .disabled(model.busy)

                        if !model.messages.isEmpty {
                            Button(role: .destructive) {
                                model.messages.removeAll()
                            } label: {
                                Label(L("Clear Conversation"), systemImage: "trash")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task { await model.load() }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .background(
            Color.clear.sheet(isPresented: $showAPISettings) {
                OrganizerAPISettingsSheet()
                    .environmentObject(model)
            }
        )
        .background(
            Color.clear.sheet(isPresented: $showSnapshots) {
                OrganizerSnapshotsSheet()
                    .environmentObject(model)
            }
        )
        .background(
            Color.clear.sheet(isPresented: $showModelPicker) {
                ModelPickerSheet(openSettings: {
                    showModelPicker = false
                    showAPISettings = true
                })
                .environmentObject(model)
            }
        )
        .background(
            Color.clear.sheet(item: $model.previewingPlan) { plan in
                OrganizerPlanPreviewSheet(plan: plan, currentPages: model.pages) {
                    model.previewingPlan = nil
                    Task { await model.applyPlan(plan) }
                }
            }
        )
        .background(
            Color.clear.alert(Brand.name, isPresented: Binding(
                get: { model.alertMessage != nil },
                set: { if !$0 { model.alertMessage = nil; model.suggestRespring = false } }
            )) {
                if model.suggestRespring {
                    Button(L("Refresh SpringBoard")) {
                        model.alertMessage = nil
                        model.suggestRespring = false
                        app.respring()
                    }
                    Button(L("Later"), role: .cancel) {
                        model.alertMessage = nil
                        model.suggestRespring = false
                    }
                } else {
                    Button(L("OK")) { model.alertMessage = nil }
                }
            } message: {
                Text(model.alertMessage ?? "")
            }
        )
    }

    // MARK: - Miniature Home Screen Page Gallery

    private var pageGalleryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Text(L("Pages to Organize"))
                        .font(.subheadline.weight(.semibold))
                    if !model.pages.isEmpty {
                        Text("· \(String(format: L("%d apps"), selectedAppCount))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !model.pages.isEmpty {
                    Button(model.selectedPages.count == model.pages.count ? L("Clear") : L("Select All")) {
                        withAnimation(.snappy(duration: 0.18)) {
                            if model.selectedPages.count == model.pages.count {
                                model.selectedPages.removeAll()
                            } else {
                                model.selectedPages = Set(model.pages.map(\.index))
                            }
                        }
                    }
                    .font(.caption.weight(.medium))
                    .facetGlassButton()
                    .controlSize(.mini)
                }
            }

            if model.pages.isEmpty {
                Text(L("No Home Screen pages found."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    FacetGlassContainer(spacing: 12) {
                        HStack(spacing: 12) {
                            ForEach(model.pages) { page in
                                let selected = model.selectedPages.contains(page.index)
                                Button {
                                    withAnimation(.snappy(duration: 0.18)) {
                                        if selected {
                                            model.selectedPages.remove(page.index)
                                        } else {
                                            model.selectedPages.insert(page.index)
                                        }
                                    }
                                } label: {
                                    MiniHomePageCard(page: page, isSelected: selected)
                                        .id(page)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                    }
                }
            }

            Divider()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Include apps inside existing folders"))
                        .font(.footnote)
                    Text(L("Dock icons, widgets, and unselected pages are never modified."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: $model.includeFoldersForAI)
                    .labelsHidden()
            }
        }
        .padding(14)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    // MARK: - Conversation & Empty States

    @ViewBuilder
    private var conversationArea: some View {
        if !model.apiConfig.isConfigured && model.messages.isEmpty && !model.isGenerating {
            apiSetupCard
        } else if model.messages.isEmpty && !model.isGenerating {
            emptyPromptSuggestions
        } else {
            VStack(spacing: 12) {
                ForEach(model.messages) { msg in
                    messageRow(msg)
                        .id(msg.id)
                }
                if model.isGenerating {
                    streamingCard
                        .id("streaming-card")
                }
            }
        }
    }

    private var apiSetupCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .facetGlassSurface(cornerRadius: 13)

            VStack(spacing: 4) {
                Text(L("Connect an AI Model"))
                    .font(.subheadline.weight(.semibold))
                Text(L("Supports DeepSeek, OpenAI, OpenRouter, Gemini, or any OpenAI-compatible endpoint."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                showAPISettings = true
            } label: {
                Text(L("Configure API"))
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 6)
            }
            .facetGlassButton(prominent: true)
            .padding(.top, 2)
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private var emptyPromptSuggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L("Suggestions"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showAPISettings = true
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 5, height: 5)
                        Text(model.apiConfig.model)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .facetGlassCapsule(interactive: true)
                }
                .buttonStyle(.plain)
            }

            FacetGlassContainer(spacing: 8) {
                VStack(spacing: 8) {
                    ForEach([
                        L("Group apps by category"),
                        L("Keep at most 6 folders"),
                        L("Group social & tools only"),
                    ], id: \.self) { preset in
                        Button {
                            Task { await model.sendPrompt(preset) }
                        } label: {
                            HStack {
                                Text(preset)
                                    .font(.footnote)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .facetGlassSurface(cornerRadius: 14, interactive: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.isGenerating || model.selectedPages.isEmpty)
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func messageRow(_ msg: OrganizerChatMessage) -> some View {
        if msg.isUser {
            HStack {
                Spacer(minLength: 48)
                Text(msg.text)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .facetGlassSurface(cornerRadius: 16)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let reasoning = msg.reasoning, !reasoning.isEmpty {
                    ThinkingView(reasoning: reasoning, isLive: false, seconds: msg.thinkingSeconds)
                }

                if msg.isError {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        Text(msg.text)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                } else {
                    Text(msg.text)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }

                if let plan = msg.plan {
                    planCard(plan)
                }

                if !msg.options.isEmpty {
                    optionChips(msg.options)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
    }

    /// Tappable quick-reply chips offered by the model; a tap sends it as the next turn.
    private func optionChips(_ options: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            ForEach(options, id: \.self) { opt in
                Button {
                    guard !model.isGenerating else { return }
                    Task { await model.sendPrompt(opt) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                        Text(opt)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .facetGlassSurface(cornerRadius: 12, interactive: true)
                }
                .buttonStyle(.plain)
                .disabled(model.isGenerating)
            }
            Text(L("Tap an option, or type your own."))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func planCard(_ plan: OrganizerPlan) -> some View {
        let previewPages = HomeOrganizerStore.simulatePreviewPages(plan: plan, currentPages: model.pages)
        return VStack(alignment: .leading, spacing: 10) {
            Divider()

            if !previewPages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "rectangle.3.group")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(L("New Layout Preview"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(previewPages) { page in
                                MiniHomePageCard(page: page, isSelected: true, showCheckmark: false, showsIconCount: true)
                                    .id(page)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if !plan.folders.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(plan.folders.prefix(8)) { folder in
                        HStack(spacing: 6) {
                            Image(systemName: "folder")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(folder.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text("\(folder.apps.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .facetGlassSurface(cornerRadius: 9)
                    }
                }
                if plan.folders.count > 8 {
                    Text(String(format: L("+%d more folders"), plan.folders.count - 8))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text(plan.summaryText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.previewingPlan = plan
                } label: {
                    Label(L("Preview & Apply"), systemImage: "eye")
                        .font(.caption.weight(.semibold))
                }
                .facetGlassButton(prominent: true)
                .controlSize(.small)
                .disabled(model.busy)
            }
        }
    }

    private var streamingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.streamingReasoning.isEmpty {
                ThinkingView(
                    reasoning: model.streamingReasoning,
                    isLive: true,
                    seconds: model.thinkingElapsed
                )
            }

            if model.streamingReasoning.isEmpty || !model.streamingText.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("AI is planning your layout…"))
                            .font(.footnote.weight(.medium))
                        if !model.streamingText.isEmpty {
                            Text(String(model.streamingText.suffix(100)))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                }
            }
        }
        .padding(14)
        .facetGlassSurface(cornerRadius: 16)
    }

    // MARK: - Floating Liquid Glass Bottom Input Bar

    // Resting = not focused, no draft, no attachments: one compact line. Otherwise the card grows.
    private var composerExpanded: Bool {
        inputFocused || !promptDraft.isEmpty || !attachImages.isEmpty
    }

    private var canSend: Bool {
        !promptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isGenerating
    }

    private var bottomInputBar: some View {
        FacetGlassContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                if !attachImages.isEmpty {
                    attachmentStrip
                }

                TextField(L("Describe how to organize your Home Screen…"), text: $promptDraft, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(composerExpanded ? (3...8) : (1...1))
                    .focused($inputFocused)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, composerExpanded ? 0 : 44)

                if composerExpanded {
                    controlRow
                } else {
                    // One-line rest state: the field already sits above; tuck a send dot on its trailing edge.
                    EmptyView()
                }
            }
            .padding(.horizontal, composerExpanded ? 14 : 16)
            .padding(.vertical, composerExpanded ? 12 : 8)
            .overlay(alignment: .trailing) {
                if !composerExpanded {
                    sendOrStopButton
                        .padding(.trailing, 6)
                }
            }
            .facetGlassSurface(cornerRadius: composerExpanded ? 24 : 22, interactive: true)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: composerExpanded)
        .onChange(of: pickerItems) { _ in loadPickedImages() }
    }

    // MARK: Control row (+, model chip, send/stop)

    private var controlRow: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $pickerItems, maxSelectionCount: 4, matching: .images) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 34, height: 34)
                    .facetGlassCircle(interactive: true)
            }
            .buttonStyle(.plain)

            modelChip

            Spacer(minLength: 0)

            sendOrStopButton
        }
    }

    private var modelChip: some View {
        Button {
            showModelPicker = true
            if model.availableModels.isEmpty && !model.isFetchingModels {
                Task { await model.fetchModels() }
            }
        } label: {
            HStack(spacing: 5) {
                if model.isFetchingModels {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "cpu")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(modelLabel)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .facetGlassCapsule(interactive: true)
        }
        .buttonStyle(.plain)
    }

    private var modelLabel: String {
        let m = model.apiConfig.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? L("Model") : m
    }

    @ViewBuilder
    private var sendOrStopButton: some View {
        if model.isGenerating {
            Button {
                model.stopGenerating()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 40, height: 40)
                    .facetGlassCircle(interactive: true, tint: .accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Stop generating"))
            .transition(.scale.combined(with: .opacity))
        } else {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(canSend ? Color.white : Color.secondary)
                    .frame(width: 40, height: 40)
                    .facetGlassCircle(interactive: true, tint: canSend ? .accentColor : nil)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .transition(.scale.combined(with: .opacity))
        }
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(attachImages.enumerated()), id: \.offset) { idx, img in
                    ZStack(alignment: .topTrailing) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            attachImages.remove(at: idx)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.white, .black.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                        .padding(2)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .frame(height: 60)
    }

    private func send() {
        if !model.apiConfig.isConfigured {
            showAPISettings = true
            return
        }
        let text = promptDraft
        let imgs: [Data] = attachImages.compactMap { $0.jpegData(compressionQuality: 0.7) }
        promptDraft = ""
        attachImages = []
        pickerItems = []
        inputFocused = false
        Task { await model.sendPrompt(text, images: imgs) }
    }

    private func loadPickedImages() {
        let items = pickerItems
        guard !items.isEmpty else { return }
        Task {
            var loaded: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    loaded.append(img)
                }
            }
            await MainActor.run {
                attachImages.append(contentsOf: loaded)
                pickerItems = []
            }
        }
    }
}

// MARK: - Collapsible Thinking Process Block

/// Collapsible reasoning block. Default collapsed; header shows "Thinking Ns" while live and
/// "Thought for Ns" once done. Expanded + live shows only a bounded, bottom-anchored 3-line tail
/// (cheap to lay out as tokens stream); expanded + done shows the full, selectable reasoning.
private struct ThinkingView: View {
    let reasoning: String
    var isLive: Bool = false
    var seconds: Int = 0
    @State private var isExpanded = false

    private var headerText: String {
        if isLive {
            return seconds > 0 ? String(format: L("Thinking %ds"), seconds) : L("Thinking…")
        }
        return seconds > 0 ? String(format: L("Thought for %ds"), seconds) : L("Thinking Process")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.18)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if isLive {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "brain")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(headerText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                if isLive {
                    // A fixed-height window that scrolls up as tokens stream in. A bounded suffix keeps
                    // layout cheap; wordwrap + vertical-only scroll stops the text from jittering sideways.
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            Text(String(reasoning.suffix(1200)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id("reasoningTail")
                        }
                        .frame(height: 60)
                        .onChange(of: reasoning) { _ in
                            proxy.scrollTo("reasoningTail", anchor: .bottom)
                        }
                        .onAppear {
                            proxy.scrollTo("reasoningTail", anchor: .bottom)
                        }
                    }
                } else {
                    Text(reasoning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(10)
        .background(
            Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }
}

// MARK: - Miniature iPhone Home Screen Page Card

struct MiniHomePageCard: View {
    let page: HomePageSummary
    let isSelected: Bool
    var showCheckmark: Bool = true
    /// Preview mode shows icon slots ("18 图标"); the page selector shows total apps.
    var showsIconCount: Bool = false

    var body: some View {
        VStack(spacing: 6) {
            VStack(spacing: 6) {
                // Miniature Dynamic Island
                Capsule()
                    .fill(Color.primary.opacity(isSelected ? 0.24 : 0.12))
                    .frame(width: 18, height: 3.5)
                    .padding(.top, 7)

                // 4x6 Home Screen Icon/Widget Wireframe
                MiniIconGridCanvas(slots: page.slots, isSelected: isSelected)
                    .frame(width: 56, height: 86)

                Spacer(minLength: 0)

                // Miniature Dock
                HStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color.primary.opacity(isSelected ? 0.22 : 0.10))
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .padding(.bottom, 6)
            }
            .frame(width: 76, height: 136)
            .facetGlassSurface(cornerRadius: 15, interactive: showCheckmark, clear: !isSelected)
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.primary.opacity(0.50) : Color.primary.opacity(0.10),
                        lineWidth: isSelected ? 1.4 : 0.8
                    )
            )
            .opacity(isSelected ? 1.0 : 0.52)

            HStack(spacing: 3) {
                if showCheckmark {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isSelected ? .primary : .tertiary)
                }
                Text(String(format: L("Page %d"), page.index + 1))
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }

            Text(showsIconCount ? String(format: L("%d icons"), page.iconCount) : "\(page.totalApps)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.top, -4)
        }
    }
}

private struct MiniIconGridCanvas: View {
    let slots: [HomePageSlot]
    let isSelected: Bool

    var body: some View {
        Canvas { context, size in
            let cols = 4
            let rows = 6
            let gap: CGFloat = 3.5
            let cellW = (size.width - CGFloat(cols - 1) * gap) / CGFloat(cols)
            let cellH = (size.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
            let cell = min(cellW, cellH)

            var used = Array(repeating: Array(repeating: false, count: cols), count: rows)

            func place(w: Int, h: Int) -> (Int, Int)? {
                for r in 0...(rows - h) {
                    for c in 0...(cols - w) {
                        var fits = true
                        for dr in 0..<h {
                            for dc in 0..<w where used[r + dr][c + dc] {
                                fits = false
                                break
                            }
                            if !fits { break }
                        }
                        if fits {
                            for dr in 0..<h {
                                for dc in 0..<w {
                                    used[r + dr][c + dc] = true
                                }
                            }
                            return (r, c)
                        }
                    }
                }
                return nil
            }

            let appColor = Color.primary.opacity(isSelected ? 0.36 : 0.20)
            let folderFill = Color.primary.opacity(isSelected ? 0.13 : 0.08)
            let folderDot = Color.primary.opacity(isSelected ? 0.48 : 0.26)
            let widgetFill = Color.primary.opacity(isSelected ? 0.16 : 0.09)

            for slot in slots {
                switch slot {
                case .widget(let span):
                    let w = span >= 8 ? 4 : 2
                    let h = span >= 16 ? 4 : 2
                    guard let (r, c) = place(w: w, h: h) else { continue }
                    let rect = CGRect(
                        x: CGFloat(c) * (cell + gap),
                        y: CGFloat(r) * (cell + gap),
                        width: CGFloat(w) * cell + CGFloat(w - 1) * gap,
                        height: CGFloat(h) * cell + CGFloat(h - 1) * gap
                    )
                    context.fill(Path(roundedRect: rect, cornerRadius: 3.5), with: .color(widgetFill))

                case .folder(let count):
                    guard let (r, c) = place(w: 1, h: 1) else { continue }
                    let rect = CGRect(
                        x: CGFloat(c) * (cell + gap),
                        y: CGFloat(r) * (cell + gap),
                        width: cell,
                        height: cell
                    )
                    context.fill(Path(roundedRect: rect, cornerRadius: 2.8), with: .color(folderFill))
                    let dotCount = min(9, max(1, count))
                    let inset: CGFloat = 2.0
                    let inner = cell - inset * 2
                    let dotGap: CGFloat = 1.1
                    let dot = max(1.4, (inner - dotGap * 2) / 3)
                    for i in 0..<dotCount {
                        let dr = i / 3
                        let dc = i % 3
                        let dRect = CGRect(
                            x: rect.minX + inset + CGFloat(dc) * (dot + dotGap),
                            y: rect.minY + inset + CGFloat(dr) * (dot + dotGap),
                            width: dot,
                            height: dot
                        )
                        context.fill(Path(roundedRect: dRect, cornerRadius: 0.6), with: .color(folderDot))
                    }

                case .app:
                    guard let (r, c) = place(w: 1, h: 1) else { continue }
                    let rect = CGRect(
                        x: CGFloat(c) * (cell + gap),
                        y: CGFloat(r) * (cell + gap),
                        width: cell,
                        height: cell
                    )
                    context.fill(Path(roundedRect: rect, cornerRadius: 2.8), with: .color(appColor))
                }
            }
        }
    }
}

// MARK: - API Settings Sheet

private struct APIProviderPreset: Identifiable {
    let id: String
    let name: String
    let baseURL: String
    let defaultModel: String
    var apiProtocol: OrganizerAPIProtocol = .automatic
}

private let providerPresets: [APIProviderPreset] = [
    APIProviderPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", defaultModel: "deepseek-chat"),
    APIProviderPreset(id: "deepseek-r1", name: "DeepSeek R1", baseURL: "https://api.deepseek.com/v1", defaultModel: "deepseek-reasoner"),
    APIProviderPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", defaultModel: "gpt-4o-mini"),
    APIProviderPreset(id: "xingchi", name: L("Xingchi"), baseURL: "https://api.xingchiapi.com/v1",
                      defaultModel: "gpt-6.3-astra", apiProtocol: .responses),
    APIProviderPreset(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", defaultModel: "deepseek/deepseek-r1"),
    APIProviderPreset(id: "gemini", name: "Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", defaultModel: "gemini-2.5-flash"),
]

/// Big-target model picker. A plain list with checkmarks — far easier to hit than a glass Menu.
private struct ModelPickerSheet: View {
    @EnvironmentObject private var model: HomeOrganizerModel
    @Environment(\.dismiss) private var dismiss
    let openSettings: () -> Void
    @State private var search = ""

    private var filtered: [String] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.availableModels }
        return model.availableModels.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if model.availableModels.isEmpty {
                    Section {
                        if model.isFetchingModels {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(L("Fetching models…"))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Button {
                                Task { await model.fetchModels() }
                            } label: {
                                Label(L("Fetch models"), systemImage: "arrow.down.circle")
                            }
                        }
                        if let err = model.modelFetchError {
                            Text(err).font(.caption).foregroundStyle(.red)
                        }
                    }
                } else {
                    Section {
                        ForEach(filtered, id: \.self) { m in
                            Button {
                                model.apiConfig.model = m
                                model.saveAPIConfig()
                                dismiss()
                            } label: {
                                HStack {
                                    Text(m)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if m == model.apiConfig.model {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                            .font(.body.weight(.semibold))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text(String(format: L("%d models"), model.availableModels.count))
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic))
            .navigationTitle(L("Choose Model"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await model.fetchModels() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(model.isFetchingModels)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Settings"), action: openSettings)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct OrganizerAPISettingsSheet: View {
    @EnvironmentObject private var model: HomeOrganizerModel
    @Environment(\.dismiss) private var dismiss

    @State private var showKey = false
    @State private var showStylePrompt = false
    @State private var connectionTask: Task<Void, Never>?
    @State private var connectedProtocol: OrganizerAPIProtocol?
    @State private var connectionError: String?

    private func resetConnectionTest() {
        connectionTask?.cancel()
        connectionTask = nil
        connectedProtocol = nil
        connectionError = nil
    }

    private func testConnection() {
        resetConnectionTest()
        let config = model.apiConfig
        connectionTask = Task { @MainActor in
            do {
                let api = try await HomeOrganizerStore.shared.testConnection(config: config)
                guard !Task.isCancelled, config == model.apiConfig else { return }
                connectedProtocol = api
            } catch {
                guard !Task.isCancelled, config == model.apiConfig else { return }
                connectionError = error.localizedDescription
            }
            connectionTask = nil
        }
    }

    private var connectionTestSection: some View {
        Section {
            Button(action: testConnection) {
                HStack {
                    Label(L("Test Connection"), systemImage: "network")
                    Spacer()
                    if connectionTask != nil { ProgressView().controlSize(.small) }
                }
            }
            .disabled(connectionTask != nil)
            if let api = connectedProtocol {
                Label(L("Connection successful") + " · " + api.title, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
            } else if let error = connectionError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } footer: {
            Text(L("Sends a short request without your app list or photos. Provider fees may apply."))
        }
    }

    private func isPresetActive(_ preset: APIProviderPreset) -> Bool {
        let base = model.apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let curModel = model.apiConfig.model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if preset.id == "deepseek-r1" {
            return base.hasPrefix(preset.baseURL.lowercased()) && curModel == "deepseek-reasoner"
        }
        if preset.id == "deepseek" {
            return base.hasPrefix(preset.baseURL.lowercased()) && curModel != "deepseek-reasoner"
        }
        return base.hasPrefix(preset.baseURL.lowercased())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("Provider Preset")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        FacetGlassContainer(spacing: 8) {
                            HStack(spacing: 8) {
                                ForEach(providerPresets) { preset in
                                    let active = isPresetActive(preset)
                                    Button {
                                        if URL(string: model.apiConfig.baseURL)?.host?.lowercased() != URL(string: preset.baseURL)?.host?.lowercased() {
                                            model.apiConfig.apiKey = ""
                                            showKey = false
                                        }
                                        model.apiConfig.baseURL = preset.baseURL
                                        model.apiConfig.model = preset.defaultModel
                                        model.apiConfig.apiProtocol = preset.apiProtocol
                                        model.availableModels = []
                                        model.modelFetchError = nil
                                    } label: {
                                        Text(preset.name)
                                            .font(.footnote.weight(active ? .semibold : .regular))
                                            .foregroundStyle(active ? Color.white : .primary)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .facetGlassCapsule(
                                                interactive: true,
                                                clear: !active,
                                                tint: active ? .accentColor : nil
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }

                Section(L("OpenAI-Compatible API")) {
                    Picker(L("API Protocol"), selection: $model.apiConfig.apiProtocol) {
                        ForEach(OrganizerAPIProtocol.allCases, id: \.self) { api in
                            Text(api.title).tag(api)
                        }
                    }
                    TextField("Base URL", text: $model.apiConfig.baseURL)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    HStack {
                        Group {
                            if showKey {
                                TextField("API Key", text: $model.apiConfig.apiKey)
                            } else {
                                SecureField("API Key", text: $model.apiConfig.apiKey)
                            }
                        }
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        if !model.apiConfig.apiKey.isEmpty {
                            Button {
                                showKey.toggle()
                            } label: {
                                Image(systemName: showKey ? "eye.slash" : "eye")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section {
                    HStack {
                        TextField(L("Model ID"), text: $model.apiConfig.model)
                            .font(.subheadline.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button {
                            Task { await model.fetchModels() }
                        } label: {
                            if model.isFetchingModels {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label(L("Fetch Models"), systemImage: "arrow.triangle.2.circlepath")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        .facetGlassButton()
                        .controlSize(.small)
                        .disabled(model.isFetchingModels)
                    }

                    if let err = model.modelFetchError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if !model.availableModels.isEmpty {
                        if model.availableModels.count <= 10 {
                            ForEach(model.availableModels, id: \.self) { id in
                                Button {
                                    model.apiConfig.model = id
                                } label: {
                                    HStack {
                                        Text(id)
                                            .font(.footnote.monospaced())
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if model.apiConfig.model == id {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                        }
                                    }
                                }
                            }
                        } else {
                            NavigationLink {
                                OrganizerModelPickerView(
                                    models: model.availableModels,
                                    selectedModel: $model.apiConfig.model
                                )
                            } label: {
                                HStack {
                                    Text(String(format: L("Choose from %d models"), model.availableModels.count))
                                    Spacer()
                                    Text(model.apiConfig.model)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                } header: {
                    Text(L("Model"))
                }

                connectionTestSection

                Section {
                    DisclosureGroup(L("Organizing Style Prompt"), isExpanded: $showStylePrompt) {
                        TextEditor(text: $model.apiConfig.stylePrompt)
                            .frame(minHeight: 150)
                            .font(.footnote)
                        Button(L("Reset Default Style Prompt")) {
                            model.apiConfig.stylePrompt = HomeOrganizerStore.defaultStylePrompt
                        }
                        .font(.footnote)
                    }
                } footer: {
                    Text(L("Customize how AI names and groups folders. Safety rules and JSON format are always enforced automatically."))
                }
            }
            .onChange(of: model.apiConfig) { _ in resetConnectionTest() }
            .onDisappear { resetConnectionTest() }
            .navigationTitle(L("AI Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) {
                        model.saveAPIConfig()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct OrganizerModelPickerView: View {
    let models: [String]
    @Binding var selectedModel: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return models }
        return models.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        List(filtered, id: \.self) { id in
            Button {
                selectedModel = id
                dismiss()
            } label: {
                HStack {
                    Text(id)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.primary)
                    Spacer()
                    if selectedModel == id {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(L("Model"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Snapshots & In-Place Backups Sheet

private struct OrganizerSnapshotsSheet: View {
    @EnvironmentObject private var model: HomeOrganizerModel
    @Environment(\.dismiss) private var dismiss

    @State private var showSaveSnapshot = false
    @State private var snapshotName = ""
    @State private var confirmRestoreOriginal = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        snapshotName = ""
                        showSaveSnapshot = true
                    } label: {
                        Label(L("Save Current Layout Snapshot"), systemImage: "plus.circle")
                    }
                    .disabled(model.busy)
                } footer: {
                    Text(L("Every layout change is automatically backed up in-place inside SpringBoard's directory, surviving app deletion and reinstall."))
                }

                if !model.snapshots.isEmpty {
                    Section(L("Snapshots & Operation Backups")) {
                        ForEach(model.snapshots) { snap in
                            SnapshotRestoreRow(
                                snap: snap,
                                dateText: Self.dateFormatter.string(from: snap.createdAt),
                                busy: model.busy
                            ) {
                                dismiss()
                                Task { await model.restoreSnapshot(snap) }
                            } onDelete: {
                                model.deleteSnapshot(snap)
                            }
                        }
                    }
                }

                if model.hasOriginalBackup {
                    Section {
                        Button(role: .destructive) {
                            confirmRestoreOriginal = true
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(L("Restore Original Layout"), systemImage: "arrow.uturn.backward")
                                if let dt = model.originalBackupDate {
                                    Text(Self.dateFormatter.string(from: dt))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(model.busy)
                        .confirmationDialog(L("Restore original Home Screen layout?"), isPresented: $confirmRestoreOriginal, titleVisibility: .visible) {
                            Button(L("Restore"), role: .destructive) {
                                dismiss()
                                Task { await model.restoreOriginal() }
                            }
                            Button(L("Cancel"), role: .cancel) {}
                        }
                    }
                }
            }
            .navigationTitle(L("Snapshots & Backup"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
            .alert(L("Save Layout Snapshot"), isPresented: $showSaveSnapshot) {
                TextField(L("Snapshot name"), text: $snapshotName)
                Button(L("Save")) {
                    let n = snapshotName
                    snapshotName = ""
                    Task { await model.saveSnapshot(name: n) }
                }
                Button(L("Cancel"), role: .cancel) { snapshotName = "" }
            }
        }
    }
}

struct SnapshotRestoreRow: View {
    let snap: LayoutSnapshot
    let dateText: String
    let busy: Bool
    let onRestore: () -> Void
    let onDelete: () -> Void
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(snap.name)
                    .font(.subheadline.weight(.medium))
                Text("\(dateText) · " + String(format: L("%d pages · %d apps"), snap.pageCount, snap.appCount))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("Restore")) {
                confirm = true
            }
            .font(.footnote.weight(.medium))
            .facetGlassButton()
            .controlSize(.small)
            .disabled(busy)
            .confirmationDialog(snap.name, isPresented: $confirm, titleVisibility: .visible) {
                Button(L("Restore"), action: onRestore)
                Button(L("Cancel"), role: .cancel) {}
            }
        }
        .swipeActions {
            Button(role: .destructive, action: onDelete) {
                Label(L("Delete"), systemImage: "trash")
            }
        }
    }
}

// MARK: - Mandatory Plan Preview & Confirm Sheet

private struct OrganizerPlanPreviewSheet: View {
    let plan: OrganizerPlan
    let currentPages: [HomePageSummary]
    let onConfirmApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var previewPages: [HomePageSummary] {
        HomeOrganizerStore.simulatePreviewPages(plan: plan, currentPages: currentPages)
    }

    var body: some View {
        NavigationStack {
            List {
                if !previewPages.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            FacetGlassContainer(spacing: 12) {
                                HStack(spacing: 12) {
                                    ForEach(previewPages) { page in
                                        MiniHomePageCard(page: page, isSelected: true, showCheckmark: false, showsIconCount: true)
                                            .id(page)
                                    }
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 4)
                            }
                        }
                    } header: {
                        Text(L("New Layout Preview"))
                    } footer: {
                        Text(L("Current layout will be backed up in-place automatically before applying."))
                    }
                }

                if !plan.folders.isEmpty {
                    ForEach(plan.folders) { folder in
                        Section("\(folder.name) (\(folder.apps.count))") {
                            ForEach(folder.apps) { app in
                                HStack {
                                    Text(app.displayName)
                                    Spacer()
                                    Text(app.bundleID)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if !plan.remainingLoose.isEmpty {
                    let title = plan.action == .sort
                        ? plan.summaryText
                        : String(format: L("Unchanged / Loose (%d)"), plan.remainingLoose.count)
                    Section(title) {
                        ForEach(plan.remainingLoose) { app in
                            HStack {
                                Text(app.displayName)
                                Spacer()
                                Text(app.bundleID)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("Plan Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Confirm & Apply"), action: onConfirmApply)
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

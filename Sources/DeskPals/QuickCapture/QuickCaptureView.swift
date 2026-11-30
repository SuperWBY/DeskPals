import DeskPalsCore
import SwiftUI

private struct SlashCommandItem: Identifiable {
    let id: String
    let command: String
    let hint: String
}

private let slashCommands: [SlashCommandItem] = [
    SlashCommandItem(id: "dnd", command: "/dnd 1h", hint: "开启或关闭勿扰模式（可跟 30m / 1h）"),
    SlashCommandItem(id: "focus", command: "/focus 25m", hint: "开启专注陪跑计时（默认 25 分钟）"),
    SlashCommandItem(id: "week", command: "/week", hint: "打开完整工作台"),
    SlashCommandItem(id: "pin", command: "/pin", hint: "切换「智能跟随 / 桌面固定」"),
    SlashCommandItem(id: "size", command: "/size m", hint: "快速设置宠物尺寸（s / m / l）"),
    SlashCommandItem(id: "pet", command: "/pet", hint: "打开宠物库切换宠物")
]

private enum CaptureStage: String, Equatable {
    case idle
    case analyzing
    case clarifying
    case reviewingReady
}

private struct EditableDraftItem: Identifiable, Equatable {
    let id: UUID
    var draft: ParsedTaskDraft
    var isIncluded: Bool

    init(id: UUID = UUID(), draft: ParsedTaskDraft, isIncluded: Bool = true) {
        self.id = id
        self.draft = draft
        self.isIncluded = isIncluded
    }
}

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 220
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct WrapChipsLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let maxWidth = proposal.width ?? 560
        var rowX: CGFloat = 0
        var rowY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if rowX > 0 && rowX + size.width > maxWidth {
                rowX = 0
                rowY += rowHeight + spacing
                rowHeight = 0
            }
            rowX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: rowY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        var rowX = bounds.minX
        var rowY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if rowX > bounds.minX && rowX + size.width > bounds.maxX + 0.5 {
                rowX = bounds.minX
                rowY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: rowX, y: rowY),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            rowX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct QuickCaptureView: View {
    @ObservedObject var coordinator: AppCoordinator
    let onPreferredHeightChange: (CGFloat) -> Void
    let onClose: () -> Void

    @State private var inputText: String = ""
    @State private var localPreviewDrafts: [ParsedTaskDraft] = []
    @State private var previewWorkItem: DispatchWorkItem?
    @State private var aiReply: String?
    @State private var isAskingAI: Bool = false

    // Multi-task AI planning & persistent draft state
    @State private var stage: CaptureStage = .idle
    @State private var captureSessionId: String = "deskpals-qc-\(UUID().uuidString.lowercased())"
    @State private var conversation: [AIChatMessage] = []
    @State private var analyzingPreviewText: String = ""
    @State private var clarificationQuestions: [AIClarificationQuestion] = []
    @State private var selectedOptions: [Int: String] = [:]
    @State private var editableDrafts: [EditableDraftItem] = []
    @State private var planSummary: String = ""
    @State private var planPetAck: String = ""
    @State private var fallbackBanner: String?
    @State private var wasRestoredFromDraft: Bool = false
    @State private var isHydrating: Bool = false

    @FocusState private var isFieldFocused: Bool

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    private var isAIMode: Bool {
        stage == .idle && inputText.trimmingCharacters(in: .whitespaces).hasPrefix("?")
    }

    private var isSlashMode: Bool {
        stage == .idle && inputText.trimmingCharacters(in: .whitespaces).hasPrefix("/")
    }

    private var filteredSlashCommands: [SlashCommandItem] {
        let q = inputText.trimmingCharacters(in: .whitespaces).lowercased()
        if q == "/" { return slashCommands }
        return slashCommands.filter { $0.command.lowercased().hasPrefix(q) || $0.command.lowercased().contains(q) }
    }

    private var inputPlaceholder: String {
        switch stage {
        case .idle:
            return "记一段话或几件事（如：明天交设计稿、抽空约牙医）· ? 问AI · / 指令"
        case .analyzing:
            return "正在快速梳理你的安排..."
        case .clarifying:
            return "补充你的想法（或点选下方建议），回车继续..."
        case .reviewingReady:
            return "空回车直接加入，或输入文字微调安排..."
        }
    }

    private var includedDrafts: [ParsedTaskDraft] {
        editableDrafts.filter(\.isIncluded).map(\.draft)
    }

    private var hasAnyProgress: Bool {
        stage == .clarifying
            || stage == .reviewingReady
            || !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !conversation.isEmpty
            || !editableDrafts.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if wasRestoredFromDraft && hasAnyProgress {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.accent)
                    Text("已续接上次未写完的记录")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(palette.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 2)
            }

            // Top Input Bar
            HStack(alignment: .center, spacing: 12) {
                if let pet = coordinator.currentPet {
                    PetThumbnailView(pack: pet, size: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18))
                        .foregroundColor(palette.accent)
                }

                TextField(inputPlaceholder, text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1...4)
                    .focused($isFieldFocused)
                    .disabled(stage == .analyzing)
                    .onSubmit {
                        handleSubmit()
                    }
                    .onChange(of: inputText) { _, newValue in
                        guard !isHydrating else { return }
                        if stage == .idle {
                            scheduleLivePreview(for: newValue)
                        }
                        syncSessionToCoordinator()
                    }

                if isAskingAI || stage == .analyzing {
                    ProgressView().controlSize(.small)
                }

                if stage == .idle,
                   coordinator.hasConfiguredAPIKey,
                   !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !isSlashMode,
                   !isAIMode {
                    ApplePillButton(
                        title: "秒存",
                        systemImage: "bolt.fill",
                        textColor: palette.accent,
                        fill: palette.accent.opacity(0.14),
                        hoverFill: palette.accent.opacity(0.24),
                        horizontalPadding: 9,
                        verticalPadding: 5,
                        fontSize: 11
                    ) {
                        let raw = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !raw.isEmpty else { return }
                        coordinator.captureTaskImmediately(rawText: raw)
                        resetCaptureState(clearSaved: true)
                        onClose()
                    }
                    .help("跳过 AI 整理，直接按本地规则存入")
                }

                if hasAnyProgress && stage != .analyzing {
                    ApplePillButton(
                        title: "新开一条",
                        textColor: palette.secondaryText,
                        fill: palette.selectedFill,
                        hoverFill: palette.hoverFill,
                        horizontalPadding: 9,
                        verticalPadding: 5,
                        fontSize: 11
                    ) {
                        resetCaptureState(clearSaved: true)
                    }
                }

                Button {
                    onClose()
                } label: {
                    Text("Esc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(palette.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(palette.selectedFill))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider().overlay(palette.border)

            // Dynamic lower pane
            VStack(alignment: .leading, spacing: 10) {
                switch stage {
                case .idle:
                    idleLowerPane
                case .analyzing:
                    analyzingLowerPane
                case .clarifying:
                    clarifyingLowerPane
                case .reviewingReady:
                    reviewingLowerPane
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.snappy(duration: 0.22), value: stage)
        }
        .frame(width: 640)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(ContentHeightKey.self) { height in
            onPreferredHeightChange(height)
        }
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, blendingMode: .withinWindow, state: .active)
                palette.cardBackground.opacity(0.45)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
        .preferredColorScheme(ThemePalette.preferredColorScheme(for: coordinator.settings.themeMode))
        .onAppear {
            hydrateFromCoordinator()
            isFieldFocused = true
        }
    }

    // MARK: - Stage Panes

    @ViewBuilder
    private var idleLowerPane: some View {
        if isSlashMode {
            VStack(spacing: 4) {
                ForEach(filteredSlashCommands) { item in
                    Button {
                        inputText = item.command
                        handleSubmit()
                    } label: {
                        HStack {
                            Text(item.command)
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundColor(palette.accent)
                            Spacer()
                            Text(item.hint)
                                .font(.system(size: 12))
                                .foregroundColor(palette.secondaryText)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .modifier(HoverHighlightModifier(hoverColor: palette.selectedFill, cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        } else if isAIMode {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkle")
                        .foregroundColor(palette.accent)
                    Text("向宠物副驾提问（回车发送）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                }
                if let reply = aiReply {
                    ScrollView {
                        Text(reply)
                            .font(.system(size: 13))
                            .foregroundColor(palette.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                } else {
                    Text("示例：? 今天任务太满了帮我调整 / ? 这周还有什么没做")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)
                }
            }
        } else if !localPreviewDrafts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(coordinator.hasConfiguredAPIKey
                         ? "回车由 AI 帮拆多任务与时间（不清楚会先轻声问你）"
                         : "回车直接存入清单")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(palette.accent)
                    Spacer()
                    if localPreviewDrafts.count > 1 {
                        badge("预判 \(localPreviewDrafts.count) 项", color: palette.secondaryText)
                    }
                }

                if let first = localPreviewDrafts.first {
                    HStack(spacing: 8) {
                        badge(bucketLabel(first.bucket), color: palette.accent)
                        if let dt = first.effectiveTargetDate {
                            badge(formatDate(dt), color: palette.success)
                        }
                        if let rec = first.recurrence {
                            badge(rec.frequency == .daily ? "每天" : "每周", color: .blue)
                        }
                        if first.priority == .high {
                            badge("紧急", color: .red)
                        }
                        ForEach(first.tags, id: \.self) { tag in
                            badge("#\(tag)", color: palette.secondaryText)
                        }
                    }
                }

                Text("按 Esc 或点空白处收起，未写完的内容会自动记住")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText.opacity(0.85))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Text(coordinator.hasConfiguredAPIKey ? "回车：AI 拆解一段话多任务" : "回车：本地记录任务")
                    Text("·")
                    Text("? 提问")
                    Text("·")
                    Text("/ 快捷指令")
                }
                .font(.system(size: 12))
                .foregroundColor(palette.secondaryText)

                Text("按 Esc 或点空白处收起，未写完的内容会自动记住")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText.opacity(0.85))
            }
        }
    }

    @ViewBuilder
    private var analyzingLowerPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在理清你的安排，稍等一两秒...")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.primaryText)
            }
            if !analyzingPreviewText.isEmpty {
                Text("“\(analyzingPreviewText)”")
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var clarifyingLowerPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 13))
                    .foregroundColor(palette.accent)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(planPetAck.isEmpty ? "有几处时间不太明确，确认一下我再帮你排～" : planPetAck)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    if !planSummary.isEmpty {
                        Text(planSummary)
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(palette.accent.opacity(0.11)))

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(clarificationQuestions.enumerated()), id: \.offset) { index, q in
                        VStack(alignment: .leading, spacing: 7) {
                            Text("\(index + 1). \(q.question)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.primaryText)

                            if !q.options.isEmpty {
                                WrapChipsLayout(spacing: 6) {
                                    ForEach(q.options, id: \.self) { option in
                                        let isSelected = selectedOptions[index] == option
                                        Button {
                                            withAnimation(.snappy(duration: 0.16)) {
                                                if isSelected {
                                                    selectedOptions.removeValue(forKey: index)
                                                } else {
                                                    selectedOptions[index] = option
                                                }
                                            }
                                            syncSessionToCoordinator()
                                            isFieldFocused = true
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 11.5))
                                                Text(option)
                                                    .font(.system(size: 12, weight: .medium))
                                            }
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .fill(isSelected ? palette.accent : palette.selectedFill)
                                            )
                                            .foregroundColor(isSelected ? .white : palette.primaryText)
                                            .contentShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(palette.selectedFill.opacity(0.5)))
                    }

                    if !editableDrafts.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("已先记下 \(editableDrafts.count) 项草稿：")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(palette.secondaryText)
                            ForEach(editableDrafts) { item in
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(palette.accent.opacity(0.7))
                                        .frame(width: 5, height: 5)
                                    Text(item.draft.title)
                                        .font(.system(size: 12))
                                        .foregroundColor(palette.primaryText)
                                    Spacer()
                                    if let dt = item.draft.effectiveTargetDate {
                                        Text(formatDate(dt))
                                            .font(.system(size: 11))
                                            .foregroundColor(palette.success)
                                    } else {
                                        Text(bucketLabel(item.draft.bucket))
                                            .font(.system(size: 11))
                                            .foregroundColor(palette.secondaryText)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }
            }
            .frame(maxHeight: 330)

            HStack {
                if !editableDrafts.isEmpty {
                    ApplePillButton(
                        title: "先按草稿存入",
                        textColor: palette.secondaryText,
                        fill: palette.selectedFill,
                        hoverFill: palette.hoverFill
                    ) {
                        commitAndClose(drafts: includedDrafts.isEmpty ? editableDrafts.map(\.draft) : includedDrafts)
                    }
                }

                Spacer()

                let hasAnswer = !selectedOptions.isEmpty || !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button("发给 AI 排好 (⌘⏎)") {
                    submitClarificationReply()
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .disabled(!hasAnswer)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    @ViewBuilder
    private var reviewingLowerPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let fallbackBanner {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                    Text("AI 暂未连上，已先按本地识别出草稿：\(fallbackBanner)")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(2)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(planPetAck.isEmpty ? "已为你理好以下安排" : planPetAck)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    if !planSummary.isEmpty {
                        Text(planSummary)
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                }
                Spacer()
                badge("已选 \(includedDrafts.count)/\(editableDrafts.count) 项", color: palette.accent)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($editableDrafts) { $item in
                        draftRowCard(item: $item)
                    }
                }
            }
            .frame(maxHeight: 300)

            HStack {
                Text("空回车直接加入；输入文字可继续调整 · 点空白处收起自动留存")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
                Spacer()
                Button("加入清单 (\(includedDrafts.count)项)") {
                    commitAndClose(drafts: includedDrafts)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .disabled(includedDrafts.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    @ViewBuilder
    private func draftRowCard(item: Binding<EditableDraftItem>) -> some View {
        let draft = item.wrappedValue.draft
        let included = item.wrappedValue.isIncluded
        HStack(alignment: .top, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.15)) {
                    item.wrappedValue.isIncluded.toggle()
                }
                syncSessionToCoordinator()
            } label: {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundColor(included ? palette.accent : palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                Text(draft.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(included ? palette.primaryText : palette.secondaryText)
                    .strikethrough(!included)

                WrapChipsLayout(spacing: 5) {
                    badge(bucketLabel(draft.bucket), color: palette.accent)
                    if let dt = draft.effectiveTargetDate {
                        badge(formatDate(dt), color: palette.success)
                    }
                    if let rec = draft.recurrence {
                        badge(rec.frequency == .daily ? "每天" : "每周", color: .blue)
                    }
                    if draft.priority == .high {
                        badge("紧急", color: .red)
                    } else if draft.priority == .low {
                        badge("不急", color: palette.secondaryText)
                    }
                    badge("\(draft.estimatedMinutes)分钟", color: palette.secondaryText)
                    if draft.isHardDeadline {
                        badge("截止", color: .orange)
                    }
                    ForEach(draft.tags, id: \.self) { tag in
                        badge("#\(tag)", color: palette.secondaryText)
                    }
                }

                if let note = draft.note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                }
            }
            .padding(.top, 3)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(included ? palette.selectedFill.opacity(0.75) : palette.selectedFill.opacity(0.3))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(included ? palette.accent.opacity(0.30) : palette.border, lineWidth: 0.8)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            withAnimation(.snappy(duration: 0.15)) {
                item.wrappedValue.isIncluded.toggle()
            }
            syncSessionToCoordinator()
        }
    }

    // MARK: - Hydration & Persistence Sync

    private func hydrateFromCoordinator() {
        let saved = coordinator.captureSession
        isHydrating = true
        defer { isHydrating = false }

        captureSessionId = saved.sessionId
        inputText = saved.draftInputText
        conversation = saved.conversation
        planSummary = saved.planSummary
        planPetAck = saved.planPetAck
        clarificationQuestions = saved.clarificationQuestions
        selectedOptions = saved.selectedOptions

        let excludedSet = Set(saved.excludedDraftIndices)
        editableDrafts = saved.drafts.enumerated().map { idx, d in
            EditableDraftItem(draft: d, isIncluded: !excludedSet.contains(idx))
        }

        switch CaptureStage(rawValue: saved.stageRaw) ?? .idle {
        case .clarifying where !saved.clarificationQuestions.isEmpty:
            stage = .clarifying
        case .reviewingReady where !saved.drafts.isEmpty:
            stage = .reviewingReady
        default:
            stage = .idle
            if !saved.draftInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                localPreviewDrafts = LocalFallbackParser.parse(saved.draftInputText).drafts
            }
        }

        wasRestoredFromDraft = saved.hasUnfinishedContent
    }

    private func syncSessionToCoordinator() {
        guard !isHydrating, stage != .analyzing else { return }
        let excludedIndices = editableDrafts.enumerated().compactMap { idx, item in
            item.isIncluded ? nil : idx
        }
        let persistedStage: String
        switch stage {
        case .idle, .analyzing: persistedStage = "idle"
        case .clarifying: persistedStage = "clarifying"
        case .reviewingReady: persistedStage = "reviewingReady"
        }

        let updated = QuickCaptureDraftSession(
            sessionId: captureSessionId,
            draftInputText: inputText,
            conversation: conversation,
            stageRaw: persistedStage,
            planSummary: planSummary,
            planPetAck: planPetAck,
            clarificationQuestions: clarificationQuestions,
            selectedOptions: selectedOptions,
            drafts: editableDrafts.map(\.draft),
            excludedDraftIndices: excludedIndices,
            updatedAt: Date(),
            remindedUnfinishedAt: nil
        )
        coordinator.saveCaptureSession(updated)
    }

    // MARK: - Actions & Networking

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.14)))
    }

    private func bucketLabel(_ bucket: TaskBucket) -> String {
        switch bucket {
        case .inbox: return "随手记"
        case .today: return "今天"
        case .scheduled: return "排期"
        }
    }

    private func scheduleLivePreview(for text: String) {
        previewWorkItem?.cancel()
        aiReply = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("?"), !trimmed.hasPrefix("/") else {
            localPreviewDrafts = []
            return
        }
        let work = DispatchWorkItem {
            let parsed = LocalFallbackParser.parse(trimmed)
            localPreviewDrafts = parsed.drafts
        }
        previewWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func resetCaptureState(clearSaved: Bool) {
        previewWorkItem?.cancel()
        isHydrating = true
        stage = .idle
        captureSessionId = "deskpals-qc-\(UUID().uuidString.lowercased())"
        inputText = ""
        localPreviewDrafts = []
        conversation = []
        analyzingPreviewText = ""
        clarificationQuestions = []
        selectedOptions = [:]
        editableDrafts = []
        planSummary = ""
        planPetAck = ""
        fallbackBanner = nil
        aiReply = nil
        isAskingAI = false
        wasRestoredFromDraft = false
        isHydrating = false
        if clearSaved {
            coordinator.clearCaptureSession()
        }
        isFieldFocused = true
    }

    private func handleSubmit() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch stage {
        case .idle:
            guard !trimmed.isEmpty else { return }
            if trimmed.hasPrefix("/") {
                coordinator.executeSlashCommand(trimmed)
                resetCaptureState(clearSaved: true)
                onClose()
                return
            }
            if trimmed.hasPrefix("?") {
                let q = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else { return }
                isAskingAI = true
                Task {
                    let ans = await coordinator.askAI(question: q)
                    await MainActor.run {
                        self.aiReply = ans
                        self.isAskingAI = false
                    }
                }
                return
            }

            if coordinator.hasConfiguredAPIKey {
                conversation = [AIChatMessage(role: "user", content: trimmed)]
                inputText = ""
                runAIPlanning(previewText: trimmed)
            } else {
                coordinator.captureTaskImmediately(rawText: trimmed)
                resetCaptureState(clearSaved: true)
                onClose()
            }

        case .analyzing:
            return

        case .clarifying:
            submitClarificationReply()

        case .reviewingReady:
            if trimmed.isEmpty {
                commitAndClose(drafts: includedDrafts)
            } else {
                conversation.append(AIChatMessage(role: "user", content: "请按我的补充调整上面这批任务安排：\(trimmed)"))
                inputText = ""
                runAIPlanning(previewText: trimmed)
            }
        }
    }

    private func submitClarificationReply() {
        var replyParts: [String] = []
        for (idx, q) in clarificationQuestions.enumerated() {
            if let choice = selectedOptions[idx], !choice.isEmpty {
                replyParts.append("关于「\(q.question)」：\(choice)")
            }
        }
        let freeText = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !freeText.isEmpty {
            replyParts.append("补充说明：\(freeText)")
        }
        guard !replyParts.isEmpty else { return }

        let userTurn = replyParts.joined(separator: "\n")
        conversation.append(AIChatMessage(role: "user", content: userTurn))
        inputText = ""
        selectedOptions = [:]
        runAIPlanning(previewText: userTurn)
    }

    private func runAIPlanning(previewText: String) {
        previewWorkItem?.cancel()
        analyzingPreviewText = previewText
        stage = .analyzing
        fallbackBanner = nil

        let currentConversation = conversation
        let sid = captureSessionId
        Task {
            let result = await coordinator.planTasksWithAI(conversation: currentConversation, sessionId: sid)
            await MainActor.run {
                if !result.rawAssistantJSON.isEmpty {
                    self.conversation.append(AIChatMessage(role: "assistant", content: result.rawAssistantJSON))
                }
                self.planSummary = result.summary
                self.planPetAck = result.petAck
                self.clarificationQuestions = result.clarificationQuestions
                self.editableDrafts = result.drafts.map { EditableDraftItem(draft: $0, isIncluded: true) }
                self.fallbackBanner = result.usedLocalFallback ? result.fallbackReason : nil
                self.stage = (result.status == .needsClarification && !result.clarificationQuestions.isEmpty)
                    ? .clarifying
                    : .reviewingReady
                self.syncSessionToCoordinator()
                self.isFieldFocused = true
            }
        }
    }

    private func commitAndClose(drafts: [ParsedTaskDraft]) {
        guard !drafts.isEmpty else { return }
        coordinator.commitParsedDrafts(drafts, petAck: planPetAck)
        resetCaptureState(clearSaved: true)
        onClose()
    }

    private func formatDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M/d HH:mm"
        return df.string(from: date)
    }
}

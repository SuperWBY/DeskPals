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
    SlashCommandItem(id: "week", command: "/week", hint: "打开完整管理窗口与本周视图"),
    SlashCommandItem(id: "pin", command: "/pin", hint: "切换「智能跟随 / 原地钉住」"),
    SlashCommandItem(id: "size", command: "/size m", hint: "快速设置宠物尺寸（s / m / l）"),
    SlashCommandItem(id: "pet", command: "/pet", hint: "打开宠物库切换宠物角色")
]

private enum CaptureStage: Equatable {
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
    static var defaultValue: CGFloat = 210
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

    // Multi-task AI planning state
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
            return "记一串任务（如：明天写周报、抽空约牙医，每周三健身）· ? 问AI · / 指令"
        case .analyzing:
            return "AI 正在理解你的安排..."
        case .clarifying:
            return "补充时间偏好（或直接点选下方建议），回车发给 AI..."
        case .reviewingReady:
            return "空回车直接加入清单，或输入调整要求（如：把牙医挪到周五）..."
        }
    }

    private var includedDrafts: [ParsedTaskDraft] {
        editableDrafts.filter(\.isIncluded).map(\.draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                        if stage == .idle {
                            scheduleLivePreview(for: newValue)
                        }
                    }

                if isAskingAI || stage == .analyzing {
                    ProgressView().controlSize(.small)
                }

                if stage == .idle,
                   coordinator.hasConfiguredAPIKey,
                   !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !isSlashMode,
                   !isAIMode {
                    Button("⚡ 秒存") {
                        let raw = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !raw.isEmpty else { return }
                        coordinator.captureTaskImmediately(rawText: raw)
                        inputText = ""
                        onClose()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(palette.accent.opacity(0.14)))
                    .buttonStyle(.plain)
                    .help("不经过 AI 拆解/追问，直接按本地规则秒存")
                }

                if stage == .clarifying || stage == .reviewingReady {
                    Button("重来") {
                        resetCaptureState()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(palette.selectedFill))
                    .buttonStyle(.plain)
                }

                Button("Esc") { onClose() }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(palette.selectedFill))
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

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
            RoundedRectangle(cornerRadius: 16)
                .fill(palette.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(palette.border, lineWidth: 1)
        )
        .onAppear {
            isFieldFocused = true
        }
    }

    // MARK: - Stage Panes

    @ViewBuilder
    private var idleLowerPane: some View {
        if isSlashMode {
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
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(palette.selectedFill.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }
        } else if isAIMode {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkle")
                        .foregroundColor(palette.accent)
                    Text("OpenCode Go AI 副驾模式（回车提问）")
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
                    Text("示例：? 今天任务太满了帮我重排 / ? 这周还有什么没完成")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)
                }
            }
        } else if !localPreviewDrafts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(coordinator.hasConfiguredAPIKey
                         ? "回车交由 OpenCode Go 拆解多任务并确认时间（不清楚会先问你）"
                         : "回车本地即时解析并存入清单")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.accent)
                    Spacer()
                    if localPreviewDrafts.count > 1 {
                        badge("本地预判 \(localPreviewDrafts.count) 项", color: palette.secondaryText)
                    }
                }

                if let first = localPreviewDrafts.first {
                    HStack(spacing: 8) {
                        badge(bucketLabel(first.bucket), color: palette.accent)
                        if let dt = first.effectiveTargetDate {
                            badge(formatDate(dt), color: palette.success)
                        }
                        if let rec = first.recurrence {
                            badge(rec.frequency == .daily ? "每天循环" : "每周循环", color: .blue)
                        }
                        if first.priority == .high {
                            badge("高优", color: .red)
                        }
                        ForEach(first.tags, id: \.self) { tag in
                            badge("#\(tag)", color: palette.secondaryText)
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Text(coordinator.hasConfiguredAPIKey ? "回车：AI 拆解一段话多任务 & 确认模糊时间" : "回车：本地秒存任务")
                    Text("·")
                    Text("? 提问：AI 排期顾问")
                    Text("·")
                    Text("/ 指令：勿扰 / 专注 / 周视图")
                }
                .font(.system(size: 12))
                .foregroundColor(palette.secondaryText)

                if coordinator.hasConfiguredAPIKey {
                    Text("试试输入一整段安排：例如“明天下午交设计稿，这周抽空把牙医约上，每周三20点健身”")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText.opacity(0.85))
                }
            }
        }
    }

    @ViewBuilder
    private var analyzingLowerPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在理解并拆解你的安排，判断是否有需要确认的时间或冲突...")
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
            // Pet message card
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 13))
                    .foregroundColor(palette.accent)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(planPetAck.isEmpty ? "有几处时间或安排不太明确，确认好我再帮你排～" : planPetAck)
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
            .background(RoundedRectangle(cornerRadius: 10).fill(palette.accent.opacity(0.10)))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(clarificationQuestions.enumerated()), id: \.offset) { index, q in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(index + 1). \(q.question)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.primaryText)

                            if !q.options.isEmpty {
                                WrapChipsLayout(spacing: 6) {
                                    ForEach(q.options, id: \.self) { option in
                                        let isSelected = selectedOptions[index] == option
                                        Button {
                                            if isSelected {
                                                selectedOptions.removeValue(forKey: index)
                                            } else {
                                                selectedOptions[index] = option
                                            }
                                            isFieldFocused = true
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 11))
                                                Text(option)
                                                    .font(.system(size: 12, weight: .medium))
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .fill(isSelected ? palette.accent : palette.selectedFill)
                                            )
                                            .foregroundColor(isSelected ? .white : palette.primaryText)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(palette.selectedFill.opacity(0.45)))
                    }

                    if !editableDrafts.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("已初步识别 \(editableDrafts.count) 项草稿：")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(palette.secondaryText)
                            ForEach(editableDrafts) { item in
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(palette.accent.opacity(0.6))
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
                    Button("跳过追问，按草稿存入") {
                        commitAndClose(drafts: includedDrafts.isEmpty ? editableDrafts.map(\.draft) : includedDrafts)
                    }
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .buttonStyle(.plain)
                }

                Spacer()

                let hasAnswer = !selectedOptions.isEmpty || !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button("发送给 AI 排期 (⌘⏎)") {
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
                    Text("AI 暂不可用，已使用本地草稿：\(fallbackBanner)")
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
                    Text(planPetAck.isEmpty ? "已为你拆解好以下任务" : planPetAck)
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
                Text("空回车直接存入；输入文字回车可让 AI 继续调整")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
                Spacer()
                Button("确认加入清单 (\(includedDrafts.count)项)") {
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
        HStack(alignment: .top, spacing: 10) {
            Button {
                item.wrappedValue.isIncluded.toggle()
            } label: {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundColor(included ? palette.accent : palette.secondaryText)
            }
            .buttonStyle(.plain)
            .padding(.top, 1)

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
                        badge(rec.frequency == .daily ? "每天循环" : "每周循环", color: .blue)
                    }
                    if draft.priority == .high {
                        badge("高优", color: .red)
                    } else if draft.priority == .low {
                        badge("低优", color: palette.secondaryText)
                    }
                    badge("\(draft.estimatedMinutes)分钟", color: palette.secondaryText)
                    if draft.isHardDeadline {
                        badge("硬死线", color: .orange)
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
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(included ? palette.selectedFill.opacity(0.6) : palette.selectedFill.opacity(0.22))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(included ? palette.accent.opacity(0.28) : Color.clear, lineWidth: 1)
        )
    }

    // MARK: - Actions & Networking

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.13)))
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

    private func resetCaptureState() {
        previewWorkItem?.cancel()
        stage = .idle
        captureSessionId = "deskpals-qc-\(UUID().uuidString.lowercased())"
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
        isFieldFocused = true
    }

    private func handleSubmit() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch stage {
        case .idle:
            guard !trimmed.isEmpty else { return }
            if trimmed.hasPrefix("/") {
                coordinator.executeSlashCommand(trimmed)
                inputText = ""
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
                inputText = ""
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
                self.isFieldFocused = true
            }
        }
    }

    private func commitAndClose(drafts: [ParsedTaskDraft]) {
        guard !drafts.isEmpty else { return }
        coordinator.commitParsedDrafts(drafts, petAck: planPetAck)
        resetCaptureState()
        inputText = ""
        onClose()
    }

    private func formatDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M/d HH:mm"
        return df.string(from: date)
    }
}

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

struct QuickCaptureView: View {
    @ObservedObject var coordinator: AppCoordinator
    let onClose: () -> Void

    @State private var inputText: String = ""
    @State private var previewDraft: ParsedTaskDraft?
    @State private var previewWorkItem: DispatchWorkItem?
    @State private var aiReply: String?
    @State private var isAskingAI: Bool = false
    @FocusState private var isFieldFocused: Bool

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    private var isAIMode: Bool {
        inputText.trimmingCharacters(in: .whitespaces).hasPrefix("?")
    }

    private var isSlashMode: Bool {
        inputText.trimmingCharacters(in: .whitespaces).hasPrefix("/")
    }

    private var filteredSlashCommands: [SlashCommandItem] {
        let q = inputText.trimmingCharacters(in: .whitespaces).lowercased()
        if q == "/" { return slashCommands }
        return slashCommands.filter { $0.command.lowercased().hasPrefix(q) || $0.command.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Search/Input Bar
            HStack(spacing: 12) {
                if let pet = coordinator.currentPet, let img = NSImage(contentsOf: pet.previewURL) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(pet.manifest.prefersSmoothRendering ? .high : .none)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18))
                        .foregroundColor(palette.accent)
                }

                TextField("记个任务（如：每周三20点健身，很急）· ? 问AI · / 快捷指令", text: $inputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .focused($isFieldFocused)
                    .onSubmit {
                        handleSubmit()
                    }
                    .onChange(of: inputText) { _, newValue in
                        scheduleLivePreview(for: newValue)
                    }

                if isAskingAI {
                    ProgressView().controlSize(.small)
                }

                Button("Esc") { onClose() }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(palette.selectedFill))
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider().overlay(palette.border)

            // Dynamic lower pane
            VStack(alignment: .leading, spacing: 10) {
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
                } else if let draft = previewDraft {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("回车秒存 · 本地即时解析预览")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.secondaryText)

                        HStack(spacing: 8) {
                            badge(draft.bucket == .inbox ? "临时随手记" : (draft.bucket == .today ? "今天" : "排期"), color: palette.accent)
                            if let dt = draft.effectiveTargetDate {
                                badge(formatDate(dt), color: palette.success)
                            }
                            if let rec = draft.recurrence {
                                badge(rec.frequency == .daily ? "每天循环" : "每周循环", color: .blue)
                            }
                            if draft.priority == .high {
                                badge("高优", color: .red)
                            }
                            ForEach(draft.tags, id: \.self) { tag in
                                badge("#\(tag)", color: palette.secondaryText)
                            }
                        }
                    }
                } else {
                    HStack(spacing: 14) {
                        Text("直接回车：本地秒存 + AI 后台补全")
                        Text("·")
                        Text("? 提问：AI 排期与复盘")
                        Text("·")
                        Text("/ 指令：勿扰 / 专注 / 周视图")
                    }
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 580)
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

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.13)))
    }

    private func scheduleLivePreview(for text: String) {
        previewWorkItem?.cancel()
        aiReply = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("?"), !trimmed.hasPrefix("/") else {
            previewDraft = nil
            return
        }
        let work = DispatchWorkItem {
            let parsed = LocalFallbackParser.parse(trimmed)
            previewDraft = parsed.drafts.first
        }
        previewWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func handleSubmit() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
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

        // Instant local save + async AI enrichment
        coordinator.captureTaskImmediately(rawText: trimmed)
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

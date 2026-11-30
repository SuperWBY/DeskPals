import DeskPalsCore
import SwiftUI

struct AIReviewView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var reviewResult: AIWeeklyReviewResult?
    @State private var isGeneratingReview = false
    @State private var newMemoryText = ""
    @State private var newMemoryCategory: MemoryCategory = .preference

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("回顾与个人习惯")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(palette.primaryText)
                        Text("所有记录保存在本机，AI 仅在你点击时帮你总结近况。")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    }
                    Spacer()
                    Button {
                        isGeneratingReview = true
                        Task {
                            let res = await coordinator.runWeeklyReview()
                            await MainActor.run {
                                self.reviewResult = res
                                self.isGeneratingReview = false
                            }
                        }
                    } label: {
                        if isGeneratingReview {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("生成本周总结", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                }

                if let rev = reviewResult {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本周回顾")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(palette.primaryText)
                        Text(rev.summary)
                            .font(.system(size: 13))
                            .foregroundColor(palette.primaryText)
                        if !rev.highlights.isEmpty {
                            Text("亮点：\(rev.highlights.joined(separator: " · "))")
                                .font(.system(size: 12))
                                .foregroundColor(palette.success)
                        }
                        Text("观察：\(rev.bottleneck)")
                            .font(.system(size: 12))
                            .foregroundColor(palette.accent)
                        Text("建议：\(rev.nextWeekAdvice)")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)

                        if !rev.memoryCandidates.isEmpty {
                            Divider().overlay(palette.border)
                            Text("可以顺手记住的习惯（点击保留）：")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(palette.secondaryText)
                            ForEach(rev.memoryCandidates, id: \.content) { cand in
                                HStack {
                                    Text(cand.content)
                                        .font(.system(size: 12))
                                        .foregroundColor(palette.primaryText)
                                    Spacer()
                                    ApplePillButton(
                                        title: "记住这条",
                                        textColor: palette.accent,
                                        fill: palette.accent.opacity(0.14),
                                        hoverFill: palette.accent.opacity(0.24)
                                    ) {
                                        let cat = MemoryCategory(rawValue: cand.category ?? "preference") ?? .preference
                                        coordinator.addHabitMemory(category: cat, content: cand.content, confidence: cand.confidence ?? 0.8)
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.cardBackground))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 0.8))
                }

                // Stalled Task Suggestions
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("拆分建议")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(palette.primaryText)
                        Spacer()
                        ApplePillButton(
                            title: "看看有没有拖延事项",
                            textColor: palette.accent,
                            fill: palette.accent.opacity(0.12),
                            hoverFill: palette.accent.opacity(0.22)
                        ) {
                            coordinator.analyzeStalledTasksNow()
                        }
                    }

                    let pending = coordinator.proposals.filter { $0.status == .pending }
                    if pending.isEmpty {
                        Text("暂无待处理建议。如果有件事顺延好几次，我可以帮你拆成轻松的小步。")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.8))
                    } else {
                        ForEach(pending) { prop in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(prop.reason)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(palette.primaryText)
                                ForEach(prop.suggestedSubtasks, id: \.self) { sub in
                                    Text("• \(sub)")
                                        .font(.system(size: 12))
                                        .foregroundColor(palette.secondaryText)
                                }
                                HStack(spacing: 10) {
                                    ApplePillButton(
                                        title: "采纳并拆分",
                                        textColor: .white,
                                        fill: palette.success,
                                        hoverFill: palette.success.opacity(0.86)
                                    ) {
                                        coordinator.acceptProposal(prop)
                                    }
                                    ApplePillButton(
                                        title: "先不用",
                                        textColor: palette.secondaryText,
                                        fill: palette.selectedFill,
                                        hoverFill: palette.hoverFill
                                    ) {
                                        coordinator.dismissProposal(prop)
                                    }
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.8))
                        }
                    }
                }

                // Local Habit Memories
                VStack(alignment: .leading, spacing: 10) {
                    Text("我的个人偏好（\(coordinator.habitMemories.count)）")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.primaryText)

                    HStack(spacing: 8) {
                        Picker("", selection: $newMemoryCategory) {
                            ForEach(MemoryCategory.allCases, id: \.self) { cat in
                                Text(cat.displayName).tag(cat)
                            }
                        }
                        .frame(width: 110)

                        TextField("例如：上午 10-12 点适合做重要工作", text: $newMemoryText)
                            .textFieldStyle(.roundedBorder)

                        ApplePillButton(
                            title: "添加",
                            textColor: .white,
                            fill: palette.accent,
                            hoverFill: palette.accent.opacity(0.86),
                            horizontalPadding: 12,
                            verticalPadding: 6
                        ) {
                            let txt = newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !txt.isEmpty else { return }
                            coordinator.addHabitMemory(category: newMemoryCategory, content: txt)
                            newMemoryText = ""
                        }
                    }

                    ForEach(coordinator.habitMemories) { mem in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { mem.isEnabled },
                                set: { coordinator.toggleHabitMemory(mem, enabled: $0) }
                            ))
                            .labelsHidden()

                            Text(mem.category.displayName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(palette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(palette.accent.opacity(0.12)))

                            Text(mem.content)
                                .font(.system(size: 12.5))
                                .foregroundColor(mem.isEnabled ? palette.primaryText : palette.secondaryText)

                            Spacer()

                            AppleIconButton(
                                systemName: "trash",
                                tint: palette.secondaryText,
                                hoverFill: palette.selectedFill,
                                iconSize: 12,
                                buttonSize: 28,
                                helpText: "删除"
                            ) {
                                coordinator.deleteHabitMemory(mem)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.7))
                    }
                }
            }
            .padding(22)
        }
    }
}

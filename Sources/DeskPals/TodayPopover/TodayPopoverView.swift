import DeskPalsCore
import SwiftUI

struct TodayPopoverView: View {
    @ObservedObject var coordinator: AppCoordinator
    let onOpenMainWindow: (MainWindowTab) -> Void
    let onOpenQuickCapture: () -> Void
    let onClose: () -> Void

    @State private var showWeeklySection: Bool = false

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    private var todayTasks: [TaskItem] {
        coordinator.tasks.filter {
            ($0.status == .todo || $0.status == .inProgress)
                && ($0.bucket == .today || ($0.effectiveTargetDate.map { Calendar.current.isDateInToday($0) } ?? false))
        }
        .sorted { ($0.priority, $0.effectiveTargetDate ?? .distantFuture) > ($1.priority, $1.effectiveTargetDate ?? .distantFuture) }
    }

    private var inboxTasks: [TaskItem] {
        coordinator.tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .inbox }
    }

    private var weekTasks: [TaskItem] {
        coordinator.tasks.filter {
            ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .scheduled
        }
    }

    private var doneTodayCount: Int {
        coordinator.tasks.filter {
            $0.status == .done && ($0.completedAt.map { Calendar.current.isDateInToday($0) } ?? false)
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header with pet name, AI summary, and progress
            HStack(spacing: 10) {
                if let pet = coordinator.currentPet, let img = NSImage(contentsOf: pet.previewURL) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(pet.manifest.prefersSmoothRendering ? .high : .none)
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(coordinator.currentPet?.manifest.name ?? "DeskPals")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(palette.primaryText)
                        Text("· \(coordinator.currentPersona.name)")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                    Text("今日已完成 \(doneTodayCount) · 待做 \(todayTasks.count) · 随手记 \(inboxTasks.count)")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                }
                Spacer()
                Button {
                    onOpenMainWindow(.tasks)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("打开完整工作台")
            }

            // Progress bar
            let total = max(1, doneTodayCount + todayTasks.count)
            ProgressView(value: Double(doneTodayCount), total: Double(total))
                .tint(palette.success)

            // Active Focus Banner if running
            if coordinator.focusSecondsRemaining > 0 {
                HStack {
                    Image(systemName: "timer")
                        .foregroundColor(palette.accent)
                    Text("专注陪跑中：\(formatSeconds(coordinator.focusSecondsRemaining))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    Spacer()
                    Button("结束") { coordinator.stopFocusTimer() }
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .buttonStyle(.plain)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(palette.accent.opacity(0.12)))
            }

            // Pending AI Co-Pilot Proposal Banner
            if let proposal = coordinator.proposals.first(where: { $0.status == .pending }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AI 副驾提议：\(proposal.reason)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(palette.primaryText)
                    HStack(spacing: 8) {
                        Button("采纳拆分") { coordinator.acceptProposal(proposal) }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.accent)
                            .buttonStyle(.plain)
                        Button("暂不") { coordinator.dismissProposal(proposal) }
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                            .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(palette.selectedFill))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("今日任务", count: todayTasks.count)
                    if todayTasks.isEmpty {
                        Text("今天清空啦～或者按 ⌥ + Space 记一条")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(todayTasks) { task in
                            taskRow(task)
                        }
                    }

                    sectionHeader("临时随手记", count: inboxTasks.count)
                    if inboxTasks.isEmpty {
                        Text("暂无临时任务")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    } else {
                        ForEach(inboxTasks.prefix(6)) { task in
                            taskRow(task)
                        }
                    }

                    DisclosureGroup(isExpanded: $showWeeklySection) {
                        if weekTasks.isEmpty {
                            Text("本周其余排期暂空")
                                .font(.system(size: 12))
                                .foregroundColor(palette.secondaryText)
                        } else {
                            ForEach(weekTasks.prefix(6)) { task in
                                taskRow(task)
                            }
                        }
                    } label: {
                        Text("本周排期追踪（\(weekTasks.count)）")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.secondaryText)
                    }
                }
            }

            Divider().overlay(palette.border)

            // Bottom quick action bar
            HStack(spacing: 8) {
                Button {
                    onOpenQuickCapture()
                } label: {
                    Label("记一条", systemImage: "plus.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.accent)
                }
                .buttonStyle(.plain)

                Spacer()

                Button("AI 检查卡壳") {
                    coordinator.analyzeStalledTasksNow()
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(palette.secondaryText)
                .buttonStyle(.plain)

                Button("本周视图") {
                    onOpenMainWindow(.tasks)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(palette.primaryText)
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 340, height: 430)
        .background(RoundedRectangle(cornerRadius: 16).fill(palette.background))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.border, lineWidth: 1))
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(palette.secondaryText)
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(palette.secondaryText)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(palette.selectedFill))
        }
    }

    private func taskRow(_ task: TaskItem) -> some View {
        HStack(spacing: 8) {
            Button {
                coordinator.completeTask(task, source: "card")
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: 14))
                    .foregroundColor(task.priority == .high ? palette.accent : palette.secondaryText)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(task.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                if let dt = task.effectiveTargetDate {
                    Text(shortTime(dt))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(palette.secondaryText)
                }
            }

            Spacer()

            Button {
                coordinator.startFocusTimer(minutes: task.estimatedMinutes, task: task)
                onClose()
            } label: {
                Image(systemName: "play.circle")
                    .font(.system(size: 13))
                    .foregroundColor(palette.secondaryText)
            }
            .buttonStyle(.plain)
            .help("开启专注陪跑")

            Button {
                coordinator.deferTaskToTomorrow(task)
            } label: {
                Image(systemName: "arrow.uturn.right")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
            }
            .buttonStyle(.plain)
            .help("顺延到明天")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border.opacity(0.6), lineWidth: 0.5))
    }

    private func shortTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "M/d HH:mm"
        return df.string(from: date)
    }

    private func formatSeconds(_ secs: Int) -> String {
        String(format: "%02d:%02d", secs / 60, secs % 60)
    }
}

import DeskPalsCore
import SwiftUI

struct TasksWeekView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var quickText: String = ""
    @State private var showCompleted: Bool = false

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    private var inboxTasks: [TaskItem] {
        coordinator.tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .inbox }
    }

    private var activeRules: [RecurrenceRule] {
        coordinator.recurrenceRules.filter(\.isActive)
    }

    private var weekDays: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Quick Add Bar
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .foregroundColor(palette.accent)
                TextField("直接输入任务，例如：明天15点发周报，很急 / 每周三20点健身", text: $quickText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .foregroundColor(palette.primaryText)
                    .onSubmit {
                        let txt = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !txt.isEmpty else { return }
                        coordinator.captureTaskImmediately(rawText: txt)
                        quickText = ""
                    }
                Button("添加") {
                    let txt = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !txt.isEmpty else { return }
                    coordinator.captureTaskImmediately(rawText: txt)
                    quickText = ""
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
            }
            .padding(14)
            .background(palette.cardBackground)

            Divider().overlay(palette.border)

            HStack(spacing: 0) {
                // Left column: Temporary Inbox + Recurring Rules
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("临时随手记（\(inboxTasks.count)）")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(palette.primaryText)

                        if inboxTasks.isEmpty {
                            Text("暂无未排期随手记。")
                                .font(.system(size: 12))
                                .foregroundColor(palette.secondaryText)
                        } else {
                            ForEach(inboxTasks) { task in
                                inboxRow(task)
                            }
                        }

                        Divider().overlay(palette.border)

                        Text("每日 / 每周循环习惯（\(activeRules.count)）")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(palette.primaryText)

                        if activeRules.isEmpty {
                            Text("试试录入「每周三晚上8点健身」或「每天中午吃维生素」")
                                .font(.system(size: 12))
                                .foregroundColor(palette.secondaryText)
                        } else {
                            ForEach(activeRules) { rule in
                                ruleCard(rule)
                            }
                        }
                    }
                    .padding(14)
                }
                .frame(width: 280)
                .background(palette.background)

                Divider().overlay(palette.border)

                // Right column: 7-day Week Timeline
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("未来 7 天排期")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(palette.primaryText)
                            Spacer()
                            Toggle("显示已完成", isOn: $showCompleted)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .font(.system(size: 12))
                        }

                        ForEach(weekDays, id: \.self) { day in
                            daySection(day)
                        }
                    }
                    .padding(16)
                }
                .background(palette.background)
            }
        }
    }

    private func inboxRow(_ task: TaskItem) -> some View {
        HStack(spacing: 8) {
            Button {
                coordinator.completeTask(task, source: "main_window")
            } label: {
                Image(systemName: "circle")
                    .foregroundColor(palette.secondaryText)
            }
            .buttonStyle(.plain)

            Text(task.title)
                .font(.system(size: 12.5))
                .foregroundColor(palette.primaryText)
                .lineLimit(2)

            Spacer()

            Button("今天") {
                coordinator.moveTaskToToday(task)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(palette.accent)
            .buttonStyle(.plain)

            Button {
                coordinator.deleteTask(task)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 0.7))
    }

    private func ruleCard(_ rule: RecurrenceRule) -> some View {
        let linked = coordinator.tasks.first(where: { $0.recurrenceRuleId == rule.id })
        let title = linked?.title ?? "循环任务"
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
        let doneThisWeek = coordinator.completionLogs.filter {
            $0.recurrenceRuleId == rule.id && $0.completedAt >= weekStart
        }.count

        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(palette.primaryText)
            HStack {
                Text(rule.frequency == .daily ? "每日循环" : "每周目标")
                    .font(.system(size: 11))
                    .foregroundColor(palette.accent)
                Spacer()
                Text("本周 \(doneThisWeek)/\(rule.targetCountPerWeek) 次")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.success)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 0.7))
    }

    private func daySection(_ day: Date) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDateInToday(day)
        let dayTasks = coordinator.tasks.filter { t in
            let statusOk = showCompleted ? true : (t.status == .todo || t.status == .inProgress)
            guard statusOk else { return false }
            if let dt = t.effectiveTargetDate {
                return cal.isDate(dt, inSameDayAs: day)
            }
            return isToday && t.bucket == .today
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isToday ? "今天 · \(df.string(from: day))" : df.string(from: day))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isToday ? palette.accent : palette.primaryText)
                Spacer()
                Text("\(dayTasks.count) 项")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
            }

            if dayTasks.isEmpty {
                Text("暂无排期")
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .padding(.vertical, 4)
            } else {
                ForEach(dayTasks) { task in
                    HStack(spacing: 10) {
                        Button {
                            coordinator.completeTask(task, source: "main_window")
                        } label: {
                            Image(systemName: task.status == .done ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(task.status == .done ? palette.success : palette.secondaryText)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title)
                                .strikethrough(task.status == .done)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(task.status == .done ? palette.secondaryText : palette.primaryText)
                            HStack(spacing: 8) {
                                if let dt = task.effectiveTargetDate {
                                    Text(timeOnly(dt))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(palette.secondaryText)
                                }
                                if task.isHardDeadline {
                                    Text("硬截止")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(.red)
                                }
                                if task.deferCount > 0 {
                                    Text("已顺延\(task.deferCount)次")
                                        .font(.system(size: 10))
                                        .foregroundColor(palette.accent)
                                }
                            }
                        }

                        Spacer()

                        if task.status != .done {
                            Button("顺延明天") {
                                coordinator.deferTaskToTomorrow(task)
                            }
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                            .buttonStyle(.plain)
                        }

                        Button {
                            coordinator.deleteTask(task)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(palette.cardBackground))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.7))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(palette.elevatedBackground.opacity(0.65)))
    }

    private func timeOnly(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }
}

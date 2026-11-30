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
                    .font(.system(size: 16))
                    .foregroundColor(palette.accent)
                TextField("记一条安排（如：明天15点发周报 / 每周三20点健身）", text: $quickText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .foregroundColor(palette.primaryText)
                    .onSubmit {
                        addQuickTask()
                    }
                Button("添加") {
                    addQuickTask()
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .disabled(quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
            .background(palette.cardBackground)

            Divider().overlay(palette.border)

            HStack(spacing: 0) {
                // Left column: Inbox + Habits
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("随手记（\(inboxTasks.count)）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(palette.primaryText)

                        if inboxTasks.isEmpty {
                            Text("暂未排期的零碎小事会放在这里。")
                                .font(.system(size: 12))
                                .foregroundColor(palette.secondaryText)
                        } else {
                            ForEach(inboxTasks) { task in
                                inboxRow(task)
                            }
                        }

                        if !activeRules.isEmpty {
                            Divider().overlay(palette.border)

                            Text("日常习惯（\(activeRules.count)）")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.primaryText)

                            ForEach(activeRules) { rule in
                                ruleCard(rule)
                            }
                        }
                    }
                    .padding(16)
                }
                .frame(width: 270)
                .background(palette.background)

                Divider().overlay(palette.border)

                // Right column: 7-day Schedule (DeskPals + Feishu Calendar & Tasks)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 10) {
                            Text("未来 7 天日程与任务")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(palette.primaryText)

                            if coordinator.settings.feishuSyncEnabled {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(coordinator.feishuLastSyncedAt != nil ? palette.success : palette.secondaryText.opacity(0.5))
                                        .frame(width: 6, height: 6)
                                    Text(coordinator.feishuStatusText)
                                        .font(.system(size: 11))
                                        .foregroundColor(palette.secondaryText)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(palette.selectedFill))

                                if coordinator.isSyncingFeishu {
                                    ProgressView().controlSize(.small)
                                } else {
                                    AppleIconButton(
                                        systemName: "arrow.clockwise",
                                        tint: palette.accent,
                                        hoverFill: palette.selectedFill,
                                        iconSize: 12,
                                        buttonSize: 26,
                                        helpText: "同步飞书日程"
                                    ) {
                                        Task { await coordinator.syncFeishuNow(silent: false) }
                                    }
                                }
                            }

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
                    .padding(18)
                }
                .background(palette.background)
            }
        }
        .animation(.snappy(duration: 0.22), value: coordinator.tasks)
    }

    private func addQuickTask() {
        let txt = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !txt.isEmpty else { return }
        coordinator.captureTaskImmediately(rawText: txt)
        quickText = ""
    }

    private func inboxRow(_ task: TaskItem) -> some View {
        let feishuMeta = coordinator.feishuMetaByTaskId[task.id]
        return HStack(spacing: 6) {
            AppleIconButton(
                systemName: "circle",
                tint: palette.secondaryText,
                hoverFill: palette.selectedFill,
                iconSize: 15,
                buttonSize: 28,
                helpText: "标记完成"
            ) {
                coordinator.completeTask(task, source: "main_window")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(2)
                if let feishuMeta {
                    feishuTag(feishuMeta)
                }
            }

            Spacer(minLength: 4)

            ApplePillButton(
                title: "今天",
                textColor: palette.accent,
                fill: palette.accent.opacity(0.12),
                hoverFill: palette.accent.opacity(0.22),
                horizontalPadding: 7,
                verticalPadding: 3,
                fontSize: 11
            ) {
                coordinator.moveTaskToToday(task)
            }

            AppleIconButton(
                systemName: "trash",
                tint: palette.secondaryText,
                hoverFill: palette.selectedFill,
                iconSize: 11.5,
                buttonSize: 26,
                helpText: "删除"
            ) {
                coordinator.deleteTask(task)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.7))
    }

    private func ruleCard(_ rule: RecurrenceRule) -> some View {
        let linked = coordinator.tasks.first(where: { $0.recurrenceRuleId == rule.id })
        let title = linked?.title ?? "循环习惯"
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
        let doneThisWeek = coordinator.completionLogs.filter {
            $0.recurrenceRuleId == rule.id && $0.completedAt >= weekStart
        }.count

        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(palette.primaryText)
            HStack {
                Text(rule.frequency == .daily ? "每天" : "每周")
                    .font(.system(size: 11))
                    .foregroundColor(palette.accent)
                Spacer()
                Text("本周 \(doneThisWeek)/\(rule.targetCountPerWeek) 次")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.success)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.7))
    }

    private func daySection(_ day: Date) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDateInToday(day)
        let dayTasks = coordinator.tasks.filter { t in
            let statusOk = showCompleted
                ? (t.status != .archived)
                : (t.status == .todo || t.status == .inProgress)
            guard statusOk else { return false }
            if let dt = t.effectiveTargetDate {
                return cal.isDate(dt, inSameDayAs: day)
            }
            return isToday && t.bucket == .today
        }
        .sorted { ($0.effectiveTargetDate ?? .distantFuture) < ($1.effectiveTargetDate ?? .distantFuture) }

        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isToday ? "今天 · \(df.string(from: day))" : df.string(from: day))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isToday ? palette.accent : palette.primaryText)
                Spacer()
                if !dayTasks.isEmpty {
                    Text("\(dayTasks.count) 项")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                }
            }

            if dayTasks.isEmpty {
                Text("暂无安排")
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText.opacity(0.8))
                    .padding(.vertical, 3)
            } else {
                ForEach(dayTasks) { task in
                    dayTaskRow(task)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.elevatedBackground.opacity(0.6)))
    }

    private func dayTaskRow(_ task: TaskItem) -> some View {
        let feishuMeta = coordinator.feishuMetaByTaskId[task.id]
        return HStack(spacing: 8) {
            AppleIconButton(
                systemName: task.status == .done ? "checkmark.circle.fill" : "circle",
                tint: task.status == .done ? palette.success : palette.secondaryText,
                hoverFill: palette.selectedFill,
                iconSize: 16,
                buttonSize: 28,
                helpText: task.status == .done ? "已完成" : "标记完成"
            ) {
                if task.status != .done {
                    coordinator.completeTask(task, source: "main_window")
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(task.title)
                        .strikethrough(task.status == .done)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(task.status == .done ? palette.secondaryText : palette.primaryText)
                    if let feishuMeta {
                        feishuTag(feishuMeta)
                    }
                }

                HStack(spacing: 8) {
                    if let dt = task.effectiveTargetDate {
                        if let end = feishuMeta?.endAt {
                            Text("\(timeOnly(dt)) - \(timeOnly(end))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(palette.secondaryText)
                        } else {
                            Text(timeOnly(dt))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(palette.secondaryText)
                        }
                    }
                    if task.isHardDeadline && feishuMeta == nil {
                        Text("重要节点")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(palette.accent)
                    }
                    if task.deferCount > 0 {
                        Text("顺延 \(task.deferCount) 次")
                            .font(.system(size: 10.5))
                            .foregroundColor(palette.secondaryText)
                    }
                }
            }

            Spacer(minLength: 4)

            if let feishuMeta, (feishuMeta.meetingURL != nil || feishuMeta.appLink != nil) {
                AppleIconButton(
                    systemName: "arrow.up.forward.app",
                    tint: .blue,
                    hoverFill: Color.blue.opacity(0.12),
                    iconSize: 13,
                    buttonSize: 28,
                    helpText: feishuMeta.kind == .calendarEvent ? "打开飞书日程/会议" : "在飞书中查看"
                ) {
                    coordinator.openFeishuLink(for: task)
                }
            }

            if task.status != .done && feishuMeta?.kind != .calendarEvent {
                ApplePillButton(
                    title: "顺延明天",
                    textColor: palette.secondaryText,
                    fill: palette.selectedFill.opacity(0.75),
                    hoverFill: palette.hoverFill,
                    horizontalPadding: 8,
                    verticalPadding: 4,
                    fontSize: 11
                ) {
                    coordinator.deferTaskToTomorrow(task)
                }
            }

            if feishuMeta == nil {
                AppleIconButton(
                    systemName: "trash",
                    tint: palette.secondaryText,
                    hoverFill: palette.selectedFill,
                    iconSize: 12,
                    buttonSize: 26,
                    helpText: "删除"
                ) {
                    coordinator.deleteTask(task)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.border, lineWidth: 0.7))
    }

    private func feishuTag(_ meta: FeishuExternalMeta) -> some View {
        let isEvent = meta.kind == .calendarEvent
        let color: Color = isEvent ? .blue : .teal
        return Text(isEvent ? "飞书日程" : "飞书任务")
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private func timeOnly(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }
}

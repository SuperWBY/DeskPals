import DeskPalsCore
import SwiftUI

struct TodayPopoverView: View {
    @ObservedObject var coordinator: AppCoordinator
    let onOpenMainWindow: (MainWindowTab) -> Void
    let onOpenQuickCapture: () -> Void
    let onClose: () -> Void

    @State private var showWeeklySection: Bool = false
    @State private var greetingLine: String = "我在这儿陪你。"
    @State private var showUndoComplete: Bool = false

    private var palette: ThemePalette {
        ThemePalette.resolve(coordinator.settings.themeMode)
    }

    private var todayTasks: [TaskItem] {
        coordinator.tasks.filter {
            ($0.status == .todo || $0.status == .inProgress)
                && ($0.bucket == .today || ($0.effectiveTargetDate.map { Calendar.current.isDateInToday($0) } ?? false))
        }
        .sorted { ($0.effectiveTargetDate ?? .distantFuture) < ($1.effectiveTargetDate ?? .distantFuture) }
    }

    private var inboxTasks: [TaskItem] {
        coordinator.tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .inbox }
    }

    private var weekTasks: [TaskItem] {
        coordinator.tasks.filter {
            ($0.status == .todo || $0.status == .inProgress)
                && $0.bucket == .scheduled
                && !($0.effectiveTargetDate.map { Calendar.current.isDateInToday($0) } ?? false)
        }
        .sorted { ($0.effectiveTargetDate ?? .distantFuture) < ($1.effectiveTargetDate ?? .distantFuture) }
    }

    private var doneTodayCount: Int {
        coordinator.tasks.filter {
            $0.status == .done && ($0.completedAt.map { Calendar.current.isDateInToday($0) } ?? false)
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header — 噜噜 speaking first; progress de-emphasized
            HStack(alignment: .top, spacing: 10) {
                if let pet = coordinator.currentPet {
                    PetThumbnailView(pack: pet, size: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(coordinator.currentPet?.manifest.name ?? "噜噜")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(palette.primaryText)
                        Text(coordinator.currentPersona.name)
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                    Text(greetingLine)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtleProgressCaption)
                        .font(.system(size: 10.5))
                        .foregroundColor(palette.secondaryText.opacity(0.85))
                }
                Spacer(minLength: 6)
                VStack(spacing: 4) {
                    if coordinator.settings.feishuSyncEnabled {
                        AppleIconButton(
                            systemName: "arrow.clockwise",
                            tint: palette.secondaryText,
                            hoverFill: palette.selectedFill,
                            iconSize: 12,
                            buttonSize: 28,
                            helpText: "刷新飞书日程"
                        ) {
                            Task { await coordinator.syncFeishuNow(silent: false) }
                        }
                    }
                    AppleIconButton(
                        systemName: "arrow.up.left.and.arrow.down.right",
                        tint: palette.secondaryText,
                        hoverFill: palette.selectedFill,
                        iconSize: 12,
                        buttonSize: 28,
                        helpText: "打开工作台"
                    ) {
                        onOpenMainWindow(.tasks)
                    }
                }
            }

            // Soft progress — visual whisper, not a dashboard counter strip
            let total = max(1, doneTodayCount + todayTasks.count)
            ProgressView(value: Double(doneTodayCount), total: Double(total))
                .tint(palette.success.opacity(0.85))
                .scaleEffect(x: 1, y: 0.7, anchor: .center)
                .opacity(0.55)

            if coordinator.lastUndoCompleteAvailable || showUndoComplete {
                HStack {
                    Text("刚才点完成了？")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.secondaryText)
                    Spacer()
                    ApplePillButton(
                        title: "我点错了",
                        textColor: palette.accent,
                        fill: palette.accent.opacity(0.14),
                        hoverFill: palette.accent.opacity(0.24),
                        horizontalPadding: 10,
                        verticalPadding: 6,
                        fontSize: 11,
                        minHeight: 28
                    ) {
                        coordinator.undoLastCompletedTask()
                        showUndoComplete = false
                    }
                }
                .padding(.horizontal, 4)
            }

            if coordinator.captureSession.hasUnfinishedContent {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12))
                        .foregroundColor(palette.accent)
                        .frame(width: 28, height: 28)
                    Text("刚才那句「\(coordinator.captureSession.shortPreviewSnippet)」我还留着～")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    Spacer()
                    ApplePillButton(
                        title: "接着写",
                        textColor: .white,
                        fill: palette.accent,
                        hoverFill: palette.accent.opacity(0.86),
                        horizontalPadding: 10,
                        verticalPadding: 6,
                        fontSize: 11,
                        minHeight: 28
                    ) {
                        onOpenQuickCapture()
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.accent.opacity(0.11)))
            }

            if coordinator.focusSecondsRemaining > 0 {
                HStack {
                    Image(systemName: "timer")
                        .foregroundColor(palette.accent)
                        .frame(width: 28, height: 28)
                    Text("我陪你专注中：\(formatSeconds(coordinator.focusSecondsRemaining))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    Spacer()
                    ApplePillButton(
                        title: "结束",
                        textColor: palette.secondaryText,
                        fill: palette.selectedFill,
                        hoverFill: palette.hoverFill,
                        horizontalPadding: 10,
                        verticalPadding: 6,
                        fontSize: 11,
                        minHeight: 28
                    ) {
                        coordinator.stopFocusTimer()
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.accent.opacity(0.12)))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("今天想一起做的", count: todayTasks.count)
                    if todayTasks.isEmpty {
                        Text("今天都忙完啦～按 \(coordinator.hotkeyDisplayLabel) 随时跟我说一句")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(todayTasks) { task in
                            taskRow(task)
                        }
                    }

                    sectionHeader("随手记", count: inboxTasks.count)
                    if inboxTasks.isEmpty {
                        Text("口袋空空的，挺好")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    } else {
                        ForEach(inboxTasks.prefix(6)) { task in
                            taskRow(task)
                        }
                    }

                    AppleCollapsibleSection(
                        title: "接下来几天",
                        count: weekTasks.count,
                        isExpanded: $showWeeklySection,
                        palette: palette
                    ) {
                        if weekTasks.isEmpty {
                            Text("近几天还很清静")
                                .font(.system(size: 12))
                                .foregroundColor(palette.secondaryText)
                                .padding(.horizontal, 4)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(weekTasks.prefix(8)) { task in
                                    taskRow(task)
                                }
                            }
                        }
                    }
                }
            }

            Divider().overlay(palette.border)

            HStack(spacing: 8) {
                ApplePillButton(
                    title: "记一条 (\(coordinator.hotkeyDisplayLabel))",
                    systemImage: "plus.circle.fill",
                    textColor: palette.accent,
                    fill: palette.accent.opacity(0.13),
                    hoverFill: palette.accent.opacity(0.22),
                    horizontalPadding: 10,
                    verticalPadding: 6,
                    fontSize: 12,
                    minHeight: 28
                ) {
                    onOpenQuickCapture()
                }

                Spacer()

                ApplePillButton(
                    title: "打开工作台",
                    textColor: palette.primaryText,
                    fill: palette.selectedFill,
                    hoverFill: palette.hoverFill,
                    horizontalPadding: 10,
                    verticalPadding: 6,
                    fontSize: 11.5,
                    minHeight: 28
                ) {
                    onOpenMainWindow(.tasks)
                }
            }
        }
        .padding(14)
        .frame(width: 360, height: 460)
        .background(
            ZStack {
                VisualEffectBackground(material: .popover, blendingMode: .withinWindow, state: .active)
                palette.cardBackground.opacity(0.45)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
        .preferredColorScheme(ThemePalette.preferredColorScheme(for: coordinator.settings.themeMode))
        .animation(.snappy(duration: 0.2), value: coordinator.tasks)
        .onAppear {
            coordinator.refreshPopoverGreeting { line in
                greetingLine = line
            }
        }
    }

    private var subtleProgressCaption: String {
        if todayTasks.isEmpty && doneTodayCount == 0 {
            return "今天还没有安排，想起来随时叫我"
        }
        if todayTasks.isEmpty {
            return "今天的都收好了"
        }
        if doneTodayCount == 0 {
            return "还有 \(todayTasks.count) 件小事在身边"
        }
        return "做完 \(doneTodayCount) 件 · 还有 \(todayTasks.count) 件"
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(palette.secondaryText)
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(palette.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(palette.selectedFill))
        }
    }

    private func taskRow(_ task: TaskItem) -> some View {
        let feishuMeta = coordinator.feishuMetaByTaskId[task.id]
        return HStack(spacing: 6) {
            AppleIconButton(
                systemName: "circle",
                tint: task.priority == .high ? palette.accent : palette.secondaryText,
                hoverFill: palette.selectedFill,
                iconSize: 15,
                buttonSize: 28,
                helpText: "完成"
            ) {
                coordinator.completeTask(task, source: "card")
                showUndoComplete = true
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(task.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    if let feishuMeta {
                        let isEvent = feishuMeta.kind == .calendarEvent
                        Text(isEvent ? "飞书日程" : "飞书")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(isEvent ? .blue : .teal)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill((isEvent ? Color.blue : Color.teal).opacity(0.14)))
                    }
                }
                if let dt = task.effectiveTargetDate {
                    Text(shortTime(dt, end: feishuMeta?.endAt))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(palette.secondaryText)
                }
            }

            Spacer(minLength: 4)

            if let feishuMeta, (feishuMeta.meetingURL != nil || feishuMeta.appLink != nil) {
                ApplePillButton(
                    title: "打开飞书",
                    textColor: .blue,
                    fill: Color.blue.opacity(0.10),
                    hoverFill: Color.blue.opacity(0.18),
                    horizontalPadding: 8,
                    verticalPadding: 5,
                    fontSize: 10.5,
                    minHeight: 28
                ) {
                    coordinator.openFeishuLink(for: task)
                }
            }

            ApplePillButton(
                title: "专注",
                textColor: palette.secondaryText,
                fill: palette.selectedFill,
                hoverFill: palette.hoverFill,
                horizontalPadding: 8,
                verticalPadding: 5,
                fontSize: 10.5,
                minHeight: 28
            ) {
                coordinator.startFocusTimer(minutes: task.estimatedMinutes, task: task)
                onClose()
            }

            if feishuMeta?.kind != .calendarEvent {
                ApplePillButton(
                    title: "明天再说",
                    textColor: palette.secondaryText,
                    fill: palette.selectedFill,
                    hoverFill: palette.hoverFill,
                    horizontalPadding: 8,
                    verticalPadding: 5,
                    fontSize: 10.5,
                    minHeight: 28
                ) {
                    coordinator.deferTaskToTomorrow(task)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.border, lineWidth: 0.6))
    }

    private func shortTime(_ date: Date, end: Date? = nil) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "M/d HH:mm"
        if let end {
            let ef = DateFormatter()
            ef.dateFormat = "HH:mm"
            return "\(df.string(from: date)) - \(ef.string(from: end))"
        }
        return df.string(from: date)
    }

    private func formatSeconds(_ secs: Int) -> String {
        String(format: "%02d:%02d", secs / 60, secs % 60)
    }
}

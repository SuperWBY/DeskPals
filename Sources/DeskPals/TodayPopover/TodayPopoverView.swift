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
            // Header
            HStack(spacing: 10) {
                if let pet = coordinator.currentPet {
                    PetThumbnailView(pack: pet, size: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(coordinator.currentPet?.manifest.name ?? "DeskPals")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(palette.primaryText)
                        Text("· \(coordinator.currentPersona.name)")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                    Text("已完成 \(doneTodayCount) · 今日 \(todayTasks.count) · 随手记 \(inboxTasks.count)")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                }
                Spacer()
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

            let total = max(1, doneTodayCount + todayTasks.count)
            ProgressView(value: Double(doneTodayCount), total: Double(total))
                .tint(palette.success)

            // Unfinished Option+K draft banner
            if coordinator.captureSession.hasUnfinishedContent {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12))
                        .foregroundColor(palette.accent)
                    Text("未写完：「\(coordinator.captureSession.shortPreviewSnippet)」")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    Spacer()
                    ApplePillButton(
                        title: "接着写完",
                        textColor: .white,
                        fill: palette.accent,
                        hoverFill: palette.accent.opacity(0.86),
                        horizontalPadding: 9,
                        verticalPadding: 4,
                        fontSize: 11
                    ) {
                        onOpenQuickCapture()
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.accent.opacity(0.11)))
            }

            // Active Focus Banner if running
            if coordinator.focusSecondsRemaining > 0 {
                HStack {
                    Image(systemName: "timer")
                        .foregroundColor(palette.accent)
                    Text("专注陪伴中：\(formatSeconds(coordinator.focusSecondsRemaining))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                    Spacer()
                    ApplePillButton(
                        title: "结束",
                        textColor: palette.secondaryText,
                        fill: palette.selectedFill,
                        hoverFill: palette.hoverFill,
                        horizontalPadding: 8,
                        verticalPadding: 3,
                        fontSize: 11
                    ) {
                        coordinator.stopFocusTimer()
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.accent.opacity(0.12)))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("今日日程与任务", count: todayTasks.count)
                    if todayTasks.isEmpty {
                        Text("今天都忙完啦～按 \(coordinator.hotkeyDisplayLabel) 随时记下新想法")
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
                        Text("暂无未排期小事")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    } else {
                        ForEach(inboxTasks.prefix(6)) { task in
                            taskRow(task)
                        }
                    }

                    AppleCollapsibleSection(
                        title: "近 7 天排期",
                        count: weekTasks.count,
                        isExpanded: $showWeeklySection,
                        palette: palette
                    ) {
                        if weekTasks.isEmpty {
                            Text("近几天暂无其他排期")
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
                    verticalPadding: 5,
                    fontSize: 12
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
                    verticalPadding: 5,
                    fontSize: 11.5
                ) {
                    onOpenMainWindow(.tasks)
                }
            }
        }
        .padding(14)
        .frame(width: 350, height: 440)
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
                helpText: "标记完成"
            ) {
                coordinator.completeTask(task, source: "card")
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(task.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    if let feishuMeta {
                        let isEvent = feishuMeta.kind == .calendarEvent
                        Text(isEvent ? "飞书日程" : "飞书任务")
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
                AppleIconButton(
                    systemName: "arrow.up.forward.app",
                    tint: .blue,
                    hoverFill: Color.blue.opacity(0.12),
                    iconSize: 12,
                    buttonSize: 26,
                    helpText: "在飞书中打开"
                ) {
                    coordinator.openFeishuLink(for: task)
                }
            }

            AppleIconButton(
                systemName: "play.circle",
                tint: palette.secondaryText,
                hoverFill: palette.selectedFill,
                iconSize: 13.5,
                buttonSize: 26,
                helpText: "开启专注陪跑"
            ) {
                coordinator.startFocusTimer(minutes: task.estimatedMinutes, task: task)
                onClose()
            }

            if feishuMeta?.kind != .calendarEvent {
                AppleIconButton(
                    systemName: "arrow.uturn.right",
                    tint: palette.secondaryText,
                    hoverFill: palette.selectedFill,
                    iconSize: 11.5,
                    buttonSize: 26,
                    helpText: "顺延到明天"
                ) {
                    coordinator.deferTaskToTomorrow(task)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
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

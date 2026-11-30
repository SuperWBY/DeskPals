import Foundation

public struct PendingBubblePayload: Identifiable, Equatable, Sendable {
    public var id: UUID { event.id }
    public var event: ReminderEvent
    public var task: TaskItem?
    public var isUrgent: Bool

    public init(event: ReminderEvent, task: TaskItem? = nil, isUrgent: Bool = false) {
        self.event = event
        self.task = task
        self.isUrgent = isUrgent
    }
}

/// Coordinates task-due / pre-due reminders, morning/afternoon/evening anchors,
/// smart nudge gating, and focus timer accompaniment.
public final class ReminderEngine: @unchecked Sendable {
    private var deliveredKeys = Set<String>()
    private var queuedEvents: [ReminderEvent] = []
    private let gate: SmartNudgeGate

    public init(gate: SmartNudgeGate = SmartNudgeGate()) {
        self.gate = gate
    }

    public func enqueue(_ event: ReminderEvent) {
        if !queuedEvents.contains(where: { $0.id == event.id }) {
            queuedEvents.append(event)
        }
    }

    /// Scans open tasks and time-of-day anchors, returning any newly triggered ReminderEvents
    /// that pass SmartNudgeGate right now.
    public func poll(
        tasks: [TaskItem],
        settings: AppSettings,
        persona: PersonaConfig,
        env: NudgeEnvironment,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (toDeliver: [PendingBubblePayload], silentBadges: [ReminderEvent]) {
        let dayKey = Self.dayIdentifier(for: now, calendar: calendar)

        // 1. Check task pre-reminders (T-15m) and due (T-0)
        for task in tasks where task.status == .todo || task.status == .inProgress {
            guard let target = task.effectiveTargetDate else { continue }
            let delta = target.timeIntervalSince(now)

            // Pre-reminder: between 15m and 1m before target
            if delta > 60 && delta <= 15 * 60 {
                let key = "pre:\(task.id.uuidString):\(dayKey)"
                if !deliveredKeys.contains(key) {
                    deliveredKeys.insert(key)
                    let msg = LocalFallbackParser.offlineReminderCopy(
                        for: task.title,
                        minutesLeft: max(1, Int(ceil(delta / 60))),
                        persona: persona.presetType
                    )
                    enqueue(ReminderEvent(
                        taskId: task.id,
                        type: .preReminder,
                        message: msg,
                        isHardDeadline: task.isHardDeadline,
                        scheduledAt: now
                    ))
                }
            }

            // Due reminder: target passed within last 10 minutes
            if delta <= 0 && delta >= -10 * 60 {
                let key = "due:\(task.id.uuidString):\(dayKey)"
                if !deliveredKeys.contains(key) {
                    deliveredKeys.insert(key)
                    let msg = LocalFallbackParser.offlineReminderCopy(
                        for: task.title,
                        minutesLeft: 0,
                        persona: persona.presetType
                    )
                    enqueue(ReminderEvent(
                        taskId: task.id,
                        type: .due,
                        message: msg,
                        isHardDeadline: task.isHardDeadline,
                        scheduledAt: now
                    ))
                }
            }
        }

        // 2. Daily anchors: Morning brief, Afternoon nudge, Evening settlement
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)

        if isWithinAnchorWindow(hour: hour, minute: minute, targetHour: settings.morningBriefHour, targetMinute: settings.morningBriefMinute) {
            let key = "anchor:morning:\(dayKey)"
            if !deliveredKeys.contains(key) {
                deliveredKeys.insert(key)
                let todayCount = tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket != .inbox }.count
                let msg = todayCount > 0
                    ? "早安！今天有 \(todayCount) 件安排，先挑 1 件最轻松的开始吧。"
                    : "早安！今天还没排任务，按 ⌥ + Space 随时丢给我～"
                enqueue(ReminderEvent(type: .morning, message: msg, scheduledAt: now))
            }
        }

        if isWithinAnchorWindow(hour: hour, minute: minute, targetHour: settings.afternoonNudgeHour, targetMinute: settings.afternoonNudgeMinute) {
            let key = "anchor:afternoon:\(dayKey)"
            if !deliveredKeys.contains(key) {
                deliveredKeys.insert(key)
                let openCount = tasks.filter { $0.status == .todo || $0.status == .inProgress }.count
                if openCount > 0 {
                    enqueue(ReminderEvent(
                        type: .nudge,
                        message: "下午啦！还有 \(openCount) 件小事待勾，要不要先做个 5 分钟热身？",
                        scheduledAt: now
                    ))
                }
            }
        }

        if isWithinAnchorWindow(hour: hour, minute: minute, targetHour: settings.eveningReviewHour, targetMinute: settings.eveningReviewMinute) {
            let key = "anchor:evening:\(dayKey)"
            if !deliveredKeys.contains(key) {
                deliveredKeys.insert(key)
                let remaining = tasks.filter { ($0.status == .todo || $0.status == .inProgress) && $0.bucket == .today }.count
                if remaining > 0 {
                    enqueue(ReminderEvent(
                        type: .evening,
                        message: "晚上好～今天还有 \(remaining) 件没收尾，点我一键顺延到明天，轻松下班！",
                        scheduledAt: now
                    ))
                }
            }
        }

        // 3. Evaluate queued events against SmartNudgeGate
        var toDeliver: [PendingBubblePayload] = []
        var silentBadges: [ReminderEvent] = []
        var stillWaiting: [ReminderEvent] = []

        for var ev in queuedEvents {
            let decision = gate.evaluate(event: ev, env: env, now: now)
            switch decision {
            case .showBubble:
                ev.deliveredAt = now
                let linkedTask = ev.taskId.flatMap { tid in tasks.first(where: { $0.id == tid }) }
                toDeliver.append(PendingBubblePayload(event: ev, task: linkedTask, isUrgent: ev.isHardDeadline))
            case .deferForPause:
                stillWaiting.append(ev)
            case .silentBadgeOnly, .silentMotionDowngrade:
                silentBadges.append(ev)
            }
        }

        queuedEvents = stillWaiting
        return (toDeliver, silentBadges)
    }

    private func isWithinAnchorWindow(hour: Int, minute: Int, targetHour: Int, targetMinute: Int) -> Bool {
        let nowMins = hour * 60 + minute
        let targetMins = targetHour * 60 + targetMinute
        return nowMins >= targetMins && nowMins <= targetMins + 10
    }

    private static func dayIdentifier(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

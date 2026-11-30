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
    private var lastCasualCheckInAt: Date = .distantPast
    private let gate: SmartNudgeGate

    public init(gate: SmartNudgeGate = SmartNudgeGate()) {
        self.gate = gate
    }

    public func enqueue(_ event: ReminderEvent) {
        if !queuedEvents.contains(where: { $0.id == event.id }) {
            queuedEvents.append(event)
        }
    }

    /// Scans open tasks and organic pet check-in moments, returning newly triggered ReminderEvents
    /// that pass SmartNudgeGate right now.
    public func poll(
        tasks: [TaskItem],
        settings: AppSettings,
        persona: PersonaConfig,
        env: NudgeEnvironment,
        appContext: AppContextCategory = .idle,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (toDeliver: [PendingBubblePayload], silentBadges: [ReminderEvent]) {
        let dayKey = Self.dayIdentifier(for: now, calendar: calendar)
        let openTasks = tasks.filter { $0.status == .todo || $0.status == .inProgress }

        // 1. Task gentle nudges (T-15m and due), phrased like a caring companion
        for task in openTasks {
            guard let target = task.effectiveTargetDate else { continue }
            let delta = target.timeIntervalSince(now)

            if delta > 60 && delta <= 15 * 60 {
                let key = "pre:\(task.id.uuidString):\(dayKey)"
                if !deliveredKeys.contains(key) {
                    deliveredKeys.insert(key)
                    let msg = LocalFallbackParser.offlineReminderCopy(
                        for: task.title,
                        minutesLeft: max(1, Int(ceil(delta / 60))),
                        persona: persona.presetType,
                        appContext: appContext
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

            if delta <= 0 && delta >= -10 * 60 {
                let key = "due:\(task.id.uuidString):\(dayKey)"
                if !deliveredKeys.contains(key) {
                    deliveredKeys.insert(key)
                    let msg = LocalFallbackParser.offlineReminderCopy(
                        for: task.title,
                        minutesLeft: 0,
                        persona: persona.presetType,
                        appContext: appContext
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

        // 2. Organic daily pet check-ins with deterministic daily jitter (-5...+12m) & 25m cooldown
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let canCasualCheckIn = settings.gentleCheckInsEnabled
            && now.timeIntervalSince(lastCasualCheckInAt) >= 25 * 60

        if canCasualCheckIn {
            let nextTask = openTasks
                .filter { $0.bucket != .inbox }
                .sorted { ($0.effectiveTargetDate ?? .distantFuture) < ($1.effectiveTargetDate ?? .distantFuture) }
                .first
            let openCount = openTasks.count

            let morningOffset = Self.organicOffsetMinutes(seed: "\(dayKey):morning")
            if isWithinAnchorWindow(hour: hour, minute: minute, targetHour: settings.morningBriefHour, targetMinute: settings.morningBriefMinute + morningOffset) {
                let key = "anchor:morning:\(dayKey)"
                if !deliveredKeys.contains(key) {
                    deliveredKeys.insert(key)
                    let msg: String
                    if let nextTask {
                        msg = "早呀～我蹲好准备陪你啦。待会儿要不要先看看「\(nextTask.title)」？"
                    } else {
                        msg = "早呀～今天桌面好清净呀，想到什么随时跟我说～"
                    }
                    enqueue(ReminderEvent(type: .morning, message: msg, scheduledAt: now))
                }
            }

            let afternoonOffset = Self.organicOffsetMinutes(seed: "\(dayKey):afternoon")
            if isWithinAnchorWindow(hour: hour, minute: minute, targetHour: settings.afternoonNudgeHour, targetMinute: settings.afternoonNudgeMinute + afternoonOffset) {
                let key = "anchor:afternoon:\(dayKey)"
                if !deliveredKeys.contains(key) && openCount > 0 {
                    deliveredKeys.insert(key)
                    let focusLead = nextTask.map { "「\($0.title)」" } ?? "手头那件小事"
                    enqueue(ReminderEvent(
                        type: .nudge,
                        message: "忙了一阵子记得喝口水～顺便看看\(focusLead)，要不要我陪你做 5 分钟？",
                        scheduledAt: now
                    ))
                }
            }

            let eveningOffset = Self.organicOffsetMinutes(seed: "\(dayKey):evening")
            if isWithinAnchorWindow(hour: hour, minute: minute, targetHour: settings.eveningReviewHour, targetMinute: settings.eveningReviewMinute + eveningOffset) {
                let key = "anchor:evening:\(dayKey)"
                if !deliveredKeys.contains(key) {
                    deliveredKeys.insert(key)
                    let remaining = openTasks.filter { $0.bucket == .today }.count
                    if remaining > 0 {
                        enqueue(ReminderEvent(
                            type: .evening,
                            message: "天色暗下来啦～今天还有 \(remaining) 件事没收尾，做不完的话我帮你挪到明天，安心休息～",
                            scheduledAt: now
                        ))
                    }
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
                if ev.type == .morning || ev.type == .nudge || ev.type == .evening {
                    lastCasualCheckInAt = now
                }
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

    private static func organicOffsetMinutes(seed: String) -> Int {
        var hash = 0
        for scalar in seed.unicodeScalars {
            hash = (hash &* 31) &+ Int(scalar.value)
        }
        // Range -5...+12 minutes so check-ins don't fire on exact :00 / :30 clock ticks
        return (abs(hash) % 18) - 5
    }

    private static func dayIdentifier(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

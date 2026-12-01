import Foundation

public struct PendingBubblePayload: Identifiable, Equatable, Sendable {
    public var id: UUID { event.id }
    public var event: ReminderEvent
    public var task: TaskItem?
    public var isUrgent: Bool
    /// Stable key used to mark delivery only after the bubble actually shows.
    public var deliveryKey: String

    public init(event: ReminderEvent, task: TaskItem? = nil, isUrgent: Bool = false, deliveryKey: String) {
        self.event = event
        self.task = task
        self.isUrgent = isUrgent
        self.deliveryKey = deliveryKey
    }
}

/// Coordinates task-due / pre-due reminders, morning/afternoon/evening anchors,
/// smart nudge gating, and idle companion chatter.
public final class ReminderEngine: @unchecked Sendable {
    private var deliveredKeys = Set<String>()
    private var inFlightKeys = Set<String>()
    private var queued: [(event: ReminderEvent, deliveryKey: String)] = []
    private var lastCasualCheckInAt: Date = .distantPast
    private var lastIdleChatterAt: Date = .distantPast
    private var lastUndatedNudgeAt: Date = .distantPast
    private let gate: SmartNudgeGate

    /// At most one bubble per poll so multiple dues stay queued instead of dropping.
    public var maxDeliveriesPerPoll: Int = 1

    public init(gate: SmartNudgeGate = SmartNudgeGate()) {
        self.gate = gate
    }

    public func enqueue(_ event: ReminderEvent, deliveryKey: String) {
        if deliveredKeys.contains(deliveryKey) { return }
        if queued.contains(where: { $0.deliveryKey == deliveryKey }) { return }
        queued.append((event, deliveryKey))
    }

    /// Call only after the bubble is actually shown on screen.
    public func markDelivered(deliveryKey: String, at now: Date = Date()) {
        deliveredKeys.insert(deliveryKey)
        inFlightKeys.remove(deliveryKey)
        queued.removeAll { $0.deliveryKey == deliveryKey }
        if deliveryKey.hasPrefix("anchor:")
            || deliveryKey.hasPrefix("idle:")
            || deliveryKey.hasPrefix("undated:")
            || deliveryKey.hasPrefix("inbox:") {
            lastCasualCheckInAt = now
        }
    }

    public func isDelivered(_ deliveryKey: String) -> Bool {
        deliveredKeys.contains(deliveryKey)
    }

    public var queuedCount: Int { queued.count }

    /// Scans open tasks and organic pet check-in moments.
    /// Keys are marked delivered only via `markDelivered` after the bubble shows.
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
        let chatter = settings.companionChatterFrequency
        let canCasual = chatter != .quiet && settings.gentleCheckInsEnabled

        enqueueTaskReminders(openTasks: openTasks, dayKey: dayKey, persona: persona, appContext: appContext, now: now)

        if canCasual {
            enqueueDailyAnchors(
                openTasks: openTasks,
                dayKey: dayKey,
                settings: settings,
                persona: persona,
                now: now,
                calendar: calendar
            )
            enqueueUndatedAndInboxNudges(
                openTasks: openTasks,
                dayKey: dayKey,
                persona: persona,
                chatter: chatter,
                now: now
            )
            enqueueIdleChatterIfNeeded(
                openTasks: openTasks,
                dayKey: dayKey,
                persona: persona,
                chatter: chatter,
                env: env,
                now: now,
                calendar: calendar
            )
        }

        var toDeliver: [PendingBubblePayload] = []
        var silentBadges: [ReminderEvent] = []
        var stillWaiting: [(event: ReminderEvent, deliveryKey: String)] = []

        for item in queued {
            if deliveredKeys.contains(item.deliveryKey) {
                continue
            }
            if inFlightKeys.contains(item.deliveryKey) {
                stillWaiting.append(item)
                continue
            }

            let decision = gate.evaluate(event: item.event, env: env, now: now)
            switch decision {
            case .showBubble:
                if toDeliver.count < maxDeliveriesPerPoll {
                    let linkedTask = item.event.taskId.flatMap { tid in tasks.first(where: { $0.id == tid }) }
                    toDeliver.append(PendingBubblePayload(
                        event: item.event,
                        task: linkedTask,
                        isUrgent: item.event.isHardDeadline,
                        deliveryKey: item.deliveryKey
                    ))
                    inFlightKeys.insert(item.deliveryKey)
                    stillWaiting.append(item)
                } else {
                    stillWaiting.append(item)
                }
            case .deferForPause:
                stillWaiting.append(item)
            case .silentBadgeOnly:
                silentBadges.append(item.event)
                if !item.event.isHardDeadline {
                    stillWaiting.append(item)
                }
            case .silentMotionDowngrade:
                silentBadges.append(item.event)
                stillWaiting.append(item)
            }
        }

        queued = stillWaiting
        return (toDeliver, silentBadges)
    }

    // MARK: - Enqueue helpers

    private func enqueueTaskReminders(
        openTasks: [TaskItem],
        dayKey: String,
        persona: PersonaConfig,
        appContext: AppContextCategory,
        now: Date
    ) {
        for task in openTasks {
            guard let target = task.effectiveTargetDate else { continue }
            let delta = target.timeIntervalSince(now)

            if delta > 60 && delta <= 15 * 60 {
                let key = "pre:\(task.id.uuidString):\(dayKey)"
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
                ), deliveryKey: key)
            }

            if delta <= 0 && delta >= -10 * 60 {
                let key = "due:\(task.id.uuidString):\(dayKey)"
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
                ), deliveryKey: key)
            }
        }
    }

    private func enqueueDailyAnchors(
        openTasks: [TaskItem],
        dayKey: String,
        settings: AppSettings,
        persona: PersonaConfig,
        now: Date,
        calendar: Calendar
    ) {
        let nextTask = openTasks
            .filter { $0.bucket != .inbox }
            .sorted { ($0.effectiveTargetDate ?? .distantFuture) < ($1.effectiveTargetDate ?? .distantFuture) }
            .first
        let openTodayCount = openTasks.filter { $0.bucket == .today }.count
        let speechCtx = PetSpeechLibrary.SpeechContext(
            openTodayCount: openTodayCount,
            nextTaskTitle: nextTask?.title,
            hour: calendar.component(.hour, from: now),
            seed: dayKey
        )

        enqueueAnchorIfNeeded(
            kind: .morning,
            key: "anchor:morning:\(dayKey)",
            targetHour: settings.morningBriefHour,
            targetMinute: settings.morningBriefMinute,
            offsetSeed: "\(dayKey):morning",
            now: now,
            calendar: calendar,
            message: PetSpeechLibrary.line(for: .morning, persona: persona.presetType, context: speechCtx)
        )

        if !openTasks.isEmpty {
            enqueueAnchorIfNeeded(
                kind: .nudge,
                key: "anchor:afternoon:\(dayKey)",
                targetHour: settings.afternoonNudgeHour,
                targetMinute: settings.afternoonNudgeMinute,
                offsetSeed: "\(dayKey):afternoon",
                now: now,
                calendar: calendar,
                message: PetSpeechLibrary.line(for: .afternoon, persona: persona.presetType, context: speechCtx)
            )
        }

        enqueueAnchorIfNeeded(
            kind: .evening,
            key: "anchor:evening:\(dayKey)",
            targetHour: settings.eveningReviewHour,
            targetMinute: settings.eveningReviewMinute,
            offsetSeed: "\(dayKey):evening",
            now: now,
            calendar: calendar,
            message: PetSpeechLibrary.line(for: .evening, persona: persona.presetType, context: speechCtx)
        )
    }

    private func enqueueUndatedAndInboxNudges(
        openTasks: [TaskItem],
        dayKey: String,
        persona: PersonaConfig,
        chatter: CompanionChatterFrequency,
        now: Date
    ) {
        let undatedInterval: TimeInterval = chatter == .chatty ? 45 * 60 : 90 * 60
        guard now.timeIntervalSince(lastUndatedNudgeAt) >= undatedInterval else { return }
        guard now.timeIntervalSince(lastCasualCheckInAt) >= chatter.minGapBetweenChatterSeconds else { return }

        let undatedToday = openTasks.filter { $0.bucket == .today && $0.effectiveTargetDate == nil }
        let inbox = openTasks.filter { $0.bucket == .inbox }

        if let target = undatedToday.first {
            let key = "undated:\(target.id.uuidString):\(dayKey)"
            let msg = PetSpeechLibrary.line(
                for: .undatedNudge,
                persona: persona.presetType,
                context: PetSpeechLibrary.SpeechContext(nextTaskTitle: target.title, seed: key)
            )
            enqueue(ReminderEvent(taskId: target.id, type: .nudge, message: msg, scheduledAt: now), deliveryKey: key)
            lastUndatedNudgeAt = now
        } else if let target = inbox.first {
            let key = "inbox:\(target.id.uuidString):\(dayKey)"
            let msg = PetSpeechLibrary.line(
                for: .inboxNudge,
                persona: persona.presetType,
                context: PetSpeechLibrary.SpeechContext(nextTaskTitle: target.title, seed: key)
            )
            enqueue(ReminderEvent(taskId: target.id, type: .nudge, message: msg, scheduledAt: now), deliveryKey: key)
            lastUndatedNudgeAt = now
        }
    }

    private func enqueueIdleChatterIfNeeded(
        openTasks: [TaskItem],
        dayKey: String,
        persona: PersonaConfig,
        chatter: CompanionChatterFrequency,
        env: NudgeEnvironment,
        now: Date,
        calendar: Calendar
    ) {
        let gap = chatter.minGapBetweenChatterSeconds
        guard now.timeIntervalSince(lastIdleChatterAt) >= gap else { return }
        guard now.timeIntervalSince(lastCasualCheckInAt) >= gap else { return }
        guard env.secondsSinceLastInput >= 4.0 else { return }

        let slot = Int(now.timeIntervalSince1970) / Int(max(60, gap))
        let key = "idle:\(dayKey):\(slot)"
        let msg = PetSpeechLibrary.line(
            for: .idleCheckIn,
            persona: persona.presetType,
            context: PetSpeechLibrary.SpeechContext(
                openTodayCount: openTasks.count,
                hour: calendar.component(.hour, from: now),
                seed: key
            )
        )
        enqueue(ReminderEvent(type: .nudge, message: msg, scheduledAt: now), deliveryKey: key)
        lastIdleChatterAt = now
    }

    private func enqueueAnchorIfNeeded(
        kind: ReminderType,
        key: String,
        targetHour: Int,
        targetMinute: Int,
        offsetSeed: String,
        now: Date,
        calendar: Calendar,
        message: String
    ) {
        if deliveredKeys.contains(key) { return }
        let offset = Self.organicOffsetMinutes(seed: offsetSeed)
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let nowMins = hour * 60 + minute
        let targetMins = targetHour * 60 + targetMinute + offset

        // In-window OR missed earlier today → catch up at next idle moment.
        let inWindow = nowMins >= targetMins && nowMins <= targetMins + 10
        let missedSameDay = nowMins > targetMins + 10
        guard inWindow || missedSameDay else { return }

        enqueue(ReminderEvent(type: kind, message: message, scheduledAt: now), deliveryKey: key)
    }

    private static func organicOffsetMinutes(seed: String) -> Int {
        var hash = 0
        for scalar in seed.unicodeScalars {
            hash = (hash &* 31) &+ Int(scalar.value)
        }
        return (abs(hash) % 18) - 5
    }

    private static func dayIdentifier(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

import Foundation

public struct NudgeEnvironment: Equatable, Sendable {
    public var isDND: Bool
    public var isFullscreenVideoOrPresentation: Bool
    public var isInMeeting: Bool
    public var secondsSinceLastInput: TimeInterval
    public var appJustSwitched: Bool

    public init(
        isDND: Bool = false,
        isFullscreenVideoOrPresentation: Bool = false,
        isInMeeting: Bool = false,
        secondsSinceLastInput: TimeInterval = 10,
        appJustSwitched: Bool = false
    ) {
        self.isDND = isDND
        self.isFullscreenVideoOrPresentation = isFullscreenVideoOrPresentation
        self.isInMeeting = isInMeeting
        self.secondsSinceLastInput = secondsSinceLastInput
        self.appJustSwitched = appJustSwitched
    }

    public var isUserBusy: Bool {
        isDND || isFullscreenVideoOrPresentation || isInMeeting
    }
}

public enum NudgeGateDecision: Equatable, Sendable {
    /// Present the full non-activating comic bubble with action buttons.
    case showBubble
    /// Delay presentation and wait for a typing pause or window switch.
    case deferForPause
    /// Stay silent and only update the subtle head badge icon (hard deadline + DND).
    case silentBadgeOnly
    /// Soft events past max delay while still busy: keep badge, stay queued.
    case silentMotionDowngrade
}

/// Evaluates when a reminder can politely appear without breaking user flow.
public struct SmartNudgeGate: Sendable {
    public var typingPauseThresholdSeconds: TimeInterval
    public var maxDelaySeconds: TimeInterval

    public init(typingPauseThresholdSeconds: TimeInterval = 3.0, maxDelaySeconds: TimeInterval = 600.0) {
        self.typingPauseThresholdSeconds = typingPauseThresholdSeconds
        self.maxDelaySeconds = maxDelaySeconds
    }

    public func evaluate(event: ReminderEvent, env: NudgeEnvironment, now: Date = Date()) -> NudgeGateDecision {
        // Hard deadlines bypass typing-pause throttling unless user explicitly silenced via DND
        if event.isHardDeadline {
            if env.isDND {
                return .silentBadgeOnly
            }
            if env.isFullscreenVideoOrPresentation || env.isInMeeting {
                return .deferForPause
            }
            return .showBubble
        }

        // Soft companions: never drop while busy — queue and speak when free.
        if env.isDND || env.isFullscreenVideoOrPresentation || env.isInMeeting {
            return .deferForPause
        }

        if env.appJustSwitched || env.secondsSinceLastInput >= typingPauseThresholdSeconds {
            return .showBubble
        }

        let elapsedDelay = now.timeIntervalSince(event.scheduledAt)
        if elapsedDelay >= maxDelaySeconds {
            // Still typing: hint via motion, but caller should keep event queued.
            return .silentMotionDowngrade
        }

        return .deferForPause
    }
}

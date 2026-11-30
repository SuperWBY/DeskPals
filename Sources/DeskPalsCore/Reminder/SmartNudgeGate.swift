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
}

public enum NudgeGateDecision: Equatable, Sendable {
    /// Present the full non-activating comic bubble with action buttons.
    case showBubble
    /// Delay presentation and wait for a typing pause or window switch.
    case deferForPause
    /// Stay silent and only update the subtle head badge icon.
    case silentBadgeOnly
    /// Max delay exceeded: downgrade to subtle silent wiggle / badge without text popup.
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
            return .showBubble
        }

        if env.isDND || env.isFullscreenVideoOrPresentation || env.isInMeeting {
            return .silentBadgeOnly
        }

        let elapsedDelay = now.timeIntervalSince(event.scheduledAt)
        if env.appJustSwitched || env.secondsSinceLastInput >= typingPauseThresholdSeconds {
            return .showBubble
        }

        if elapsedDelay >= maxDelaySeconds {
            return .silentMotionDowngrade
        }

        return .deferForPause
    }
}

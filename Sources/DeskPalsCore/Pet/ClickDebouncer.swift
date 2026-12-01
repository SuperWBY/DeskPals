import Foundation

/// Distinguishes a true single click from the first click of a double-click sequence.
/// Arm a pending single-click, then either confirm it after `interval` or cancel when a second click arrives.
public final class ClickDebouncer: @unchecked Sendable {
    public private(set) var pendingSingleClick: Bool = false
    private var confirmDeadline: Date?
    private let interval: TimeInterval
    private let now: () -> Date

    public init(interval: TimeInterval = 0.5, now: @escaping () -> Date = { Date() }) {
        self.interval = max(0.05, interval)
        self.now = now
    }

    /// Default macOS double-click interval when AppKit is unavailable (tests / Linux).
    public static let defaultInterval: TimeInterval = 0.5

    /// Record a mouse-up click. Returns whether a single-click should fire immediately
    /// (never for clickCount == 1 — those are always deferred) or a double-click.
    public enum Outcome: Equatable, Sendable {
        case waitForSingleConfirm
        case fireDoubleClick
        case ignore
    }

    public func handleMouseUp(clickCount: Int) -> Outcome {
        if clickCount >= 2 {
            pendingSingleClick = false
            confirmDeadline = nil
            return .fireDoubleClick
        }
        if clickCount == 1 {
            pendingSingleClick = true
            confirmDeadline = now().addingTimeInterval(interval)
            return .waitForSingleConfirm
        }
        return .ignore
    }

    /// Call after `interval` (or on a tick). Returns true exactly once when a pending
    /// single click has waited long enough without a following double click.
    public func confirmSingleClickIfDue(at date: Date? = nil) -> Bool {
        guard pendingSingleClick, let deadline = confirmDeadline else { return false }
        let t = date ?? now()
        guard t >= deadline else { return false }
        pendingSingleClick = false
        confirmDeadline = nil
        return true
    }

    public func cancelPending() {
        pendingSingleClick = false
        confirmDeadline = nil
    }
}

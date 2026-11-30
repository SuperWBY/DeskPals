import Foundation

public struct PetStateSnapshot: Equatable, Sendable {
    public var state: PetAnimationState
    public var badge: String?
    public var priorityTier: Int

    public init(state: PetAnimationState, badge: String? = nil, priorityTier: Int) {
        self.state = state
        self.badge = badge
        self.priorityTier = priorityTier
    }
}

/// 6-tier priority state machine arbitrating pet animation states:
/// 1) Urgent reminder / hard alert
/// 2) Physical drag
/// 3) Instant mouse / celebration / one-shot interaction
/// 3.5) Locomotion (autonomous walkLeft / walkRight / jump)
/// 4) Focus timer accompaniment
/// 5) Task overload / DND / sleep
/// 6) Foreground App & Spatial anchor context -> Idle
public final class PetStateMachine: @unchecked Sendable {
    public private(set) var isUrgentReminding: Bool = false
    public private(set) var isGentleReminding: Bool = false
    public private(set) var isDragging: Bool = false
    public private(set) var isHovering: Bool = false
    public private(set) var isRubbing: Bool = false
    public private(set) var locomotionState: PetAnimationState?
    public private(set) var isFocusing: Bool = false
    public private(set) var isOverloaded: Bool = false
    public private(set) var isDND: Bool = false
    public private(set) var appContext: AppContextCategory = .idle
    public private(set) var anchorMode: SpatialAnchorMode = .windowTopEdge
    public private(set) var previewOverrideState: PetAnimationState?

    private var oneShotState: PetAnimationState?
    private var oneShotBadge: String?
    private var oneShotExpiresAt: Date?

    public init() {}

    public func setPreviewOverride(_ state: PetAnimationState?) {
        previewOverrideState = state
    }

    public func triggerOneShot(_ state: PetAnimationState, badge: String? = nil, duration: TimeInterval = 2.0, now: Date = Date()) {
        oneShotState = state
        oneShotBadge = badge
        oneShotExpiresAt = now.addingTimeInterval(duration)
    }

    public func setDragging(_ dragging: Bool) {
        isDragging = dragging
    }

    public func setHovering(_ hovering: Bool) {
        isHovering = hovering
    }

    public func setRubbing(_ rubbing: Bool) {
        isRubbing = rubbing
    }

    public func setLocomotionState(_ state: PetAnimationState?) {
        switch state {
        case .walkLeft, .walkRight, .jump, .walk:
            locomotionState = state
        default:
            locomotionState = nil
        }
    }

    public func setUrgentReminding(_ active: Bool) {
        isUrgentReminding = active
    }

    public func setGentleReminding(_ active: Bool) {
        isGentleReminding = active
    }

    public func setFocusing(_ focusing: Bool) {
        isFocusing = focusing
    }

    public func setOverloaded(_ overloaded: Bool) {
        isOverloaded = overloaded
    }

    public func setDND(_ dnd: Bool) {
        isDND = dnd
    }

    public func setContext(appCategory: AppContextCategory, anchor: SpatialAnchorMode) {
        appContext = appCategory
        anchorMode = anchor
    }

    public func resolve(now: Date = Date()) -> PetStateSnapshot {
        if let previewOverrideState {
            return PetStateSnapshot(state: previewOverrideState, badge: nil, priorityTier: 0)
        }

        if let exp = oneShotExpiresAt, now >= exp {
            oneShotState = nil
            oneShotBadge = nil
            oneShotExpiresAt = nil
        }

        // Tier 1: Urgent reminder
        if isUrgentReminding {
            return PetStateSnapshot(state: .remind, badge: "❗", priorityTier: 1)
        }

        // Tier 2: Dragging
        if isDragging {
            return PetStateSnapshot(state: .drag, badge: nil, priorityTier: 2)
        }

        // Tier 3: Instant interaction / One-shot (celebrate, poke, rub, hover, gentle remind)
        if let oneShotState {
            return PetStateSnapshot(state: oneShotState, badge: oneShotBadge, priorityTier: 3)
        }
        if isRubbing {
            return PetStateSnapshot(state: .happy, badge: "❤️", priorityTier: 3)
        }
        if isGentleReminding {
            return PetStateSnapshot(state: .remind, badge: "🔔", priorityTier: 3)
        }
        if isHovering {
            return PetStateSnapshot(state: .hover, badge: nil, priorityTier: 3)
        }

        // Tier 3.5: Autonomous locomotion (walkLeft / walkRight / jump)
        if let locomotionState, !isDND, appContext != .meeting {
            return PetStateSnapshot(state: locomotionState, badge: nil, priorityTier: 3)
        }

        // Tier 4: Focus timer accompaniment
        if isFocusing {
            return PetStateSnapshot(state: .coding, badge: "⚡", priorityTier: 4)
        }

        // Tier 5: DND / Meeting / Overload
        if isDND || appContext == .meeting {
            return PetStateSnapshot(state: .sleep, badge: "💤", priorityTier: 5)
        }
        if isOverloaded {
            return PetStateSnapshot(state: .remind, badge: "💧", priorityTier: 5)
        }

        // Tier 6: Spatial anchor + Foreground App context
        if anchorMode == .screenSideLeft || anchorMode == .screenSideRight {
            return PetStateSnapshot(state: .peekSide, badge: nil, priorityTier: 6)
        }

        switch appContext {
        case .coding:
            return PetStateSnapshot(state: .coding, badge: nil, priorityTier: 6)
        case .writing:
            return PetStateSnapshot(state: .writing, badge: nil, priorityTier: 6)
        case .browser:
            return PetStateSnapshot(state: .browser, badge: nil, priorityTier: 6)
        case .media:
            return PetStateSnapshot(state: .media, badge: "🎵", priorityTier: 6)
        case .chat:
            if anchorMode == .windowTopEdge || anchorMode == .dockTopEdge {
                return PetStateSnapshot(state: .sitEdge, badge: nil, priorityTier: 6)
            }
            return PetStateSnapshot(state: .idle, badge: nil, priorityTier: 6)
        case .meeting:
            return PetStateSnapshot(state: .sleep, badge: "💤", priorityTier: 6)
        case .idle:
            if anchorMode == .windowTopEdge || anchorMode == .dockTopEdge {
                return PetStateSnapshot(state: .sitEdge, badge: nil, priorityTier: 6)
            }
            return PetStateSnapshot(state: .idle, badge: nil, priorityTier: 6)
        }
    }
}

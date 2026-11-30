import AppKit
import DeskPalsCore
import Foundation

/// Drives smooth, realistic desktop locomotion:
/// - Autonomous walking (`walkLeft` / `walkRight`) along safe horizontal spans on window top edges or Dock
/// - Parabolic `jump` arcs when transitioning between windows with noticeable elevation difference
/// - Zero timer overhead while resting; interrupts immediately upon user drag/hover/click
@MainActor
final class PetLocomotionController {
    var onMoveStep: ((CGPoint) -> Void)?
    var onLocomotionStateChanged: ((PetAnimationState?) -> Void)?

    private var moveTimer: Timer?
    private var roamSchedulerTimer: Timer?
    private var currentOrigin: CGPoint = .zero
    private var startOrigin: CGPoint = .zero
    private var targetOrigin: CGPoint = .zero
    private var moveElapsed: TimeInterval = 0
    private var moveDuration: TimeInterval = 0
    private var isJumpingArc = false

    private(set) var isMoving = false

    func syncCurrentOrigin(_ origin: CGPoint) {
        if !isMoving {
            currentOrigin = origin
        }
    }

    func startRoamingSchedule(provider: @escaping () -> (enabled: Bool, rangeX: ClosedRange<CGFloat>, y: CGFloat)?) {
        roamSchedulerTimer?.invalidate()
        roamSchedulerTimer = Timer.scheduledTimer(withTimeInterval: 12.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isMoving, let info = provider(), info.enabled else { return }
                let span = info.rangeX.upperBound - info.rangeX.lowerBound
                guard span > 65 else { return }

                let candidateX = CGFloat.random(in: info.rangeX)
                let deltaX = abs(candidateX - self.currentOrigin.x)
                guard deltaX > 36 else { return }

                let shouldHop = Int.random(in: 0..<5) == 0
                if shouldHop {
                    self.jump(from: self.currentOrigin, to: CGPoint(x: candidateX, y: info.y), arcHeight: 28)
                } else {
                    self.walk(from: self.currentOrigin, to: CGPoint(x: candidateX, y: info.y))
                }
            }
        }
    }

    func transition(from: CGPoint, to: CGPoint) {
        let dx = abs(to.x - from.x)
        let dy = abs(to.y - from.y)
        if dx < 14 && dy < 14 {
            cancel()
            currentOrigin = to
            onMoveStep?(to)
            return
        }

        // Across different window elevations -> playful parabolic jump!
        if dy > 24 || dx > 420 {
            jump(from: from, to: to, arcHeight: max(30, min(68, dy * 0.3 + 26)))
        } else {
            walk(from: from, to: to)
        }
    }

    func walk(from: CGPoint, to: CGPoint) {
        stopMotionTimer()
        startOrigin = from
        currentOrigin = from
        targetOrigin = to
        isJumpingArc = false
        let distance = hypot(to.x - from.x, to.y - from.y)
        moveDuration = max(0.35, min(3.2, TimeInterval(distance / 95.0)))
        moveElapsed = 0
        isMoving = true

        let state: PetAnimationState = (to.x >= from.x) ? .walkRight : .walkLeft
        onLocomotionStateChanged?(state)
        startMotionTimer()
    }

    func jump(from: CGPoint, to: CGPoint, arcHeight: CGFloat = 36) {
        stopMotionTimer()
        startOrigin = from
        currentOrigin = from
        targetOrigin = to
        isJumpingArc = true
        moveDuration = 0.55
        moveElapsed = 0
        isMoving = true
        onLocomotionStateChanged?(.jump)
        startMotionTimer(arcHeight: arcHeight)
    }

    func cancel() {
        let wasMoving = isMoving
        stopMotionTimer()
        isMoving = false
        if wasMoving {
            onLocomotionStateChanged?(nil)
        }
    }

    private func startMotionTimer(arcHeight: CGFloat = 34) {
        let dt = 1.0 / 30.0
        moveTimer = Timer.scheduledTimer(withTimeInterval: dt, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.moveElapsed += dt
                let rawT = min(1.0, self.moveElapsed / max(0.01, self.moveDuration))
                let t = self.isJumpingArc ? rawT : (rawT < 0.5 ? 2 * rawT * rawT : 1 - pow(-2 * rawT + 2, 2) / 2)

                var x = self.startOrigin.x + (self.targetOrigin.x - self.startOrigin.x) * CGFloat(t)
                var y = self.startOrigin.y + (self.targetOrigin.y - self.startOrigin.y) * CGFloat(t)
                if self.isJumpingArc {
                    let parabola = 4.0 * CGFloat(rawT) * (1.0 - CGFloat(rawT))
                    y += arcHeight * parabola
                }

                if rawT >= 1.0 {
                    x = self.targetOrigin.x
                    y = self.targetOrigin.y
                    self.currentOrigin = CGPoint(x: x, y: y)
                    self.onMoveStep?(self.currentOrigin)
                    self.cancel()
                } else {
                    self.currentOrigin = CGPoint(x: x, y: y)
                    self.onMoveStep?(self.currentOrigin)
                }
            }
        }
    }

    private func stopMotionTimer() {
        moveTimer?.invalidate()
        moveTimer = nil
    }
}

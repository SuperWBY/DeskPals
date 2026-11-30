import AppKit
import ApplicationServices
import Foundation

/// Monitors typing bursts / idle duration via CGEventSource and samples global pointer location at ~15fps.
final class ActivityIdleDetector {
    var onPointerMoved: ((CGPoint) -> Void)?
    private var timer: Timer?
    private var lastMouseLocation: CGPoint = .zero

    func start() {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let loc = NSEvent.mouseLocation
            if abs(loc.x - self.lastMouseLocation.x) > 1.5 || abs(loc.y - self.lastMouseLocation.y) > 1.5 {
                self.lastMouseLocation = loc
                self.onPointerMoved?(loc)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func secondsSinceLastKeyOrMouseInput() -> TimeInterval {
        let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return min(keyIdle, mouseIdle)
    }
}

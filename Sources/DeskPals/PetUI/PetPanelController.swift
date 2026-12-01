import AppKit
import DeskPalsCore
import Foundation

final class NonActivatingFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Manages the L1 transparent always-on-top desktop pet panel.
final class PetPanelController {
    let panel: NonActivatingFloatingPanel
    let canvasView: PetCanvasView

    init(initialSize: CGSize = CGSize(width: 118, height: 118)) {
        panel = NonActivatingFloatingPanel(
            contentRect: NSRect(origin: CGPoint(x: 400, y: 300), size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        canvasView = PetCanvasView(frame: NSRect(origin: .zero, size: initialSize))
        canvasView.autoresizingMask = [.width, .height]
        panel.contentView = canvasView
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    var isVisible: Bool {
        panel.isVisible
    }

    func setSize(_ size: CGSize, anchorOrigin: CGPoint? = nil) {
        var frame = panel.frame
        let oldCenterX = frame.midX
        frame.size = size
        if let anchorOrigin {
            frame.origin = anchorOrigin
        } else {
            frame.origin.x = oldCenterX - size.width / 2
        }
        panel.setFrame(frame, display: true)
    }

    func move(to origin: CGPoint, animated: Bool) {
        var frame = panel.frame
        frame.origin = origin
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }
}

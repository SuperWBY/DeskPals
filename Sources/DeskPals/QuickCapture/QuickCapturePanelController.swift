import AppKit
import DeskPalsCore
import SwiftUI

final class SpotlightPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class QuickCapturePanelController {
    private var panel: SpotlightPanel?
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        guard let coordinator else { return }
        if panel == nil {
            let p = SpotlightPanel(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 210),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .modalPanel
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            self.panel = p
        }

        let rootView = QuickCaptureView(
            coordinator: coordinator,
            onPreferredHeightChange: { [weak self] h in
                self?.updateHeight(h)
            },
            onClose: { [weak self] in self?.hide() }
        )
        let hosting = NSHostingView(rootView: rootView)
        panel?.contentView = hosting

        let screen = NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame
        let w: CGFloat = 640
        let h: CGFloat = 210
        let x = vis.midX - w / 2
        let y = min(vis.maxY - h - 70, vis.midY + 90)
        panel?.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)

        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func updateHeight(_ targetHeight: CGFloat) {
        guard let panel else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame
        let newH = min(max(150, ceil(targetHeight)), max(240, vis.height - 90))
        if abs(panel.frame.height - newH) <= 2 { return }
        let newY = max(vis.minY + 30, panel.frame.maxY - newH)
        panel.setFrame(
            NSRect(x: panel.frame.origin.x, y: newY, width: 640, height: newH),
            display: true,
            animate: false
        )
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

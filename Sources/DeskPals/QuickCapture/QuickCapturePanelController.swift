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
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 320),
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
            onClose: { [weak self] in self?.hide() }
        )
        let hosting = NSHostingView(rootView: rootView)
        panel?.contentView = hosting

        let screen = NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame
        let w: CGFloat = 580
        let h: CGFloat = 340
        let x = vis.midX - w / 2
        let y = vis.midY + 60
        panel?.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)

        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

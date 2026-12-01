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
    private var globalClickMonitor: Any?
    private var visibilityToken: Int = 0
    private weak var coordinator: AppCoordinator?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    deinit {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func applyAppearance(_ mode: ThemeMode) {
        panel?.appearance = ThemePalette.nsAppearance(for: mode)
    }

    func show() {
        guard let coordinator else { return }
        visibilityToken += 1

        if panel == nil {
            let p = SpotlightPanel(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 220),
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

        panel?.appearance = ThemePalette.nsAppearance(for: coordinator.settings.themeMode)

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
        let h: CGFloat = 220
        let x = vis.midX - w / 2
        let y = min(vis.maxY - h - 70, vis.midY + 90)
        panel?.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)

        panel?.alphaValue = 0.0
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel?.animator().alphaValue = 1.0
        }
        installClickMonitor()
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
        removeClickMonitor()
        guard let panel, panel.isVisible else {
            coordinator?.restoreFocusAfterQuickCapture()
            return
        }
        visibilityToken += 1
        let token = visibilityToken
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.visibilityToken == token else { return }
                self.panel?.orderOut(nil)
                self.panel?.alphaValue = 1.0
                self.coordinator?.restoreFocusAfterQuickCapture()
            }
        }
    }

    private func installClickMonitor() {
        removeClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            let mouseLoc = NSEvent.mouseLocation
            if !panel.frame.contains(mouseLoc) {
                self.hide()
            }
        }
    }

    private func removeClickMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }
}

import AppKit
import DeskPalsCore
import SwiftUI

/// Non-activating today card — mouse interactive without stealing keyboard focus
/// from the user's frontmost app (unless a text field later needs input).
final class PopoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Manages the L2 Today Task Card attached to the pet with smooth appear/disappear animations.
@MainActor
final class TodayPopoverController {
    private var panel: PopoverPanel?
    private var globalClickMonitor: Any?
    private var visibilityToken: Int = 0
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    deinit {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func toggle(nearPetFrame petFrame: CGRect) {
        if let panel, panel.isVisible {
            hide()
        } else {
            show(nearPetFrame: petFrame)
        }
    }

    func applyAppearance(_ mode: ThemeMode) {
        panel?.appearance = ThemePalette.nsAppearance(for: mode)
    }

    func show(nearPetFrame petFrame: CGRect) {
        guard let coordinator else { return }
        visibilityToken += 1

        if panel == nil {
            let p = PopoverPanel(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 460),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .popUpMenu
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.panel = p
        }

        panel?.appearance = ThemePalette.nsAppearance(for: coordinator.settings.themeMode)

        let rootView = TodayPopoverView(
            coordinator: coordinator,
            onOpenMainWindow: { [weak self] tab in
                self?.hide()
                Task { @MainActor in
                    coordinator.openMainWindow(tab: tab)
                }
            },
            onOpenQuickCapture: { [weak self] in
                self?.hide()
                Task { @MainActor in
                    coordinator.openQuickCapture()
                }
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        panel?.contentView = hosting

        let w: CGFloat = 360
        let h: CGFloat = 460
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame

        var x = petFrame.midX - w / 2
        x = min(max(x, vis.minX + 10), vis.maxX - w - 10)
        var y = petFrame.maxY + 10
        if y + h > vis.maxY {
            y = max(vis.minY + 10, petFrame.minY - h - 10)
        }

        panel?.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        panel?.alphaValue = 0.0
        // orderFront only — do not makeKey / activate, so typing stays in the user's app.
        panel?.orderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel?.animator().alphaValue = 1.0
        }
        installClickMonitor()
    }

    func hide() {
        removeClickMonitor()
        guard let panel, panel.isVisible else { return }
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

import AppKit
import DeskPalsCore
import SwiftUI

final class PopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Manages the L2 Today Task Card attached to the pet. Auto-closes when clicking outside.
final class TodayPopoverController {
    private var panel: PopoverPanel?
    private var globalClickMonitor: Any?
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    deinit {
        removeClickMonitor()
    }

    func toggle(nearPetFrame petFrame: CGRect) {
        if let panel, panel.isVisible {
            hide()
        } else {
            show(nearPetFrame: petFrame)
        }
    }

    func show(nearPetFrame petFrame: CGRect) {
        guard let coordinator else { return }
        if panel == nil {
            let p = PopoverPanel(
                contentRect: NSRect(x: 0, y: 0, width: 340, height: 430),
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
                    coordinator.toggleQuickCapture()
                }
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        panel?.contentView = hosting

        let w: CGFloat = 340
        let h: CGFloat = 430
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame

        var x = petFrame.midX - w / 2
        x = min(max(x, vis.minX + 10), vis.maxX - w - 10)
        var y = petFrame.maxY + 10
        if y + h > vis.maxY {
            y = max(vis.minY + 10, petFrame.minY - h - 10)
        }

        panel?.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        panel?.makeKeyAndOrderFront(nil)
        installClickMonitor()
    }

    func hide() {
        removeClickMonitor()
        panel?.orderOut(nil)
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

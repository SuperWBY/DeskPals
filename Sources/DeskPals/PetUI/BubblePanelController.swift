import AppKit
import DeskPalsCore
import SwiftUI

private struct BubbleContentView: View {
    let message: String
    let showTaskButtons: Bool
    let palette: ThemePalette
    let onStartNow: () -> Void
    let onSnooze15: () -> Void
    let onComplete: () -> Void
    let onDismiss: () -> Void
    let onHoverChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                }
                .buttonStyle(.plain)
            }

            if showTaskButtons {
                HStack(spacing: 6) {
                    bubbleActionButton("这就做", tint: palette.accent, action: onStartNow)
                    bubbleActionButton("再给15m", tint: palette.secondaryText, action: onSnooze15)
                    bubbleActionButton("搞定了", tint: palette.success, action: onComplete)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 268, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(palette.cardBackground)
                .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(palette.border, lineWidth: 1)
        )
        .onHover(perform: onHoverChanged)
    }

    private func bubbleActionButton(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(tint.opacity(0.12))
                )
        }
        .buttonStyle(.plain)
    }
}

/// Non-activating L1 comic bubble positioned next to the pet. Never steals keyboard focus.
final class BubblePanelController {
    private let panel: NonActivatingFloatingPanel
    private var dismissTimer: Timer?
    private var isHovered = false
    private var currentTask: TaskItem?

    var onStartNow: ((TaskItem) -> Void)?
    var onSnooze15: ((TaskItem) -> Void)?
    var onComplete: ((TaskItem) -> Void)?

    init() {
        panel = NonActivatingFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 110),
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
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func showBubble(
        message: String,
        task: TaskItem? = nil,
        nearPetFrame petFrame: CGRect,
        theme: ThemeMode,
        autoDismissSeconds: TimeInterval = 8.0
    ) {
        currentTask = task
        let palette = ThemePalette.resolve(theme)

        let view = BubbleContentView(
            message: message,
            showTaskButtons: task != nil,
            palette: palette,
            onStartNow: { [weak self] in
                if let t = self?.currentTask { self?.onStartNow?(t) }
                self?.hide()
            },
            onSnooze15: { [weak self] in
                if let t = self?.currentTask { self?.onSnooze15?(t) }
                self?.hide()
            },
            onComplete: { [weak self] in
                if let t = self?.currentTask { self?.onComplete?(t) }
                self?.hide()
            },
            onDismiss: { [weak self] in
                self?.hide()
            },
            onHoverChanged: { [weak self] hovering in
                self?.isHovered = hovering
                if !hovering {
                    self?.scheduleDismiss(seconds: 4.0)
                } else {
                    self?.dismissTimer?.invalidate()
                }
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let size = CGSize(width: max(268, fitting.width), height: max(48, fitting.height))

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame
        var bx = petFrame.midX - size.width / 2
        bx = min(max(bx, vis.minX + 8), vis.maxX - size.width - 8)
        var by = petFrame.maxY + 8
        if by + size.height > vis.maxY {
            by = max(vis.minY + 8, petFrame.minY - size.height - 8)
        }

        panel.setFrame(NSRect(origin: CGPoint(x: bx, y: by), size: size), display: true)
        panel.contentView = hosting
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()
        scheduleDismiss(seconds: autoDismissSeconds)
    }

    func hide() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        panel.orderOut(nil)
    }

    private func scheduleDismiss(seconds: TimeInterval) {
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, !self.isHovered else { return }
            self.hide()
        }
    }
}

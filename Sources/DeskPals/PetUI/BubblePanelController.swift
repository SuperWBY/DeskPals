import AppKit
import DeskPalsCore
import SwiftUI

enum BubbleMode {
    case casual
    case taskReminder
    case unfinishedDraft
    case undoComplete
    case undoEnrichment
}

private final class BubbleAnimationState: ObservableObject {
    @Published var isPresented: Bool = false
    @Published var isBelowPet: Bool = false
}

private struct BubbleContentView: View {
    let message: String
    let mode: BubbleMode
    let palette: ThemePalette
    let colorScheme: ColorScheme?
    @ObservedObject var animState: BubbleAnimationState
    let onStartNow: () -> Void
    let onSnooze15: () -> Void
    let onComplete: () -> Void
    let onResumeDraft: () -> Void
    let onUndo: () -> Void
    let onDismiss: () -> Void
    let onHoverChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                AppleIconButton(
                    systemName: "xmark",
                    tint: palette.secondaryText,
                    hoverFill: palette.selectedFill,
                    iconSize: 10,
                    buttonSize: 28,
                    helpText: "收起",
                    action: onDismiss
                )
            }

            if mode == .taskReminder {
                HStack(spacing: 6) {
                    ApplePillButton(
                        title: "我这就去",
                        textColor: .white,
                        fill: palette.accent,
                        hoverFill: palette.accent.opacity(0.86),
                        minHeight: 28,
                        action: onStartNow
                    )
                    ApplePillButton(
                        title: "搞定啦",
                        textColor: palette.success,
                        fill: palette.success.opacity(0.14),
                        hoverFill: palette.success.opacity(0.24),
                        minHeight: 28,
                        action: onComplete
                    )
                    ApplePillButton(
                        title: "晚点再说",
                        textColor: palette.secondaryText,
                        fill: palette.selectedFill,
                        hoverFill: palette.hoverFill,
                        minHeight: 28,
                        action: onSnooze15
                    )
                }
            } else if mode == .unfinishedDraft {
                HStack(spacing: 6) {
                    ApplePillButton(
                        title: "接着写完",
                        textColor: .white,
                        fill: palette.accent,
                        hoverFill: palette.accent.opacity(0.86),
                        minHeight: 28,
                        action: onResumeDraft
                    )
                    ApplePillButton(
                        title: "先不用",
                        textColor: palette.secondaryText,
                        fill: palette.selectedFill,
                        hoverFill: palette.hoverFill,
                        minHeight: 28,
                        action: onDismiss
                    )
                }
            } else if mode == .undoComplete || mode == .undoEnrichment {
                HStack(spacing: 6) {
                    ApplePillButton(
                        title: mode == .undoComplete ? "我点错了" : "撤销整理",
                        textColor: palette.accent,
                        fill: palette.accent.opacity(0.14),
                        hoverFill: palette.accent.opacity(0.24),
                        minHeight: 28,
                        action: onUndo
                    )
                    ApplePillButton(
                        title: "就这样",
                        textColor: palette.secondaryText,
                        fill: palette.selectedFill,
                        hoverFill: palette.hoverFill,
                        minHeight: 28,
                        action: onDismiss
                    )
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 280, alignment: .leading)
        .background(
            ZStack {
                VisualEffectBackground(material: .popover, blendingMode: .withinWindow, state: .active)
                palette.cardBackground.opacity(0.55)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.border, lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 10, x: 0, y: 4)
        .padding(12)
        .opacity(animState.isPresented ? 1.0 : 0.0)
        .scaleEffect(animState.isPresented ? 1.0 : 0.90, anchor: animState.isBelowPet ? .top : .bottom)
        .offset(y: animState.isPresented ? 0 : (animState.isBelowPet ? -8 : 8))
        .preferredColorScheme(colorScheme)
        .onHover(perform: onHoverChanged)
    }
}

/// Non-activating L1 comic bubble positioned next to the pet with smooth spring appear & fade-out animations.
final class BubblePanelController {
    private let panel: NonActivatingFloatingPanel
    private let animState = BubbleAnimationState()
    private var dismissTimer: Timer?
    private var isHovered = false
    private var currentTask: TaskItem?
    private var presentationToken: Int = 0
    private var hasNotifiedDismiss: Bool = true
    private var pendingAutoDismissSeconds: TimeInterval = 7.5

    var onStartNow: ((TaskItem) -> Void)?
    var onSnooze15: ((TaskItem) -> Void)?
    var onComplete: ((TaskItem) -> Void)?
    var onResumeDraft: (() -> Void)?
    var onUndo: (() -> Void)?
    var onDismiss: (() -> Void)?

    init() {
        panel = NonActivatingFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 304, height: 130),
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
        mode: BubbleMode? = nil,
        nearPetFrame petFrame: CGRect,
        theme: ThemeMode,
        autoDismissSeconds: TimeInterval? = nil
    ) {
        currentTask = task
        presentationToken += 1
        let resolvedMode = mode ?? (task != nil ? .taskReminder : .casual)
        let defaultDuration: TimeInterval = (resolvedMode == .casual) ? 7.5 : 11.0
        pendingAutoDismissSeconds = autoDismissSeconds ?? defaultDuration
        hasNotifiedDismiss = false
        isHovered = false
        dismissTimer?.invalidate()

        let palette = ThemePalette.resolve(theme)
        let colorScheme = ThemePalette.preferredColorScheme(for: theme)
        panel.appearance = ThemePalette.nsAppearance(for: theme)

        animState.isPresented = false

        let view = BubbleContentView(
            message: message,
            mode: resolvedMode,
            palette: palette,
            colorScheme: colorScheme,
            animState: animState,
            onStartNow: { [weak self] in
                if let t = self?.currentTask { self?.onStartNow?(t) }
                self?.hide(animated: true)
            },
            onSnooze15: { [weak self] in
                if let t = self?.currentTask { self?.onSnooze15?(t) }
                self?.hide(animated: true)
            },
            onComplete: { [weak self] in
                if let t = self?.currentTask { self?.onComplete?(t) }
                self?.hide(animated: true)
            },
            onResumeDraft: { [weak self] in
                self?.onResumeDraft?()
                self?.hide(animated: true)
            },
            onUndo: { [weak self] in
                self?.onUndo?()
                self?.hide(animated: true)
            },
            onDismiss: { [weak self] in
                self?.hide(animated: true)
            },
            onHoverChanged: { [weak self] hovering in
                guard let self else { return }
                self.isHovered = hovering
                if hovering {
                    self.dismissTimer?.invalidate()
                } else if !self.hasNotifiedDismiss {
                    self.scheduleDismiss(seconds: 4.0)
                }
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let size = CGSize(width: max(304, fitting.width), height: max(68, fitting.height))

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame
        var bx = petFrame.midX - size.width / 2
        bx = min(max(bx, vis.minX + 4), vis.maxX - size.width - 4)
        var by = petFrame.maxY - 4
        var below = false
        if by + size.height > vis.maxY {
            by = max(vis.minY + 4, petFrame.minY - size.height + 4)
            below = true
        }
        animState.isBelowPet = below

        panel.setFrame(NSRect(origin: CGPoint(x: bx, y: by), size: size), display: true)
        panel.contentView = hosting
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                self.animState.isPresented = true
            }
        }
        scheduleDismiss(seconds: pendingAutoDismissSeconds)
    }

    func hide(animated: Bool = true) {
        dismissTimer?.invalidate()
        dismissTimer = nil
        if !hasNotifiedDismiss {
            hasNotifiedDismiss = true
            onDismiss?()
        }

        let token = presentationToken
        if animated && panel.isVisible {
            withAnimation(.easeIn(duration: 0.22)) {
                animState.isPresented = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
                guard let self, self.presentationToken == token else { return }
                self.panel.orderOut(nil)
            }
        } else {
            animState.isPresented = false
            panel.orderOut(nil)
        }
    }

    private func scheduleDismiss(seconds: TimeInterval) {
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, !self.isHovered else { return }
            self.hide(animated: true)
        }
    }
}

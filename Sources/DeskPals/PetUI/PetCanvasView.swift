import AppKit
import DeskPalsCore
import Foundation

/// Renders the animated pet sprite sheet with crisp nearest-neighbor OR smooth Lanczos interpolation,
/// real-time Alpha hit-testing, gaze lean toward pointer, spring bounce, and head emotion badge.
final class PetCanvasView: NSView {
    var onSingleClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onHoverStart: (() -> Void)?
    var onHoverSummaryRequested: (() -> Void)?
    var onHoverEnd: (() -> Void)?
    var onRubStarted: (() -> Void)?
    var onRubEnded: (() -> Void)?
    var onRapidPoke: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: (() -> Void)?
    var onScaleDelta: ((Double) -> Void)?
    var contextMenuProvider: (() -> NSMenu)?

    private var sheetCache: [URL: NSImage] = [:]
    private var currentFrameBitmap: NSBitmapImageRep?
    private var currentSheet: NSImage?
    private var resolvedState: ResolvedSpriteState?
    private var prefersSmooth: Bool = true
    private var badgeText: String?

    private var frameIndex: Int = 0
    private var animationTimer: Timer?
    private var hoverTimer: Timer?
    private var rubTimeoutTimer: Timer?

    // Micro-physics
    private var gazeOffset: CGPoint = .zero
    private var springScaleY: CGFloat = 1.0
    private var dragTiltAngle: CGFloat = 0.0
    private var isPointerInsideOpaqueArea = false

    // Mouse gesture state
    private var dragStartScreenPoint: CGPoint = .zero
    private var windowStartOrigin: CGPoint = .zero
    private var isDraggingNow = false
    private var recentClickTimestamps: [Date] = []
    private var rubAccumulatedDistance: CGFloat = 0
    private var lastRubPoint: CGPoint?
    private var isRubbingActive = false

    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        animationTimer?.invalidate()
        hoverTimer?.invalidate()
        rubTimeoutTimer?.invalidate()
    }

    func update(resolved: ResolvedSpriteState, prefersSmooth: Bool, badge: String?) {
        let stateChanged = resolved.sheetURL != resolvedState?.sheetURL || resolved.resolvedState != resolvedState?.resolvedState
        self.resolvedState = resolved
        self.prefersSmooth = prefersSmooth
        self.badgeText = badge

        if stateChanged {
            frameIndex = 0
            if let cached = sheetCache[resolved.sheetURL] {
                currentSheet = cached
            } else if let img = NSImage(contentsOf: resolved.sheetURL) {
                sheetCache[resolved.sheetURL] = img
                currentSheet = img
            }
            restartAnimationTimer()
            refreshCurrentFrameBitmap()
        }
        needsDisplay = true
    }

    func triggerSpringBounce(intensity: CGFloat = 0.14) {
        springScaleY = 1.0 - intensity
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
            self?.springScaleY = 1.0 + intensity * 0.65
            self?.needsDisplay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
                self?.springScaleY = 1.0
                self?.needsDisplay = true
            }
        }
    }

    func updatePointerGlobalLocation(_ globalPt: CGPoint) {
        guard let win = window else { return }
        let frame = win.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let dx = max(-1.0, min(1.0, (globalPt.x - center.x) / 360.0))
        let dy = max(-1.0, min(1.0, (globalPt.y - center.y) / 360.0))
        let newGaze = CGPoint(x: dx * 3.5, y: dy * 2.0)
        if abs(newGaze.x - gazeOffset.x) > 0.25 || abs(newGaze.y - gazeOffset.y) > 0.25 {
            gazeOffset = newGaze
            needsDisplay = true
        }

        // Alpha pixel hit-test for transparent click-through
        let localInWin = CGPoint(x: globalPt.x - frame.minX, y: globalPt.y - frame.minY)
        let insideRect = bounds.contains(localInWin)
        let opaqueHit = insideRect ? isOpaqueAt(localPoint: localInWin) : false

        if !isDraggingNow {
            win.ignoresMouseEvents = !opaqueHit
        }

        if opaqueHit && !isPointerInsideOpaqueArea {
            isPointerInsideOpaqueArea = true
            onHoverStart?()
            hoverTimer?.invalidate()
            hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
                self?.onHoverSummaryRequested?()
            }
        } else if !opaqueHit && isPointerInsideOpaqueArea {
            isPointerInsideOpaqueArea = false
            hoverTimer?.invalidate()
            hoverTimer = nil
            endRubbingIfNeeded()
            onHoverEnd?()
        }
    }

    private func isOpaqueAt(localPoint: CGPoint) -> Bool {
        guard let rep = currentFrameBitmap else { return true }
        let pw = rep.pixelsWide
        let ph = rep.pixelsHigh
        guard pw > 0, ph > 0, bounds.width > 0, bounds.height > 0 else { return true }

        let ix = Int((localPoint.x / bounds.width) * CGFloat(pw))
        // Bitmap row 0 is top-left, Cocoa view Y=0 is bottom-left
        let iy = ph - 1 - Int((localPoint.y / bounds.height) * CGFloat(ph))
        guard ix >= 0, ix < pw, iy >= 0, iy < ph else { return false }

        // Check a tiny 5px radius so thin outlines & whiskers remain easy to grab
        for dy in -2...2 {
            for dx in -2...2 {
                let sx = min(max(0, ix + dx), pw - 1)
                let sy = min(max(0, iy + dy), ph - 1)
                if let col = rep.colorAt(x: sx, y: sy), col.alphaComponent > 0.08 {
                    return true
                }
            }
        }
        return false
    }

    private func restartAnimationTimer() {
        animationTimer?.invalidate()
        guard let spec = resolvedState?.spec else { return }
        let interval = max(0.06, 1.0 / max(1.0, spec.fps))
        animationTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self, let spec = self.resolvedState?.spec else { return }
            if spec.loop {
                self.frameIndex = (self.frameIndex + 1) % max(1, spec.frames)
            } else if self.frameIndex < max(0, spec.frames - 1) {
                self.frameIndex += 1
            }
            self.refreshCurrentFrameBitmap()
            self.needsDisplay = true
        }
    }

    private func refreshCurrentFrameBitmap() {
        guard let sheet = currentSheet, let spec = resolvedState?.spec else {
            currentFrameBitmap = nil
            return
        }
        let frames = max(1, spec.frames)
        let fw = sheet.size.width / CGFloat(frames)
        let fh = sheet.size.height
        let srcRect = NSRect(x: CGFloat(frameIndex % frames) * fw, y: 0, width: fw, height: fh)

        let cropped = NSImage(size: NSSize(width: fw, height: fh))
        cropped.lockFocus()
        sheet.draw(in: NSRect(origin: .zero, size: NSSize(width: fw, height: fh)), from: srcRect, operation: .copy, fraction: 1.0)
        cropped.unlockFocus()

        if let tiff = cropped.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            currentFrameBitmap = rep
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let sheet = currentSheet, let spec = resolvedState?.spec else { return }
        guard let ctx = NSGraphicsContext.current else { return }

        ctx.saveGraphicsState()
        ctx.imageInterpolation = prefersSmooth ? .high : .none

        let frames = max(1, spec.frames)
        let fw = sheet.size.width / CGFloat(frames)
        let fh = sheet.size.height
        let srcRect = NSRect(x: CGFloat(frameIndex % frames) * fw, y: 0, width: fw, height: fh)

        let drawW = bounds.width * (2.0 - springScaleY) * 0.92 + bounds.width * 0.08
        let drawH = bounds.height * springScaleY
        let originX = (bounds.width - drawW) / 2.0 + gazeOffset.x
        let originY = gazeOffset.y * 0.5
        var destRect = NSRect(x: originX, y: originY, width: drawW, height: drawH)
        destRect = destRect.insetBy(dx: 4, dy: 4)

        if abs(dragTiltAngle) > 0.2 {
            let transform = NSAffineTransform()
            transform.translateX(by: bounds.midX, yBy: bounds.midY)
            transform.rotate(byDegrees: dragTiltAngle)
            transform.translateX(by: -bounds.midX, yBy: -bounds.midY)
            transform.concat()
        }

        sheet.draw(in: destRect, from: srcRect, operation: .sourceOver, fraction: 1.0)
        ctx.restoreGraphicsState()

        // Emotion head badge
        if let badge = badgeText, !badge.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: max(14, bounds.height * 0.16))
            ]
            let attrStr = NSAttributedString(string: badge, attributes: attrs)
            let bSize = attrStr.size()
            let bx = bounds.midX - bSize.width / 2 + 18
            let by = bounds.height - bSize.height - 2
            attrStr.draw(at: NSPoint(x: bx, y: by))
        }
    }

    // MARK: - Mouse & Scroll Events

    override func mouseDown(with event: NSEvent) {
        dragStartScreenPoint = NSEvent.mouseLocation
        windowStartOrigin = window?.frame.origin ?? .zero
        isDraggingNow = false
    }

    override func mouseDragged(with event: NSEvent) {
        let nowPt = NSEvent.mouseLocation
        let dx = nowPt.x - dragStartScreenPoint.x
        let dy = nowPt.y - dragStartScreenPoint.y
        if !isDraggingNow && hypot(dx, dy) >= 4.0 {
            isDraggingNow = true
            hoverTimer?.invalidate()
            onDragBegan?()
        }
        if isDraggingNow {
            let newOrigin = CGPoint(x: windowStartOrigin.x + dx, y: windowStartOrigin.y + dy)
            dragTiltAngle = max(-10, min(10, -dx * 0.08))
            onDragMoved?(newOrigin)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingNow {
            isDraggingNow = false
            dragTiltAngle = 0
            triggerSpringBounce(intensity: 0.15)
            onDragEnded?()
            return
        }

        // Track rapid clicks for poke easter egg (>=4 clicks within 2s)
        let now = Date()
        recentClickTimestamps.append(now)
        recentClickTimestamps = recentClickTimestamps.filter { now.timeIntervalSince($0) <= 2.0 }
        if recentClickTimestamps.count >= 4 {
            recentClickTimestamps.removeAll()
            triggerSpringBounce(intensity: 0.22)
            onRapidPoke?()
            return
        }

        if event.clickCount == 2 {
            triggerSpringBounce(intensity: 0.18)
            onDoubleClick?()
        } else if event.clickCount == 1 {
            triggerSpringBounce(intensity: 0.10)
            onSingleClick?()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard isPointerInsideOpaqueArea else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let last = lastRubPoint {
            rubAccumulatedDistance += hypot(pt.x - last.x, pt.y - last.y)
            if rubAccumulatedDistance > 160 && !isRubbingActive {
                isRubbingActive = true
                onRubStarted?()
            }
        }
        lastRubPoint = pt
        rubTimeoutTimer?.invalidate()
        rubTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
            self?.endRubbingIfNeeded()
        }
    }

    private func endRubbingIfNeeded() {
        rubAccumulatedDistance = 0
        lastRubPoint = nil
        rubTimeoutTimer?.invalidate()
        rubTimeoutTimer = nil
        if isRubbingActive {
            isRubbingActive = false
            onRubEnded?()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let delta = event.scrollingDeltaY > 0 ? 0.08 : -0.08
            onScaleDelta?(delta)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }
}

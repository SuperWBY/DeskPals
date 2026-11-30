import AppKit
import DeskPalsCore
import Foundation
import ImageIO

private struct CachedAtlasData {
    let image: NSImage
    let cgImage: CGImage
    let columns: Int
    let rows: Int
    let cellWidth: Int
    let cellHeight: Int
    let validFramesPerRow: [Int]
}

/// Renders both Petdex V1/V2 full-frame sprite atlases (with 16-direction mouse gaze on Rows 9 & 10)
/// and legacy `.petpack` multi-sheet animations, with real-time Alpha hit-testing and spring physics.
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
    private var atlasCache: [URL: CachedAtlasData] = [:]

    private var currentFrameBitmap: NSBitmapImageRep?
    private var currentSheet: NSImage?
    private var currentAtlas: CachedAtlasData?
    private var packageFormat: PetPackageFormat = .deskPalsMultiSheet
    private var resolvedState: ResolvedSpriteState?
    private var prefersSmooth: Bool = true
    private var badgeText: String?
    private var gaze16Enabled: Bool = true

    private var frameIndex: Int = 0
    private var animationTimer: Timer?
    private var hoverTimer: Timer?
    private var rubTimeoutTimer: Timer?

    // 16-direction gaze & micro-physics
    private var lastPointerGlobalPoint: CGPoint = .zero
    private var lastPointerMoveAt: Date = .distantPast
    private var activeLookCell: (row: Int, col: Int)?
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

    func update(
        resolved: ResolvedSpriteState,
        format: PetPackageFormat,
        prefersSmooth: Bool,
        badge: String?,
        gaze16Enabled: Bool
    ) {
        let stateChanged = resolved.sheetURL != resolvedState?.sheetURL
            || resolved.resolvedState != resolvedState?.resolvedState
            || resolved.atlasRow != resolvedState?.atlasRow
            || format != packageFormat

        self.resolvedState = resolved
        self.packageFormat = format
        self.prefersSmooth = prefersSmooth
        self.badgeText = badge
        self.gaze16Enabled = gaze16Enabled

        if stateChanged {
            frameIndex = 0
            switch format {
            case .petdexAtlas(let cols, let rows, _, _, _):
                currentSheet = nil
                if let cached = atlasCache[resolved.sheetURL] {
                    currentAtlas = cached
                } else if let loaded = Self.loadAtlas(url: resolved.sheetURL, columns: cols, rows: rows) {
                    atlasCache[resolved.sheetURL] = loaded
                    currentAtlas = loaded
                } else {
                    currentAtlas = nil
                }
            case .deskPalsMultiSheet:
                currentAtlas = nil
                if let cached = sheetCache[resolved.sheetURL] {
                    currentSheet = cached
                } else if let img = NSImage(contentsOf: resolved.sheetURL) {
                    sheetCache[resolved.sheetURL] = img
                    currentSheet = img
                }
            }
            refreshLookOverride()
            restartAnimationTimer()
            refreshCurrentFrameBitmap()
        } else {
            refreshLookOverride()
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
        lastPointerGlobalPoint = globalPt
        lastPointerMoveAt = Date()

        let frame = win.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let dx = max(-1.0, min(1.0, (globalPt.x - center.x) / 360.0))
        let dy = max(-1.0, min(1.0, (globalPt.y - center.y) / 360.0))
        let newGaze = CGPoint(x: dx * 3.5, y: dy * 2.0)

        let prevLook = activeLookCell
        refreshLookOverride()
        let lookChanged = (prevLook?.row != activeLookCell?.row) || (prevLook?.col != activeLookCell?.col)

        if lookChanged || (!packageFormat.supports16DirLook && (abs(newGaze.x - gazeOffset.x) > 0.25 || abs(newGaze.y - gazeOffset.y) > 0.25)) {
            gazeOffset = packageFormat.supports16DirLook ? .zero : newGaze
            if lookChanged { refreshCurrentFrameBitmap() }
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

    private func refreshLookOverride() {
        guard gaze16Enabled,
              packageFormat.supports16DirLook,
              let resolvedState,
              let win = window,
              !isDraggingNow,
              Date().timeIntervalSince(lastPointerMoveAt) < 2.5 else {
            activeLookCell = nil
            return
        }

        let eligibleStates: Set<PetAnimationState> = [.idle, .sitEdge, .peekSide, .browser, .writing]
        guard eligibleStates.contains(resolvedState.resolvedState) else {
            activeLookCell = nil
            return
        }

        let dx = Double(lastPointerGlobalPoint.x - win.frame.midX)
        let dy = Double(lastPointerGlobalPoint.y - win.frame.midY)
        guard hypot(dx, dy) > 22.0 else {
            activeLookCell = nil
            return
        }
        let sector = PetdexAtlasLayout.lookSector(dx: dx, dy: dy)
        activeLookCell = (sector.row, sector.col)
    }

    private func activeAtlasCell() -> (row: Int, col: Int, atlas: CachedAtlasData)? {
        guard let atlas = currentAtlas, let resolved = resolvedState else { return nil }
        if let look = activeLookCell, look.row < atlas.rows {
            return (look.row, look.col, atlas)
        }
        let row = min(max(0, resolved.atlasRow ?? 0), atlas.rows - 1)
        let validCount = max(1, atlas.validFramesPerRow[row])
        let col = frameIndex % validCount
        return (row, col, atlas)
    }

    private func isOpaqueAt(localPoint: CGPoint) -> Bool {
        guard let rep = currentFrameBitmap else { return true }
        let pw = rep.pixelsWide
        let ph = rep.pixelsHigh
        guard pw > 0, ph > 0, bounds.width > 0, bounds.height > 0 else { return true }

        let ix = Int((localPoint.x / bounds.width) * CGFloat(pw))
        let iy = ph - 1 - Int((localPoint.y / bounds.height) * CGFloat(ph))
        guard ix >= 0, ix < pw, iy >= 0, iy < ph else { return false }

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
        let interval = max(0.05, 1.0 / max(1.0, spec.fps))
        animationTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self, let spec = self.resolvedState?.spec else { return }

            // Expire 16-dir mouse look after 2.5s of pointer stillness to resume natural idle blinking
            if self.activeLookCell != nil && Date().timeIntervalSince(self.lastPointerMoveAt) >= 2.5 {
                self.activeLookCell = nil
                self.refreshCurrentFrameBitmap()
                self.needsDisplay = true
            }

            let maxFrames: Int
            if let atlas = self.currentAtlas, let row = self.resolvedState?.atlasRow, row < atlas.validFramesPerRow.count {
                maxFrames = max(1, atlas.validFramesPerRow[row])
            } else {
                maxFrames = max(1, spec.frames)
            }

            if spec.loop {
                self.frameIndex = (self.frameIndex + 1) % maxFrames
            } else if self.frameIndex < maxFrames - 1 {
                self.frameIndex += 1
            }

            self.refreshCurrentFrameBitmap()
            self.needsDisplay = true
        }
    }

    private func refreshCurrentFrameBitmap() {
        if let cell = activeAtlasCell() {
            let cropRect = CGRect(
                x: cell.col * cell.atlas.cellWidth,
                y: cell.row * cell.atlas.cellHeight,
                width: cell.atlas.cellWidth,
                height: cell.atlas.cellHeight
            )
            if let sub = cell.atlas.cgImage.cropping(to: cropRect) {
                currentFrameBitmap = NSBitmapImageRep(cgImage: sub)
                return
            }
        }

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
        guard let ctx = NSGraphicsContext.current else { return }

        ctx.saveGraphicsState()
        ctx.imageInterpolation = prefersSmooth ? .high : .none

        let drawW = bounds.width * (2.0 - springScaleY) * 0.92 + bounds.width * 0.08
        let drawH = bounds.height * springScaleY
        let originX = (bounds.width - drawW) / 2.0 + (packageFormat.isPetdexAtlas ? 0 : gazeOffset.x)
        let originY = packageFormat.isPetdexAtlas ? 0 : (gazeOffset.y * 0.5)
        let destRect = NSRect(x: originX, y: originY, width: drawW, height: drawH).insetBy(dx: 3, dy: 3)

        if abs(dragTiltAngle) > 0.2 {
            let transform = NSAffineTransform()
            transform.translateX(by: bounds.midX, yBy: bounds.midY)
            transform.rotate(byDegrees: dragTiltAngle)
            transform.translateX(by: -bounds.midX, yBy: -bounds.midY)
            transform.concat()
        }

        if let cell = activeAtlasCell() {
            // In NSImage bottom-left source coordinates, Row 0 is at the TOP:
            let totalH = cell.atlas.image.size.height
            let cw = CGFloat(cell.atlas.cellWidth)
            let ch = CGFloat(cell.atlas.cellHeight)
            let sx = CGFloat(cell.col) * cw
            let sy = totalH - CGFloat(cell.row + 1) * ch
            let srcRect = NSRect(x: sx, y: sy, width: cw, height: ch)
            cell.atlas.image.draw(in: destRect, from: srcRect, operation: .sourceOver, fraction: 1.0)
        } else if let sheet = currentSheet, let spec = resolvedState?.spec {
            let frames = max(1, spec.frames)
            let fw = sheet.size.width / CGFloat(frames)
            let fh = sheet.size.height
            let srcRect = NSRect(x: CGFloat(frameIndex % frames) * fw, y: 0, width: fw, height: fh)
            sheet.draw(in: destRect, from: srcRect, operation: .sourceOver, fraction: 1.0)
        }

        ctx.restoreGraphicsState()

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

    // MARK: - Atlas Loader & Occupancy Scanner

    private static func loadAtlas(url: URL, columns: Int, rows: Int) -> CachedAtlasData? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        let cellW = max(1, cg.width / columns)
        let cellH = max(1, cg.height / rows)
        let validPerRow = scanValidFrameCounts(cgImage: cg, columns: columns, rows: rows, cellW: cellW, cellH: cellH)
        return CachedAtlasData(
            image: img,
            cgImage: cg,
            columns: columns,
            rows: rows,
            cellWidth: cellW,
            cellHeight: cellH,
            validFramesPerRow: validPerRow
        )
    }

    /// Scans each row left-to-right and stops before any empty trailing grid cell,
    /// eliminating blank-frame flickering in Petdex sheets (where idle may have 6 or 7 frames).
    private static func scanValidFrameCounts(cgImage: CGImage, columns: Int, rows: Int, cellW: Int, cellH: Int) -> [Int] {
        guard let dataProvider = cgImage.dataProvider,
              let data = dataProvider.data,
              let ptr = CFDataGetBytePtr(data) else {
            return Array(repeating: columns, count: rows)
        }

        let bpp = max(1, cgImage.bitsPerPixel / 8)
        let bpr = cgImage.bytesPerRow
        let alphaOffset = bpp >= 4 ? (bpp - 1) : 0
        let len = CFDataGetLength(data)

        var counts: [Int] = []
        for r in 0..<rows {
            var count = 0
            for c in 0..<columns {
                var hasOpaque = false
                let startX = c * cellW
                let startY = r * cellH
                // Coarse stride sample (every 12px) for fast <5ms load scan
                var y = startY + 6
                while y < startY + cellH - 4 && !hasOpaque {
                    var x = startX + 6
                    while x < startX + cellW - 4 {
                        let offset = y * bpr + x * bpp + alphaOffset
                        if offset < len && ptr[offset] > 20 {
                            hasOpaque = true
                            break
                        }
                        x += 12
                    }
                    y += 12
                }
                if hasOpaque {
                    count += 1
                } else {
                    break
                }
            }
            counts.append(max(1, count))
        }
        return counts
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
            activeLookCell = nil
            onDragBegan?()
        }
        if isDraggingNow {
            let newOrigin = CGPoint(x: windowStartOrigin.x + dx, y: windowStartOrigin.y + dy)
            dragTiltAngle = packageFormat.isPetdexAtlas ? 0 : max(-10, min(10, -dx * 0.08))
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

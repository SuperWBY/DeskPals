import AppKit
import DeskPalsCore
import Foundation

struct AnchorPlacement {
    var origin: CGPoint
    var mode: SpatialAnchorMode
}

/// Computes smart follow placement (active window top-right safe area avoiding traffic lights,
/// screen side peek, Dock top edge) vs pinned placement, and clamps within active multi-monitor bounds.
final class AnchorCoordinator {
    func computePlacement(
        petSize: CGSize,
        settings: AppSettings,
        windowInfo: TrackedWindowInfo?
    ) -> AnchorPlacement {
        if settings.isPinned {
            let screen = targetScreen(forId: settings.pinnedScreenId) ?? NSScreen.main ?? NSScreen.screens.first!
            let vis = screen.visibleFrame
            let x = vis.minX + CGFloat(settings.pinnedNormalizedX) * max(1, vis.width - petSize.width)
            let y = vis.minY + CGFloat(settings.pinnedNormalizedY) * max(1, vis.height - petSize.height)
            let clamped = clamp(origin: CGPoint(x: x, y: y), size: petSize, to: screen)
            let mode = detectEdgeMode(origin: clamped, size: petSize, screen: screen)
            return AnchorPlacement(origin: clamped, mode: mode)
        }

        // Smart follow mode
        if let win = windowInfo {
            let screen = NSScreen.screens.first(where: { $0.frame.intersects(win.frame) }) ?? NSScreen.main ?? NSScreen.screens.first!
            let vis = screen.visibleFrame

            if win.isFullscreen {
                // Politely tuck at bottom-right safe corner during fullscreen
                let pt = CGPoint(x: vis.maxX - petSize.width - 14, y: vis.minY + 14)
                return AnchorPlacement(origin: clamp(origin: pt, size: petSize, to: screen), mode: .desktopPinned)
            }

            // Sit on active window's top-right edge (strictly avoiding top-left traffic lights 0...95px)
            let candidateX = max(win.frame.minX + 120, win.frame.maxX - petSize.width - 28)
            let candidateY = win.frame.maxY - 6
            let desired = CGPoint(x: candidateX, y: candidateY)

            if desired.y + petSize.height <= vis.maxY && win.frame.width > petSize.width + 150 {
                return AnchorPlacement(origin: clamp(origin: desired, size: petSize, to: screen), mode: .windowTopEdge)
            } else {
                // Fallback to right edge of active window or screen corner
                let sidePt = CGPoint(x: min(vis.maxX - petSize.width - 8, win.frame.maxX - 10), y: max(vis.minY + 18, win.frame.minY + 24))
                let clamped = clamp(origin: sidePt, size: petSize, to: screen)
                return AnchorPlacement(origin: clamped, mode: detectEdgeMode(origin: clamped, size: petSize, screen: screen))
            }
        }

        // Desktop idle fallback: bottom-right safe corner above Dock
        let screen = NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame
        let pt = CGPoint(x: vis.maxX - petSize.width - 28, y: vis.minY + 6)
        return AnchorPlacement(origin: clamp(origin: pt, size: petSize, to: screen), mode: .dockTopEdge)
    }

    func snapAfterDrag(origin: CGPoint, size: CGSize) -> (snappedOrigin: CGPoint, mode: SpatialAnchorMode, screenId: String, normX: Double, normY: Double) {
        let center = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first!
        let vis = screen.visibleFrame

        var snapped = clamp(origin: origin, size: size, to: screen)
        var mode: SpatialAnchorMode = .desktopPinned

        // Snap to left/right screen edge for peek pose
        if abs(snapped.x - vis.minX) <= 18 {
            snapped.x = vis.minX
            mode = .screenSideLeft
        } else if abs((vis.maxX - size.width) - snapped.x) <= 18 {
            snapped.x = vis.maxX - size.width
            mode = .screenSideRight
        } else if abs(snapped.y - vis.minY) <= 18 {
            snapped.y = vis.minY
            mode = .dockTopEdge
        }

        let normX = Double((snapped.x - vis.minX) / max(1, vis.width - size.width))
        let normY = Double((snapped.y - vis.minY) / max(1, vis.height - size.height))
        let screenId = Self.screenIdentifier(screen)
        return (snapped, mode, screenId, normX, normY)
    }

    func clamp(origin: CGPoint, size: CGSize, to screen: NSScreen) -> CGPoint {
        let vis = screen.visibleFrame
        let x = min(max(origin.x, vis.minX), max(vis.minX, vis.maxX - size.width))
        let y = min(max(origin.y, vis.minY), max(vis.minY, vis.maxY - size.height))
        return CGPoint(x: x, y: y)
    }

    private func detectEdgeMode(origin: CGPoint, size: CGSize, screen: NSScreen) -> SpatialAnchorMode {
        let vis = screen.visibleFrame
        if abs(origin.x - vis.minX) <= 6 { return .screenSideLeft }
        if abs((vis.maxX - size.width) - origin.x) <= 6 { return .screenSideRight }
        if abs(origin.y - vis.minY) <= 10 { return .dockTopEdge }
        return .desktopPinned
    }

    private func targetScreen(forId id: String?) -> NSScreen? {
        guard let id else { return nil }
        return NSScreen.screens.first { Self.screenIdentifier($0) == id }
    }

    static func screenIdentifier(_ screen: NSScreen) -> String {
        if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return num.stringValue
        }
        return screen.localizedName
    }
}

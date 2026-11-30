import AppKit
import ApplicationServices
import Foundation

struct TrackedWindowInfo: Equatable {
    /// Window frame converted to AppKit bottom-left screen coordinates.
    var frame: CGRect
    var isFullscreen: Bool
}

/// Tracks the active foreground window using Accessibility (AXUIElement) when granted,
/// gracefully degrading when Accessibility permission is not yet enabled.
final class WindowTracker {
    static func hasAccessibilityPermission(prompt: Bool = false) -> Bool {
        if prompt {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func activeWindowInfo(for pid: pid_t) -> TrackedWindowInfo? {
        guard pid > 0 else { return nil }
        if AXIsProcessTrusted() {
            if let axInfo = queryViaAX(pid: pid) {
                return axInfo
            }
        }
        return queryViaCGWindowList(pid: pid)
    }

    private func queryViaAX(pid: pid_t) -> TrackedWindowInfo? {
        let appElem = AXUIElementCreateApplication(pid)
        var focusedWindowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success,
              let windowElem = focusedWindowRef else {
            return nil
        }

        let axWin = windowElem as! AXUIElement
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWin, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(axWin, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &origin)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        guard size.width > 120 && size.height > 80 else { return nil }

        var fsRef: CFTypeRef?
        var isFS = false
        if AXUIElementCopyAttributeValue(axWin, "AXFullScreen" as CFString, &fsRef) == .success,
           let num = fsRef as? Bool {
            isFS = num
        }

        let cocoaFrame = convertTopLeftToCocoa(CGRect(origin: origin, size: size))
        if !isFS, let screen = NSScreen.screens.first(where: { $0.frame.intersects(cocoaFrame) }) {
            isFS = cocoaFrame.width >= screen.frame.width - 4 && cocoaFrame.height >= screen.frame.height - 4
        }
        return TrackedWindowInfo(frame: cocoaFrame, isFullscreen: isFS)
    }

    private func queryViaCGWindowList(pid: pid_t) -> TrackedWindowInfo? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for entry in list {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 120 && bounds.height > 80 else {
                continue
            }
            let cocoaFrame = convertTopLeftToCocoa(bounds)
            var isFS = false
            if let screen = NSScreen.screens.first(where: { $0.frame.intersects(cocoaFrame) }) {
                isFS = cocoaFrame.width >= screen.frame.width - 4 && cocoaFrame.height >= screen.frame.height - 4
            }
            return TrackedWindowInfo(frame: cocoaFrame, isFullscreen: isFS)
        }
        return nil
    }

    /// Converts Quartz top-left global display coordinates into AppKit bottom-left coordinates.
    private func convertTopLeftToCocoa(_ cgRect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let cocoaY = primaryHeight - cgRect.origin.y - cgRect.height
        return CGRect(x: cgRect.origin.x, y: cocoaY, width: cgRect.width, height: cgRect.height)
    }
}

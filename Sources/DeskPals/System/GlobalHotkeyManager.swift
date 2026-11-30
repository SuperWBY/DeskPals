import Carbon
import Foundation

struct HotkeyPreset: Identifiable, Hashable {
    let id: String
    let label: String
    let keyCode: UInt32
    let modifiers: UInt32

    static let all: [HotkeyPreset] = [
        HotkeyPreset(id: "opt_k", label: "⌥ + K（默认推荐）", keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(optionKey)),
        HotkeyPreset(id: "opt_shift_space", label: "⌥ + ⇧ + Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey)),
        HotkeyPreset(id: "ctrl_opt_space", label: "⌃ + ⌥ + Space", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
        HotkeyPreset(id: "cmd_shift_k", label: "⌘ + ⇧ + K", keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey)),
        HotkeyPreset(id: "opt_j", label: "⌥ + J", keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(optionKey)),
        HotkeyPreset(id: "opt_t", label: "⌥ + T", keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(optionKey))
    ]
}

/// Registers a system-wide global hotkey via Carbon RegisterEventHotKey (defaults to Option + K).
final class GlobalHotkeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let callback: () -> Void

    init(callback: @escaping () -> Void) {
        self.callback = callback
    }

    deinit {
        unregister()
    }

    func register(keyCode: UInt32 = UInt32(kVK_ANSI_K), modifiers: UInt32 = UInt32(optionKey)) {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.callback()
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x4450414C), id: 1) // 'DPAL'
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    static func describe(keyCode: UInt32, modifiers: UInt32) -> String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }

        let keyName: String
        switch Int(keyCode) {
        case kVK_Space: keyName = "Space"
        case kVK_ANSI_K: keyName = "K"
        case kVK_ANSI_J: keyName = "J"
        case kVK_ANSI_T: keyName = "T"
        default: keyName = "Key(\(keyCode))"
        }
        parts.append(keyName)
        return parts.joined(separator: " + ")
    }
}

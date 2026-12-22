import AppKit
import Carbon.HIToolbox

/// Atajo de teclado global con Carbon RegisterEventHotKey (no pide permisos de accesibilidad).
@MainActor
final class HotKey {
    var action: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    /// Cada atajo tiene su propio id; el manejador ignora los atajos que no son suyos.
    let hotKeyID: UInt32

    init(id: UInt32 = 1) {
        hotKeyID = id
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let me = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            guard status == noErr, pressed.signature == HotKey.signature,
                  pressed.id == MainActor.assumeIsolated({ me.hotKeyID }) else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { me.action?() }
            }
            return noErr
        }, 1, &spec, selfPtr, &handlerRef)
    }

    nonisolated static let signature = OSType(0x4C50_4144) // 'LPAD'

    var isRegistered: Bool { hotKeyRef != nil }

    /// `modifiers`: NSEvent.ModifierFlags.rawValue
    func register(keyCode: Int, modifiers: Int) {
        unregister()
        let flags = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        let id = EventHotKeyID(signature: HotKey.signature, id: hotKeyID)
        let status = RegisterEventHotKey(UInt32(keyCode), carbon, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr { NSLog("FreePad: no se pudo registrar el atajo (\(status))") }
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    /// Texto legible de un atajo, p. ej. "⌥⌘L".
    static func display(keyCode: Int, modifiers: NSEvent.ModifierFlags, characters: String?) -> String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        let special: [Int: String] = [
            kVK_Space: String(localized: "Espacio"), kVK_Return: "↩", kVK_Escape: "⎋", kVK_Tab: "⇥",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
            kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
            kVK_F19: "F19", kVK_F20: "F20",
        ]
        if let name = special[keyCode] { return s + name }
        return s + (characters?.uppercased() ?? "?")
    }

    static func isFunctionKey(_ keyCode: Int) -> Bool {
        [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
         kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20].contains(keyCode)
    }
}

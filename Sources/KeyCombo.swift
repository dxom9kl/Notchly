import AppKit
import Carbon.HIToolbox

/// A global shortcut: the place of a key and what is held with it. Places are the same in every keyboard layout.
struct KeyCombo: Codable, Equatable {
    var code: UInt32, modifiers: UInt32
    static let none = Self(code: .max, modifiers: 0)
    var isSet: Bool { code != .max }

    init(code: UInt32, modifiers: UInt32) { (self.code, self.modifiers) = (code, modifiers) }
    init(_ code: Int, _ modifiers: Int) { self.init(code: UInt32(code), modifiers: UInt32(modifiers)) }

    /// What somebody has pressed. A letter needs ⌘, ⌃ or ⌥ with it, otherwise nobody could type it any more.
    init?(code: UInt16, flags: NSEvent.ModifierFlags) {
        var held = 0
        for (flag, key) in Self.held where flags.contains(flag) { held |= key }
        guard Self.names[Int(code)] != nil, held & (cmdKey | controlKey | optionKey) != 0 || Self.functionKeys.contains(Int(code)) else { return nil }
        self.init(Int(code), held)
    }

    /// "⇧⌘S", with the signs in the order that macOS uses.
    var label: String {
        guard isSet else { return "" }
        return zip(["⌃", "⌥", "⇧", "⌘"], [controlKey, optionKey, shiftKey, cmdKey]).filter { Int(modifiers) & $1 != 0 }.map(\.0).joined()
            + (Self.names[Int(code)] ?? "?")
    }

    /// For the menu, which can show only keys with a sign of one letter.
    var menuKey: (String, NSEvent.ModifierFlags)? {
        guard isSet, let letter = Self.letter(UInt16(clamping: code)) else { return nil }
        return (letter.lowercased(), NSEvent.ModifierFlags(Self.held.filter { Int(modifiers) & $0.1 != 0 }.map(\.0)))
    }

    /// The letter on a key of a Latin keyboard, also while another layout is on.
    static func letter(_ code: UInt16) -> String? { names[Int(code)].flatMap { $0.count == 1 ? $0 : nil } }

    /// European keyboards have the key above Tab under another number, and the number of the American one lies beside their left ⇧.
    static var aboveTab: Int { KBGetLayoutType(Int16(LMGetKbdType())) == OSType(kKeyboardISO) ? kVK_ISO_Section : kVK_ANSI_Grave }

    private static let held: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)]
    private static let functionKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
                                                 kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    private static let names: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I",
        kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
        kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`", kVK_ISO_Section: "§",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]

    var recordable:Bool {
        guard isSet,Self.names[Int(code)] != nil,modifiers & ~UInt32(cmdKey|optionKey|controlKey|shiftKey) == 0 else { return false }
        return modifiers & UInt32(cmdKey|controlKey|optionKey) != 0 || Self.functionKeys.contains(Int(code))
    }

    /// Whether macOS itself does something with these keys.
    var belongsToSystem: Bool {
        var list: Unmanaged<CFArray>?
        guard isSet, CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { key in
            key[kHISymbolicHotKeyEnabled as String] as? Bool == true && key[kHISymbolicHotKeyCode as String] as? Int == Int(code)
                && (key[kHISymbolicHotKeyModifiers as String] as? Int).map { $0 & (cmdKey | shiftKey | optionKey | controlKey) } == Int(modifiers)
        }
    }
}

/// Global shortcuts. macOS tells Notchly only about these keys, so no permission is needed and no other key is seen.
@MainActor
final class HotKeys {
    enum Name: UInt32, CaseIterable { case panel = 1, area, screen, words, nextWindow, backWindow, sameWindow, priorWindow, nextSpace, priorSpace, pasteBoard, terminal, photoQuick, photoRepeat, photoScroll, studioHistory, studioClipboard, studioPin, studioClear, movieArea, movieScreen, movieGIF, selectWorkspace }
    // The signature is as old as the first shortcut of the panel.
    private static let signature: OSType = 0x4F425259
    private var handler: EventHandlerRef?
    private var keys: [UInt32:EventHotKeyRef] = [:]
    private var acts: [UInt32:()->Void] = [:]
    private static let firstWorkspace:UInt32 = 10_000

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            var key = EventHotKeyID()
            guard let data, let event, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                                         MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == HotKeys.signature else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<HotKeys>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { keys.acts[key.id]?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// False if macOS doesn't give these keys away.
    @discardableResult func set(_ name: Name, _ combo: KeyCombo, act: @escaping () -> Void) -> Bool {
        register(name.rawValue,combo,act:act)
    }

    func workspaces(_ list:[(UUID,KeyCombo)],select:@escaping (UUID)->Void) -> Set<UUID> {
        for number in Array(keys.keys) where number >= Self.firstWorkspace { unregister(number) }
        var taken = Set<UUID>()
        for (index,item) in list.enumerated() {
            let (id,combo) = item
            guard combo.recordable else { continue }
            if !register(Self.firstWorkspace+UInt32(index),combo,act:{ select(id) }) { taken.insert(id) }
        }
        return taken
    }
    private func register(_ number:UInt32,_ combo:KeyCombo,act:@escaping ()->Void) -> Bool {
        unregister(number)
        guard combo.isSet else { return true }
        var key: EventHotKeyRef?
        guard handler != nil, RegisterEventHotKey(combo.code, combo.modifiers, EventHotKeyID(signature: Self.signature, id: number),
                                                  GetApplicationEventTarget(), 0, &key) == noErr, let key else { return false }
        keys[number] = key
        acts[number] = act
        return true
    }

    func remove(_ name: Name) { unregister(name.rawValue) }
    private func unregister(_ number:UInt32) {
        if let key = keys.removeValue(forKey:number) { UnregisterEventHotKey(key) }
        acts[number] = nil
    }

    func stop() {
        Array(keys.keys).forEach(unregister)
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}

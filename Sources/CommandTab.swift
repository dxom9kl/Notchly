import AppKit
import Carbon.HIToolbox

/// Only for the explicit "⌘ Tab" choice. Option-Tab and all other shortcuts
/// continue using regular system hotkeys. No characters are requested.
@MainActor
final class CommandTab {
    private var tap:CFMachPort?
    private var source:CFRunLoopSource?
    private var available:() -> Bool = { false }
    private var advance:(Int)->Void = { _ in }
    private var consumed = false

    nonisolated static func direction(tab:Bool,flags:CGEventFlags,secure:Bool,active:Bool) -> Int? {
        guard tab,active,!secure,flags.contains(.maskCommand),
              flags.intersection([.maskAlternate,.maskControl,.maskSecondaryFn]).isEmpty else { return nil }
        return flags.contains(.maskShift) ? -1:1
    }

    func start(available:@escaping ()->Bool,advance:@escaping (Int)->Void) -> Bool {
        stop()
        guard AXIsProcessTrusted() else { return false }
        let filter:CGEventTapCallBack = { _,type,event,context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let hook = Unmanaged<CommandTab>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout {
                MainActor.assumeIsolated {
                    if let tap = hook.tap,AXIsProcessTrusted() { CGEvent.tapEnable(tap:tap,enable:true) }
                }
            }
            // No text conversion, and only Tab ever reaches the switcher.
            guard type == .keyDown || type == .keyUp,
                  event.getIntegerValueField(.keyboardEventKeycode) == kVK_Tab else { return Unmanaged.passUnretained(event) }
            let used = MainActor.assumeIsolated { hook.handle(down:type == .keyDown,flags:event.flags) }
            return used ? nil:Unmanaged.passUnretained(event)
        }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
                    eventsOfInterest:mask,callback:filter,userInfo:Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil,tap,0) else { return false }
        self.tap = tap
        self.source = source
        self.available = available
        self.advance = advance
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
        return true
    }

    private func handle(down:Bool,flags:CGEventFlags) -> Bool {
        if !down { defer { consumed = false };return consumed }
        guard flags.contains(.maskCommand),
              let n = Self.direction(tab:true,flags:flags,secure:IsSecureEventInputEnabled(),
                                     active:available() && AXIsProcessTrusted()) else { return false }
        consumed = true
        // Never enumerate windows in the event callback.
        Task { @MainActor [weak self] in
            guard let self,tap != nil,available() else { return }
            advance(n)
        }
        return true
    }
    func stop() {
        consumed = false
        if let tap { CGEvent.tapEnable(tap:tap,enable:false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        available = { false }
        advance = { _ in }
    }
}

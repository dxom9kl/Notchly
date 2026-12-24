import AppKit
import Carbon.HIToolbox

/// Only for the explicit "⌘ Tab" choice. Option-Tab and all other shortcuts
/// continue using regular system hotkeys. No characters are requested.
@MainActor
final class CommandTab {
    private var port:InputPort?
    private var generation = 0
    // Only the event thread ever sees this pair of key states.
    private final class KeyState { var consumed = false }

    nonisolated static func direction(tab:Bool,flags:CGEventFlags,secure:Bool,active:Bool) -> Int? {
        guard tab,active,!secure,flags.contains(.maskCommand),
              flags.intersection([.maskAlternate,.maskControl,.maskSecondaryFn]).isEmpty else { return nil }
        return flags.contains(.maskShift) ? -1:1
    }

    func start(available:@escaping ()->Bool,disabled:@escaping @MainActor ()->Void,advance:@escaping (Int)->Void) -> Bool {
        stop()
        guard AXIsProcessTrusted() else { return false }
        let epoch = generation, state = KeyState()
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        port = InputPort(name:"obriy.window.keys",mask:mask,disabled:disabled) { [weak self] type,event in
            guard type == .keyDown || type == .keyUp,
                  event.getIntegerValueField(.keyboardEventKeycode) == kVK_Tab else { return false }
            if type == .keyUp {
                defer { state.consumed = false }
                return state.consumed
            }
            guard let n = Self.direction(tab:true,flags:event.flags,secure:IsSecureEventInputEnabled(),active:true) else { return false }
            state.consumed = true
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation == epoch,self.port?.accepting == true,available() else { return }
                guard AXIsProcessTrusted() else { disabled();return }
                advance(n)
            }
            return true
        }
        return port != nil
    }
    func stop() {
        generation &+= 1
        port?.stop()
        port = nil
    }
    deinit { port?.stop() }
}

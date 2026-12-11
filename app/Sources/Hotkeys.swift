// The ⌘ + L + digit shortcut: hold ⌘ and L, press the layer number (order from profiles.json).
// ⌘L itself still reaches the active app as usual; we intercept only the digit
// pressed while L is held. Intercepting requires the macOS Accessibility permission.

import AppKit
import ApplicationServices

// Shortcut recognition, kept separate from the system event tap.
struct LayerChord {
    static let keyL: Int64 = 37
    // Key codes of the top number row: 1…9.
    static let digits: [Int64: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    private var lHeld = false
    private var swallowed: Set<Int64> = [] // digits whose key-up must be hidden too

    // swallow: don't pass the event to the app; layer: which layer to switch to.
    mutating func handle(_ type: CGEventType, key: Int64, flags: CGEventFlags, isRepeat: Bool) -> (swallow: Bool, layer: Int?) {
        let onlyCommand = flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]) == .maskCommand
        switch type {
        case .flagsChanged:
            if !flags.contains(.maskCommand) { lHeld = false }
        case .keyDown:
            if key == LayerChord.keyL {
                lHeld = onlyCommand
            } else if lHeld, onlyCommand, let n = LayerChord.digits[key] {
                swallowed.insert(key)
                return (true, isRepeat ? nil : n)
            }
        case .keyUp:
            if key == LayerChord.keyL { lHeld = false }
            if swallowed.remove(key) != nil { return (true, nil) }
        default:
            break
        }
        return (false, nil)
    }
}

final class LayerHotkeys {
    private let onLayer: (Int) -> Void
    private var chord = LayerChord()
    private var tap: CFMachPort?
    private var retry: Timer?

    init(onLayer: @escaping (Int) -> Void) { self.onLayer = onLayer }

    func start() {
        // System permission prompt (shown only if permission isn't granted yet).
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if install() { return }
        log("layer hotkeys: waiting for Accessibility permission")
        retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] t in
            if self?.install() == true { t.invalidate() }
        }
    }

    private func install() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<LayerHotkeys>.fromOpaque(info!).takeUnretainedValue()
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        log("layer hotkeys: active")
        return true
    }

    // true: hide the event from the app.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // macOS disables the tap if the handler was too slow; re-enable it.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let r = chord.handle(type, key: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags,
                             isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        // Switch after leaving the handler, so input isn't delayed.
        if let n = r.layer { DispatchQueue.main.async { [onLayer] in onLayer(n) } }
        return r.swallow
    }
}

import ApplicationServices
import CoreGraphics
import Foundation
import os

/// Low-level global hotkey via CGEventTap.
/// Intercepts the key+modifier combination before the system handles it.
final class HotkeyManager {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let keyCode: CGKeyCode
    private let modifierFlags: CGEventFlags
    private let handler: () -> Void
    private var isValid = true
    private let lock = NSLock()

    init(keyCode: Int, modifierFlags: CGEventFlags, handler: @escaping () -> Void) {
        self.keyCode = CGKeyCode(keyCode)
        self.modifierFlags = modifierFlags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        self.handler = handler
        installTap()
    }

    deinit {
        lock.lock()
        isValid = false
        lock.unlock()
        if let tap {
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
    }

    private func installTap() {
        let eventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventMask),
            callback: { proxy, type, event, refcon in
                let myself = Unmanaged<HotkeyManager>.fromOpaque(refcon!).takeUnretainedValue()
                let valid: Bool
                myself.lock.lock()
                valid = myself.isValid
                myself.lock.unlock()
                guard valid else { return Unmanaged.passUnretained(event) }

                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let autorepeat = event.getIntegerValueField(.keyboardEventAutorepeat)

                let relevantModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
                let pressedModifiers = event.flags.intersection(relevantModifiers)

                if keyCode == Int64(myself.keyCode),
                   pressedModifiers == myself.modifierFlags {
                    if type == .keyDown, autorepeat == 0 {
                        Task { @MainActor in
                            myself.handler()
                        }
                        return nil // suppress the event so macOS doesn't handle it
                    } else if type == .keyUp {
                        return nil // suppress keyUp for the matched shortcut
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            print("Failed to create event tap. Accessibility permission may be required.")
            requestAccessibilityPermission()
            return
        }

        self.tap = tap
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.runLoopSource = runLoopSource
    }
}

private func requestAccessibilityPermission() {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
    AXIsProcessTrustedWithOptions(options as CFDictionary)
}

import ApplicationServices
import CoreGraphics
import Foundation
import os

/// Intercepts the system dictation button (F5 or the dedicated Dictation key)
/// before macOS handles it, suppresses the event, and invokes the handler.
///
/// Uses the same CGEventTap approach as HotkeyManager but matches bare key
/// presses with no modifier flags.
@MainActor
final class SystemDictationInterceptor {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let handler: () -> Void
    private var isValid = true
    private let lock = NSLock()

    init(handler: @escaping () -> Void) {
        self.handler = handler
        installTap()
    }

    deinit {
        // deinit is non-isolated; perform cleanup directly without calling the
        // MainActor-isolated invalidate() method.
        lock.lock()
        isValid = false
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
    }

    func invalidate() {
        lock.lock()
        isValid = false
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }

        self.tap = nil
        self.runLoopSource = nil
    }

    private func installTap() {
        let eventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventMask),
            callback: { proxy, type, event, refcon in
                let myself = Unmanaged<SystemDictationInterceptor>.fromOpaque(refcon!).takeUnretainedValue()
                let valid: Bool
                myself.lock.lock()
                valid = myself.isValid
                myself.lock.unlock()
                guard valid else { return Unmanaged.passUnretained(event) }

                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let autorepeat = event.getIntegerValueField(.keyboardEventAutorepeat)

                let relevantModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
                let pressedModifiers = event.flags.intersection(relevantModifiers)

                // The dedicated Dictation key on newer MacBooks (keyCode 176).
                // F5 is intentionally left to the user's custom hotkey so there
                // is no double-trigger when the custom shortcut is set to F5.
                let isDictationKey = keyCode == 176
                guard isDictationKey, pressedModifiers.isEmpty else {
                    return Unmanaged.passUnretained(event)
                }

                if type == .keyDown, autorepeat == 0 {
                    Task { @MainActor in
                        myself.handler()
                    }
                    return nil // suppress so macOS dictation never sees it
                } else if type == .keyUp {
                    return nil // suppress keyUp for the matched key too
                }

                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            print("Failed to create system dictation event tap. Accessibility and Input Monitoring permissions are required.")
            requestAccessibilityAndInputMonitoringPermission()
            return
        }

        self.tap = tap
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.runLoopSource = runLoopSource
    }
}

private func requestAccessibilityAndInputMonitoringPermission() {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
    AXIsProcessTrustedWithOptions(options as CFDictionary)
}

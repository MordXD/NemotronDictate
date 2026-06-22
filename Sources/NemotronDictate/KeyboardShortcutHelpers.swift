import AppKit
import CoreGraphics
import Carbon

extension NSEvent.ModifierFlags {
    var cgEventFlags: CGEventFlags {
        var flags = CGEventFlags()
        if contains(.command) { flags.insert(.maskCommand) }
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.option) { flags.insert(.maskAlternate) }
        if contains(.control) { flags.insert(.maskControl) }
        return flags
    }
}

extension CGEventFlags {
    var shortcutDisplayName: String {
        var mods: [String] = []
        if contains(.maskControl) { mods.append("Ctrl") }
        if contains(.maskAlternate) { mods.append("Opt") }
        if contains(.maskShift) { mods.append("Shift") }
        if contains(.maskCommand) { mods.append("Cmd") }
        return mods.joined(separator: "+")
    }
}

func shortcutName(keyCode: Int, flags: CGEventFlags) -> String {
    let key = keyCodeDisplayName(keyCode)
    let mods = flags.shortcutDisplayName
    return mods.isEmpty ? key : mods + "+" + key
}

func keyCodeDisplayName(_ keyCode: Int) -> String {
    switch keyCode {
    case 36: return "Return"
    case 48: return "Tab"
    case 49: return "Space"
    case 51: return "Backspace"
    case 53: return "Esc"
    case 96: return "F5"
    case 97: return "F6"
    case 98: return "F7"
    case 99: return "F8"
    case 100: return "F9"
    case 101: return "F10"
    case 103: return "F11"
    case 109: return "F12"
    case 111: return "F13"
    case 112: return "F14"
    case 113: return "F15"
    case 114: return "F16"
    case 115: return "Home"
    case 116: return "PgUp"
    case 117: return "Del"
    case 118: return "F4"
    case 119: return "End"
    case 120: return "F2"
    case 121: return "PgDn"
    case 122: return "F1"
    case 123: return "←"
    case 124: return "→"
    case 125: return "↓"
    case 126: return "↑"
    case 176: return "Dictation"
    case 179: return "Fn/Globe"
    default: break
    }

    if let char = keyCodeToCharacter(UInt16(keyCode)) {
        return char.uppercased()
    }

    return "Key \(keyCode)"
}

private func keyCodeToCharacter(_ keyCode: UInt16) -> String? {
    let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeUnretainedValue()
    guard let layoutData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
        return nil
    }
    let data = Unmanaged<CFData>.fromOpaque(layoutData).takeUnretainedValue() as Data

    return data.withUnsafeBytes { pointer -> String? in
        guard let layout = pointer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
            return nil
        }

        var deadKeyState: UInt32 = 0
        let maxLength = 4
        var actualLength = 0
        var chars = [UniChar](repeating: 0, count: maxLength)

        let status = UCKeyTranslate(
            layout,
            keyCode,
            UInt16(kUCKeyActionDisplay),
            0,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            maxLength,
            &actualLength,
            &chars
        )

        guard status == noErr, actualLength > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: actualLength)
    }
}

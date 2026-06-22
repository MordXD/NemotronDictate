import CoreGraphics
import Foundation

final class TextInjector {
    /// Type arbitrary text into the active application using CGEvent unicode strings.
    func type(_ text: String) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let nsString = text as NSString
        let length = nsString.length

        for i in 0..<length {
            let char = nsString.character(at: i)
            let charString = String(NSString(characters: [char], length: 1))
            let chars = Array(charString.utf16)

            let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)

            down?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)
            up?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)

            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }
}

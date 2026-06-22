import SwiftUI
import AppKit
import CoreGraphics

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var keyCode: Int
    @Binding var modifierFlags: CGEventFlags
    @Binding var name: String

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton()
        button.bezelStyle = .rounded
        button.target = context.coordinator
        button.action = #selector(Coordinator.startRecording)
        button.setAccessibilityLabel("Record shortcut")
        button.setAccessibilityHelp("Click to record a new keyboard shortcut. Press Esc to cancel.")
        context.coordinator.button = button
        context.coordinator.updateTitle()
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.updateTitle()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject {
        let parent: ShortcutRecorder
        weak var button: NSButton?

        private var isRecording = false
        private var monitor: Any?

        init(_ parent: ShortcutRecorder) {
            self.parent = parent
        }

        func updateTitle() {
            button?.title = isRecording ? "Press shortcut…" : parent.name
        }

        @objc func startRecording() {
            if isRecording {
                stopRecording()
                return
            }
            isRecording = true
            updateTitle()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self, self.isRecording else { return event }
                self.handle(event)
                return nil
            }
        }

        private func handle(_ event: NSEvent) {
            let keyCode = Int(event.keyCode)

            if event.type == .flagsChanged {
                return
            }

            if keyCode == 53 {
                stopRecording()
                return
            }

            if Self.modifierKeyCodes.contains(UInt16(keyCode)) {
                return
            }

            let flags = event.modifierFlags.cgEventFlags
            let relevantModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
            guard !flags.intersection(relevantModifiers).isEmpty else {
                // Reject bare key without modifiers
                return
            }

            let name = shortcutName(keyCode: keyCode, flags: flags)

            parent.keyCode = keyCode
            parent.modifierFlags = flags
            parent.name = name
            stopRecording()
        }

        private func stopRecording() {
            isRecording = false
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            updateTitle()
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        private static let modifierKeyCodes: Set<UInt16> = [
            54, 55,   // Cmd left/right
            56, 60,   // Shift left/right
            58, 61,   // Option left/right
            59, 62,   // Control left/right
            57,       // Caps Lock
            179,      // Fn/Globe
        ]
    }
}

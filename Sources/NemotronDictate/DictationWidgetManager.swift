import AppKit
import Combine
import SwiftUI

/// Manages the custom dictation widget overlay panel.
///
/// The panel is a non-activating, floating borderless panel positioned at the
/// bottom center of the main screen. It hosts the SwiftUI widget and handles
/// entry/exit animations, the elapsed timer, and live audio level updates.
@MainActor
final class DictationWidgetManager {
    private var window: NSWindow?
    private var timer: Timer?
    private var startDate: Date?
    private var levelCancellable: AnyCancellable?
    private var hideTask: Task<Void, Never>?

    private let model = DictationWidgetModel()

    /// Shows the widget and subscribes to the audio level publisher.
    func show(audioLevelPublisher: AnyPublisher<CGFloat, Never>?) {
        ensureWindow()
        hideTask?.cancel()

        startDate = Date()
        model.elapsed = 0
        model.audioLevel = 0

        levelCancellable?.cancel()
        levelCancellable = audioLevelPublisher?
            .receive(on: DispatchQueue.main)
            .sink { [weak self] level in
                self?.model.audioLevel = level
            }

        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: 0.1, target: self, selector: #selector(updateTimer), userInfo: nil, repeats: true)

        positionWindow()
        window?.orderFrontRegardless()
        model.isVisible = true
    }

    /// Begins the exit animation and orders the panel out when finished.
    func hide(completion: (() -> Void)? = nil) {
        model.isVisible = false

        timer?.invalidate()
        timer = nil
        levelCancellable?.cancel()
        levelCancellable = nil

        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.window?.orderOut(nil)
            completion?()
        }
    }

    @objc private func updateTimer() {
        guard let startDate else { return }
        model.elapsed = Date().timeIntervalSince(startDate)
    }

    private func ensureWindow() {
        guard window == nil else { return }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.contentView = NSHostingView(rootView: DictationWidgetView(model: self.model, onStop: { [weak self] in
            self?.stopRecording()
        }))
        window = panel
    }

    private func positionWindow() {
        guard let screen = NSScreen.main, let window else { return }
        let frame = window.frame
        let x = screen.visibleFrame.midX - frame.width / 2
        let y = screen.visibleFrame.minY + 24
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func stopRecording() {
        // Notify AppState via a global notification so the manager stays decoupled.
        NotificationCenter.default.post(name: .dictationWidgetStopRequested, object: nil)
    }
}

extension Notification.Name {
    static let dictationWidgetStopRequested = Notification.Name("dictationWidgetStopRequested")
}

import SwiftUI

/// The custom dictation overlay widget.
///
/// A pill-shaped, frosted-glass panel with a "LISTENING" label, animated red
/// waveform, elapsed timer, and a stop button. No microphone icons or red
/// recording dots.
struct DictationWidgetView: View {
    @StateObject var model: DictationWidgetModel
    var onStop: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text("LISTENING")
                .font(.system(size: 11, weight: .semibold, design: .default))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.6))

            AudioWaveformView(audioLevel: $model.audioLevel)
                .frame(height: 32)

            HStack(spacing: 12) {
                Text(formattedTime(model.elapsed))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                    .monospacedDigit()

                Button(action: onStop) {
                    ZStack {
                        Circle()
                            .fill(Color(white: 0.133)) // #222222
                            .frame(width: 28, height: 28)

                        RoundedRectangle(cornerRadius: 2)
                            .fill(.white)
                            .frame(width: 10, height: 10)
                    }
                }
                .buttonStyle(.plain)
                .contentShape(Circle())
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(height: 64)
        .background(
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                Color(hex: 0x111111).opacity(0.85)
            }
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.4), radius: 16, x: 0, y: 8)
        .scaleEffect(model.isVisible ? 1.0 : 0.9)
        .offset(y: model.isVisible ? 0 : 20)
        .opacity(model.isVisible ? 1.0 : 0.0)
        .animation(entryExitAnimation, value: model.isVisible)
    }

    private var entryExitAnimation: Animation {
        model.isVisible
            ? .timingCurve(0.16, 1, 0.3, 1, duration: 0.5)
            : .timingCurve(0.16, 1, 0.3, 1, duration: 0.25)
    }

    private func formattedTime(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

extension Color {
    init(hex: UInt) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

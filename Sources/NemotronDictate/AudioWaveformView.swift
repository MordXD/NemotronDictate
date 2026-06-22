import SwiftUI

/// Animated audio waveform built from thin vertical red bars.
///
/// The bars move with a smooth sine-wave motion. When `audioLevel` is non-zero,
/// the amplitude of the motion scales with the level. Hovering increases the
/// glow of the bars.
struct AudioWaveformView: View {
    @Binding var audioLevel: CGFloat

    private let barCount = 22
    private let barWidth: CGFloat = 3
    private let barSpacing: CGFloat = 3
    private let barColor = Color(red: 0.906, green: 0.298, blue: 0.235) // #e74c3c

    @State private var isHovered = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { timeline in
            HStack(spacing: barSpacing) {
                ForEach(0 ..< barCount, id: \.self) { index in
                    let height = barHeight(for: index, at: timeline.date)
                    RoundedRectangle(cornerRadius: barWidth / 2)
                        .fill(barColor)
                        .frame(width: barWidth, height: height)
                        .shadow(
                            color: barColor.opacity(isHovered ? 0.9 : 0.0),
                            radius: isHovered ? 4 : 0,
                            x: 0,
                            y: 0
                        )
                        .animation(.linear(duration: 0.05), value: height)
                }
            }
            .frame(height: 32)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
            }
        }
    }

    private func barHeight(for index: Int, at date: Date) -> CGFloat {
        let time = date.timeIntervalSinceReferenceDate
        let phase = Double(index) * 0.35

        // Two sine components for organic, living motion.
        let primary = sin(time * 3.5 + phase)
        let secondary = sin(time * 1.7 + phase * 1.3) * 0.5

        // Idle amplitude keeps the bars gently moving even when silent.
        let idleAmplitude: CGFloat = 6
        let activeAmplitude: CGFloat = 18 + audioLevel * 12
        let amplitude = idleAmplitude + activeAmplitude

        // Normalize the combined sine wave to 0...1 and scale.
        let combined = (primary + secondary) / 1.5
        let normalized = (combined + 1) / 2 // 0...1
        let rawHeight = 4 + normalized * amplitude

        // Ensure a minimum height so bars never fully disappear.
        return max(rawHeight, 4)
    }
}

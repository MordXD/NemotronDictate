import Combine
import SwiftUI

/// Observable state for the dictation widget.
@MainActor
final class DictationWidgetModel: ObservableObject {
    @Published var elapsed: TimeInterval = 0
    @Published var audioLevel: CGFloat = 0
    @Published var isVisible = false
}

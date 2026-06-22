import AVFoundation
import Combine
import Foundation

final class AudioRecorder: @unchecked Sendable {
    private var audioEngine: AVAudioEngine?
    private var buffer = ContiguousArray<Float>()
    private let bufferLock = NSLock()
    private let levelSubject = PassthroughSubject<CGFloat, Never>()

    var isRecording: Bool { audioEngine != nil }
    var levelPublisher: AnyPublisher<CGFloat, Never> { levelSubject.eraseToAnyPublisher() }

    func start() {
        bufferLock.lock()
        buffer.removeAll(keepingCapacity: true)
        buffer.reserveCapacity(2_400_000) // ~150 seconds at 16kHz
        bufferLock.unlock()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            print("Failed to create 16kHz target format")
            return
        }

        guard let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            print("Failed to create audio converter")
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }

            let ratio = 16000.0 / hwFormat.sampleRate
            let frameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
            guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frameCount) else { return }

            var error: NSError?
            converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
                outStatus.pointee = .haveData
                return buffer
            }
            if error != nil { return }

            guard let channelData = convertedBuffer.floatChannelData else { return }
            let count = Int(convertedBuffer.frameLength)
            let chunk = UnsafeBufferPointer(start: channelData[0], count: count)

            self.bufferLock.lock()
            self.buffer.append(contentsOf: chunk)
            self.bufferLock.unlock()

            // Publish a normalized audio level for the waveform visualization.
            let level = Self.normalizeAudioLevel(chunk: chunk)
            self.levelSubject.send(level)
        }

        do {
            try engine.start()
            self.audioEngine = engine
        } catch {
            print("Failed to start audio engine: \(error)")
        }
    }

    func stop() -> [Float] {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil

        bufferLock.lock()
        let result = Array(buffer)
        buffer.removeAll(keepingCapacity: false)
        bufferLock.unlock()

        return result
    }

    private static func normalizeAudioLevel(chunk: UnsafeBufferPointer<Float>) -> CGFloat {
        guard !chunk.isEmpty else { return 0 }

        let sum = chunk.reduce(0) { $0 + $1 * $1 }
        let rms = sqrt(sum / Float(chunk.count))
        let db = 20 * log10(max(rms, 1e-10))

        // Map -60 dB ... -10 dB to 0 ... 1.
        let normalized = (db + 60) / 50
        return CGFloat(normalized).clamped(to: 0 ... 1)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

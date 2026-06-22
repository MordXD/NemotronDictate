import AVFoundation
import Foundation

enum AudioFileLoaderError: Error, CustomStringConvertible {
    case cannotOpen(URL, Error)
    case cannotCreateTargetFormat
    case cannotCreateConverter
    case cannotCreateBuffer
    case readFailed(Error)
    case conversionFailed(Error?)

    var description: String {
        switch self {
        case .cannotOpen(let url, let error):
            return "Cannot open audio file '\(url.path)': \(error.localizedDescription)"
        case .cannotCreateTargetFormat:
            return "Cannot create 16kHz mono target audio format"
        case .cannotCreateConverter:
            return "Cannot create audio format converter"
        case .cannotCreateBuffer:
            return "Cannot create audio PCM buffer"
        case .readFailed(let error):
            return "Failed to read audio file: \(error.localizedDescription)"
        case .conversionFailed(let error):
            if let error {
                return "Audio conversion failed: \(error.localizedDescription)"
            }
            return "Audio conversion failed"
        }
    }
}

struct AudioFileLoader {
    static let targetSampleRate: Double = 16000

    /// Loads an audio file and returns 16kHz mono Float samples.
    static func loadSamples(from url: URL) throws -> [Float] {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw AudioFileLoaderError.cannotOpen(url, error)
        }

        let sourceFormat = file.processingFormat

        // Fast path: file is already 16kHz mono float.
        if sourceFormat.sampleRate == targetSampleRate,
           sourceFormat.channelCount == 1,
           sourceFormat.commonFormat == .pcmFormatFloat32 {
            return try readFloatSamples(file: file, format: sourceFormat)
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioFileLoaderError.cannotCreateTargetFormat
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw AudioFileLoaderError.cannotCreateConverter
        }

        let inputSamples = try readFloatSamples(file: file, format: sourceFormat)
        let inputFrameCount = inputSamples.count / Int(sourceFormat.channelCount)
        guard inputFrameCount > 0 else { return [] }

        guard let inputBuffer = AVAudioPCMBuffer(
            pcmFormat: sourceFormat,
            frameCapacity: AVAudioFrameCount(inputFrameCount)
        ) else {
            throw AudioFileLoaderError.cannotCreateBuffer
        }
        inputBuffer.frameLength = inputBuffer.frameCapacity

        // Copy interleaved samples into the buffer.
        inputSamples.withUnsafeBufferPointer { source in
            guard let channelData = inputBuffer.floatChannelData else { return }
            if sourceFormat.channelCount == 1 {
                memcpy(channelData[0], source.baseAddress, inputSamples.count * MemoryLayout<Float>.size)
            } else {
                // De-interleave: take only the first channel.
                let channelCount = Int(sourceFormat.channelCount)
                for i in 0..<inputFrameCount {
                    channelData[0][i] = source[i * channelCount]
                }
            }
        }

        let ratio = targetSampleRate / sourceFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(inputFrameCount) * ratio) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: outputCapacity
        ) else {
            throw AudioFileLoaderError.cannotCreateBuffer
        }

        var error: NSError?
        var inputProvided = false
        let status = converter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if inputProvided {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputProvided = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if let error {
            throw AudioFileLoaderError.conversionFailed(error)
        }

        guard status != .error else {
            throw AudioFileLoaderError.conversionFailed(nil)
        }

        guard let channelData = outputBuffer.floatChannelData else {
            throw AudioFileLoaderError.conversionFailed(nil)
        }
        let count = Int(outputBuffer.frameLength)
        return Array(UnsafeBufferPointer(start: channelData[0], count: count))
    }

    private static func readFloatSamples(file: AVAudioFile, format: AVAudioFormat) throws -> [Float] {
        let frameCount = Int(file.length)
        guard frameCount > 0 else { return [] }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw AudioFileLoaderError.cannotCreateBuffer
        }

        do {
            try file.read(into: buffer)
        } catch {
            throw AudioFileLoaderError.readFailed(error)
        }

        guard buffer.frameLength > 0 else { return [] }

        if format.commonFormat == .pcmFormatFloat32 {
            let channelCount = Int(format.channelCount)
            let length = Int(buffer.frameLength) * channelCount
            var result = [Float](repeating: 0, count: length)
            guard let channelData = buffer.floatChannelData else {
                throw AudioFileLoaderError.conversionFailed(nil)
            }
            if channelCount == 1 {
                memcpy(&result, channelData[0], length * MemoryLayout<Float>.size)
            } else {
                for channel in 0..<channelCount {
                    for frame in 0..<Int(buffer.frameLength) {
                        result[frame * channelCount + channel] = channelData[channel][frame]
                    }
                }
            }
            return result
        } else {
            // Convert int16 samples to float.
            guard let channelData = buffer.int16ChannelData else {
                throw AudioFileLoaderError.conversionFailed(nil)
            }
            let channelCount = Int(format.channelCount)
            let length = Int(buffer.frameLength) * channelCount
            var result = [Float](repeating: 0, count: length)
            for channel in 0..<channelCount {
                for frame in 0..<Int(buffer.frameLength) {
                    result[frame * channelCount + channel] = Float(channelData[channel][frame]) / 32768.0
                }
            }
            return result
        }
    }
}

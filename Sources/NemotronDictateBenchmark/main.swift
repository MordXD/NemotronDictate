import Foundation
import MachO
import NemotronStreamingASR

@main
struct Benchmark {
    static func main() async {
        setbuf(stdout, nil)
        print("Nemotron 3.5 ASR Benchmark")
        print("============================")
        print("")

        let language = "ru-RU"
        let audioDuration: Double = 5.0
        let sampleRate = 16000
        let sampleCount = Int(audioDuration * Double(sampleRate))

        // Generate a 440 Hz sine wave as a stand-in for speech.
        var audio = [Float](repeating: 0, count: sampleCount)
        for i in 0..<audio.count {
            audio[i] = sin(2.0 * .pi * 440.0 * Float(i) / Float(sampleRate)) * 0.3
        }

        // MARK: Cold load
        print("Downloading / cold-loading model (this may take a while on first run)...")
        print("Model ID: \(NemotronStreamingASRModel.defaultModelId)")
        let memBeforeCold = Memory.currentMB()
        let coldLoadStart = Date()
        var model: NemotronStreamingASRModel? = nil
        let coldHeartbeat = startHeartbeat(label: "cold load")
        do {
            model = try await NemotronStreamingASRModel.fromPretrained(
                modelId: NemotronStreamingASRModel.defaultModelId
            ) { fraction, status in
                print("  [load] \(Int(fraction * 100))% - \(status)")
            }
        } catch {
            coldHeartbeat.cancel()
            print("Failed to load model: \(error)")
            return
        }
        coldHeartbeat.cancel()
        let coldLoadEnd = Date()
        let coldLoadMs = coldLoadEnd.timeIntervalSince(coldLoadStart) * 1000
        let memAfterCold = Memory.currentMB()
        print(String(format: "Cold model load: %.0f ms", coldLoadMs))
        print(String(format: "Memory after cold load: %.0f MB (delta: %.0f MB)", memAfterCold, memAfterCold - memBeforeCold))
        print("")

        guard let loadedModel = model else { return }

        // MARK: First inference (warm-up)
        print("Warm-up inference on \(Int(audioDuration))s of audio...")
        do {
            _ = try loadedModel.transcribeAudio(audio, sampleRate: sampleRate, language: language)
        } catch {
            print("Warm-up failed: \(error)")
        }
        print("")

        // MARK: Benchmark inference
        print("Benchmarking inference...")
        let inferenceStart = Date()
        var text = ""
        do {
            text = try loadedModel.transcribeAudio(audio, sampleRate: sampleRate, language: language)
        } catch {
            print("Inference failed: \(error)")
        }
        let inferenceEnd = Date()
        let inferenceMs = inferenceEnd.timeIntervalSince(inferenceStart) * 1000
        let rtf = inferenceMs / (audioDuration * 1000)
        let peakMemory = Memory.currentMB()

        print(String(format: "Inference time: %.0f ms", inferenceMs))
        print(String(format: "Audio duration: %.2f s", audioDuration))
        print(String(format: "RTF: %.3f (%.1f× faster than real-time)", rtf, 1.0 / rtf))
        print(String(format: "Peak memory: %.0f MB", peakMemory))
        print("Transcript: \"\(text)\"")
        print("")

        // MARK: Unload and warm load
        print("Unloading model...")
        // Force deallocation by removing the last strong reference.
        let weakRef = WeakBox(model!)
        model = nil
        // Spin briefly to let the autorelease pool drain.
        await Task.yield()
        if weakRef.value == nil {
            print("Model deallocated.")
        }
        let memAfterUnload = Memory.currentMB()
        print(String(format: "Memory after unload: %.0f MB (delta: %.0f MB)", memAfterUnload, memAfterUnload - memAfterCold))
        print("")

        print("Warm-loading model (files already cached)...")
        let warmLoadStart = Date()
        let warmHeartbeat = startHeartbeat(label: "warm load")
        do {
            model = try await NemotronStreamingASRModel.fromPretrained(
                modelId: NemotronStreamingASRModel.defaultModelId
            )
        } catch {
            warmHeartbeat.cancel()
            print("Warm load failed: \(error)")
            return
        }
        warmHeartbeat.cancel()
        let warmLoadEnd = Date()
        let warmLoadMs = warmLoadEnd.timeIntervalSince(warmLoadStart) * 1000
        print(String(format: "Warm model load: %.0f ms", warmLoadMs))
        print("")

        // MARK: Second inference
        print("Second inference pass...")
        let inference2Start = Date()
        do {
            _ = try model?.transcribeAudio(audio, sampleRate: sampleRate, language: language)
        } catch {
            print("Second inference failed: \(error)")
        }
        let inference2Ms = Date().timeIntervalSince(inference2Start) * 1000
        print(String(format: "Second inference time: %.0f ms (RTF %.3f)", inference2Ms, inference2Ms / (audioDuration * 1000)))
        print("")

        print("============================")
        print("Summary")
        print(String(format: "  Cold load:   %.0f ms", coldLoadMs))
        print(String(format: "  Warm load:   %.0f ms", warmLoadMs))
        print(String(format: "  Inference:   %.0f ms (RTF %.3f)", inferenceMs, rtf))
        print(String(format: "  Peak RAM:    %.0f MB", peakMemory))
        print("")
        if warmLoadMs < 2000 {
            print("Conclusion: warm load is fast. For occasional use, unloading after each session is fine.")
        } else {
            print("Conclusion: warm load is slow enough that keeping the model resident may be preferable if you dictate often.")
        }
    }
}

final class WeakBox {
    weak var value: AnyObject?
    init(_ value: AnyObject) { self.value = value }
}

func startHeartbeat(label: String) -> Task<Void, Never> {
    Task {
        var elapsed = 0
        while true {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            elapsed += 5
            print("  ... \(label) still in progress (\(elapsed)s elapsed)")
        }
    }
}

enum Memory {
    static func currentMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info>.size / MemoryLayout<integer_t>.size)
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1024.0 / 1024.0
    }
}

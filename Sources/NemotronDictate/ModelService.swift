import Foundation
import NemotronStreamingASR

actor ModelService {
    private var model: NemotronStreamingASRModel?
    private var language: String?

    /// Load the model on demand. If already loaded, return the cached instance.
    func load(
        language: String,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> NemotronStreamingASRModel {
        if let model {
            return model
        }

        let loaded = try await NemotronStreamingASRModel.fromPretrained(
            modelId: NemotronStreamingASRModel.defaultModelId,
            progressHandler: progress
        )
        self.model = loaded
        self.language = language

        // Speculative warm-up: run a single 1-second dummy inference with silence
        // to warm ANE/GPU caches. The result is discarded.
        let silence = [Float](repeating: 0.0, count: 16000)
        _ = try? loaded.transcribeAudio(silence, sampleRate: 16000, language: language)

        return loaded
    }

    /// Run inference on the actor to keep the non-Sendable model isolated.
    func transcribe(
        samples: [Float],
        language: String,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> String {
        let model = try await load(language: language, progress: progress)
        // NemotronStreamingASRModel is not thread-safe; running on this actor serializes access.
        return try model.transcribeAudio(samples, sampleRate: 16000, language: language)
    }

    func unload() {
        model = nil
        language = nil
    }

    var isLoaded: Bool {
        model != nil
    }
}

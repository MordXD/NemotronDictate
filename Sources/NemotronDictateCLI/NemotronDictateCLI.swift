import Foundation
import NemotronStreamingASR

struct TranscriptionResult: Codable {
    let file: String?
    let text: String
    let language: String
    let durationSeconds: Double
    let inferenceTimeMs: Double
}

@main
struct NemotronDictateCLI {
    static func main() async {
        setbuf(stdout, nil)

        let arguments: Arguments
        do {
            arguments = try parseArguments(CommandLine.arguments)
        } catch {
            printError("Error: \(error)")
            print(helpText)
            exit(1)
        }

        if arguments.showHelp {
            print(helpText)
            exit(0)
        }

        let fileURLs: [URL]
        do {
            fileURLs = try arguments.filePaths.map { path in
                let expanded = NSString(string: path).expandingTildeInPath
                var url = URL(fileURLWithPath: expanded)
                if url.path.hasPrefix("/") == false {
                    url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                        .appendingPathComponent(expanded)
                }
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw AudioFileLoaderError.cannotOpen(url, CocoaError(.fileNoSuchFile))
                }
                return url
            }
        } catch {
            printError("Error: \(error)")
            exit(1)
        }

        var model: NemotronStreamingASRModel?

        do {
            if arguments.verbose {
                print("Loading model \(NemotronStreamingASRModel.defaultModelId)...")
            }
            let loadStart = Date()
            model = try await NemotronStreamingASRModel.fromPretrained(
                modelId: NemotronStreamingASRModel.defaultModelId
            ) { fraction, status in
                if arguments.verbose {
                    print("  [load] \(Int(fraction * 100))% - \(status)")
                }
            }
            if arguments.verbose {
                print(String(format: "Model loaded in %.0f ms", Date().timeIntervalSince(loadStart) * 1000))
            }
        } catch {
            printError("Error: Failed to load model: \(error.localizedDescription)")
            exit(1)
        }

        guard let loadedModel = model else {
            printError("Error: Model is nil after loading.")
            exit(1)
        }

        var results = [TranscriptionResult]()

        for (index, url) in fileURLs.enumerated() {
            if arguments.verbose {
                print("")
                print("Processing \(url.lastPathComponent) (\(index + 1)/\(fileURLs.count))...")
            }

            let samples: [Float]
            do {
                let decodeStart = Date()
                samples = try AudioFileLoader.loadSamples(from: url)
                if arguments.verbose {
                    let duration = Double(samples.count) / AudioFileLoader.targetSampleRate
                    print(String(format: "  Decoded %d samples (%.2f s) in %.0f ms", samples.count, duration, Date().timeIntervalSince(decodeStart) * 1000))
                }
            } catch {
                printError("Error: \(error)")
                if !arguments.keepWarm {
                    model = nil
                }
                exit(1)
            }

            let inferenceStart = Date()
            let text: String
            do {
                text = try loadedModel.transcribeAudio(samples, sampleRate: 16000, language: arguments.language)
            } catch {
                printError("Error: Transcription failed for '\(url.lastPathComponent)': \(error.localizedDescription)")
                if !arguments.keepWarm {
                    model = nil
                }
                exit(1)
            }
            let inferenceMs = Date().timeIntervalSince(inferenceStart) * 1000
            let durationSeconds = Double(samples.count) / AudioFileLoader.targetSampleRate

            if arguments.verbose {
                let rtf = durationSeconds > 0 ? inferenceMs / (durationSeconds * 1000) : 0
                print(String(format: "  Inference: %.0f ms (RTF %.3f)", inferenceMs, rtf))
            }

            let result = TranscriptionResult(
                file: url.path,
                text: text,
                language: arguments.language,
                durationSeconds: durationSeconds,
                inferenceTimeMs: inferenceMs
            )
            results.append(result)

            // Output per-file if output directory is set.
            if let outputDirectory = arguments.outputDirectory {
                do {
                    try writeResult(result, arguments: arguments, outputDirectory: outputDirectory)
                } catch {
                    printError("Error: Failed to write output: \(error.localizedDescription)")
                    if !arguments.keepWarm {
                        model = nil
                    }
                    exit(1)
                }
            }
        }

        if arguments.outputDirectory == nil {
            printOutput(results, arguments: arguments)
        }

        if !arguments.keepWarm {
            if arguments.verbose {
                print("")
                print("Unloading model...")
            }
            model = nil
            await Task.yield()
        } else if arguments.verbose {
            print("")
            print("Keep-warm enabled: model remains loaded.")
        }
    }

    private static func printOutput(_ results: [TranscriptionResult], arguments: Arguments) {
        switch arguments.format {
        case .txt:
            if results.count == 1, let result = results.first {
                print(result.text)
            } else {
                for result in results {
                    if let file = result.file {
                        print("=== \(file) ===")
                    }
                    print(result.text)
                    print("")
                }
            }
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do {
                if results.count == 1, let result = results.first {
                    let data = try encoder.encode(result)
                    print(String(data: data, encoding: .utf8) ?? "")
                } else {
                    let data = try encoder.encode(results)
                    print(String(data: data, encoding: .utf8) ?? "")
                }
            } catch {
                printError("Error: Failed to encode JSON: \(error.localizedDescription)")
                exit(1)
            }
        }
    }

    private static func writeResult(
        _ result: TranscriptionResult,
        arguments: Arguments,
        outputDirectory: String
    ) throws {
        let expanded = NSString(string: outputDirectory).expandingTildeInPath
        var dirURL = URL(fileURLWithPath: expanded)
        if dirURL.path.hasPrefix("/") == false {
            dirURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(expanded)
        }

        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        guard let sourcePath = result.file else { return }
        let baseName = URL(fileURLWithPath: sourcePath).deletingPathExtension().lastPathComponent
        let ext = arguments.format == .json ? "json" : "txt"
        let outputURL = dirURL.appendingPathComponent("\(baseName).\(ext)")

        switch arguments.format {
        case .txt:
            try result.text.write(to: outputURL, atomically: true, encoding: .utf8)
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(result)
            try data.write(to: outputURL)
        }

        if arguments.verbose {
            print("  Wrote \(outputURL.path)")
        }
    }
}

// MARK: - stderr helper

private func printError(_ string: String) {
    FileHandle.standardError.write(Data(string.utf8))
    FileHandle.standardError.write(Data("\n".utf8))
}

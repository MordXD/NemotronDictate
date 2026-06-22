import Foundation

struct Arguments {
    var filePaths: [String] = []
    var language: String = "ru-RU"
    var outputPath: String?
    var outputDirectory: String?
    var format: OutputFormat = .txt
    var keepWarm: Bool = false
    var verbose: Bool = false
    var showHelp: Bool = false

    enum OutputFormat: String {
        case txt
        case json
    }
}

enum ArgumentError: Error, CustomStringConvertible {
    case missingFiles
    case unknownFlag(String)
    case missingValue(String)
    case invalidFormat(String)

    var description: String {
        switch self {
        case .missingFiles:
            return "No audio files specified."
        case .unknownFlag(let flag):
            return "Unknown flag: \(flag)"
        case .missingValue(let flag):
            return "Missing value for flag: \(flag)"
        case .invalidFormat(let value):
            return "Invalid format '\(value)'. Use 'txt' or 'json'."
        }
    }
}

func parseArguments(_ args: [String]) throws -> Arguments {
    var arguments = Arguments()
    var index = 1 // skip executable name

    while index < args.count {
        let arg = args[index]

        switch arg {
        case "-h", "--help":
            arguments.showHelp = true
            index += 1
        case "-l", "--language":
            guard index + 1 < args.count else {
                throw ArgumentError.missingValue(arg)
            }
            arguments.language = args[index + 1]
            index += 2
        case "-o", "--output":
            guard index + 1 < args.count else {
                throw ArgumentError.missingValue(arg)
            }
            arguments.outputPath = args[index + 1]
            index += 2
        case "--output-dir":
            guard index + 1 < args.count else {
                throw ArgumentError.missingValue(arg)
            }
            arguments.outputDirectory = args[index + 1]
            index += 2
        case "-f", "--format":
            guard index + 1 < args.count else {
                throw ArgumentError.missingValue(arg)
            }
            let raw = args[index + 1].lowercased()
            guard let format = Arguments.OutputFormat(rawValue: raw) else {
                throw ArgumentError.invalidFormat(raw)
            }
            arguments.format = format
            index += 2
        case "--keep-warm":
            arguments.keepWarm = true
            index += 1
        case "-v", "--verbose":
            arguments.verbose = true
            index += 1
        default:
            if arg.hasPrefix("-") {
                throw ArgumentError.unknownFlag(arg)
            }
            arguments.filePaths.append(arg)
            index += 1
        }
    }

    if !arguments.showHelp && arguments.filePaths.isEmpty {
        throw ArgumentError.missingFiles
    }

    return arguments
}

let helpText = """
Usage: nemotron [options] <audio-file> [<audio-file> ...]

Transcribe audio files locally using the Nemotron 3.5 ASR CoreML model.

Options:
  -l, --language <lang>   Language code (default: ru-RU)
  -o, --output <path>     Write transcription to a file (single input only)
      --output-dir <dir>  Write transcriptions to this directory (batch mode)
  -f, --format <format>   Output format: txt or json (default: txt)
      --keep-warm         Keep the model loaded between files (faster batch)
  -v, --verbose           Print progress and benchmark info
  -h, --help              Show this help message

Examples:
  nemotron recording.m4a
  nemotron -l en-US ./interview.wav -o result.txt
  nemotron --keep-warm chunk1.wav chunk2.wav chunk3.wav --output-dir ./out
  nemotron ./call.wav --format json | jq '.text'
"""

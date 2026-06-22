import AppKit
import Combine
import Foundation
import MachO
import SwiftUI

struct AppSettings: Codable {
    var version = 1
    var keyCode: Int = 96
    var modifierFlags: UInt64 = 0
    var hotkey: String = "F5"
    var language: String = "ru-RU"
    var keepWarmEnabled: Bool = true
    var interceptSystemDictation: Bool = true
}

struct KeyboardShortcut: Codable {
    var keyCode: Int
    var modifierFlags: UInt64
    var name: String
}

@MainActor
final class AppState: ObservableObject {
    @Published var isRecording = false
    @Published var isLoadingModel = false
    @Published var loadingProgress: Double = 0
    @Published var loadingStatus = ""
    @Published var statusMessage = "Ready"
    @Published var lastTranscript = ""
    @Published var lastBenchmark: BenchmarkEntry?
    @Published var language = "ru-RU" {
        didSet { save() }
    }
    @Published var keepWarmEnabled = true {
        didSet { save() }
    }
    @Published var keyCode = 97
    @Published var modifierFlags = CGEventFlags()
    @Published var hotkey = "F6"
    @Published var accessibilityPermissionGranted = false
    @Published var interceptSystemDictation = true {
        didSet { save(); installSystemDictationInterceptor() }
    }

    private var lastUsed: Date?
    private let keepWarmTTL: TimeInterval = 300
    private var evictionTask: Task<Void, Never>?
    private var benchmarkSession: BenchmarkSession?

    private let modelService = ModelService()
    private let audioRecorder = AudioRecorder()
    private let textInjector = TextInjector()
    private let benchmarkStore = BenchmarkStore()
    private let widgetManager = DictationWidgetManager()
    private var hotkeyManager: HotkeyManager?
    private var systemDictationInterceptor: SystemDictationInterceptor?
    private var prewarmTask: Task<Void, Never>?

    private let settingsKey = "NemotronDictateSettings"
    private let legacyShortcutKey = "NemotronDictateShortcut"

    init() {
        registerDefaults()
        load()
        installHotkey()
        installSystemDictationInterceptor()
        registerSleepWakeNotifications()
        registerWidgetStopNotification()
        prewarmModelIfAppropriate()
        updateAccessibilityStatus()
    }

    private func updateAccessibilityStatus() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false]
        accessibilityPermissionGranted = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    private func registerDefaults() {
        let defaults = AppSettings()
        if let data = try? JSONEncoder().encode(defaults) {
            UserDefaults.standard.register(defaults: [settingsKey: data])
        }
    }

    private func save() {
        let settings = AppSettings(
            version: 1,
            keyCode: keyCode,
            modifierFlags: modifierFlags.rawValue,
            hotkey: hotkey,
            language: language,
            keepWarmEnabled: keepWarmEnabled,
            interceptSystemDictation: interceptSystemDictation
        )
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let settings = try? JSONDecoder().decode(AppSettings.self, from: data) {
            keyCode = settings.keyCode
            modifierFlags = CGEventFlags(rawValue: settings.modifierFlags)
            hotkey = settings.hotkey
            language = settings.language
            keepWarmEnabled = settings.keepWarmEnabled
            interceptSystemDictation = settings.interceptSystemDictation
        } else {
            migrateFromLegacyShortcut()
        }
    }

    private func migrateFromLegacyShortcut() {
        guard let data = UserDefaults.standard.data(forKey: legacyShortcutKey),
              let shortcut = try? JSONDecoder().decode(KeyboardShortcut.self, from: data) else {
            return
        }
        keyCode = shortcut.keyCode
        modifierFlags = CGEventFlags(rawValue: shortcut.modifierFlags)
        hotkey = shortcut.name
        save()
        UserDefaults.standard.removeObject(forKey: legacyShortcutKey)
    }

    func resetToDefaults() {
        let defaults = AppSettings()
        keyCode = defaults.keyCode
        modifierFlags = CGEventFlags(rawValue: defaults.modifierFlags)
        hotkey = defaults.hotkey
        language = defaults.language
        keepWarmEnabled = defaults.keepWarmEnabled
        interceptSystemDictation = defaults.interceptSystemDictation
        save()
        installHotkey()
        installSystemDictationInterceptor()
    }

    func resetShortcutToDefault() {
        let defaults = AppSettings()
        keyCode = defaults.keyCode
        modifierFlags = CGEventFlags(rawValue: defaults.modifierFlags)
        hotkey = defaults.hotkey
        save()
        installHotkey()
    }

    private func installSystemDictationInterceptor() {
        systemDictationInterceptor?.invalidate()
        systemDictationInterceptor = nil
        guard interceptSystemDictation else { return }
        systemDictationInterceptor = SystemDictationInterceptor(handler: { [weak self] in
            Task { @MainActor in
                self?.toggleRecording()
            }
        })
    }

    private func registerWidgetStopNotification() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWidgetStopRequested),
            name: .dictationWidgetStopRequested,
            object: nil
        )
    }

    @objc private func handleWidgetStopRequested() {
        guard isRecording else { return }
        stopRecording()
    }

    private func installHotkey() {
        // Skip installation on first launch if shortcut is unconfigured
        if keyCode == 0 && modifierFlags.rawValue == 0 {
            return
        }
        hotkeyManager = HotkeyManager(
            keyCode: keyCode,
            modifierFlags: modifierFlags,
            handler: { [weak self] in
                Task { @MainActor in
                    self?.toggleRecording()
                }
            }
        )
    }

    func setShortcut(keyCode: Int, modifierFlags: CGEventFlags, name: String) {
        self.keyCode = keyCode
        self.modifierFlags = modifierFlags
        self.hotkey = name
        save()
        hotkeyManager = nil
        installHotkey()
    }

    func toggleRecording() {
        guard !isLoadingModel else { return }
        // Cancel any pending eviction or prewarm if the user starts recording manually.
        evictionTask?.cancel()
        evictionTask = nil
        prewarmTask?.cancel()
        prewarmTask = nil
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        benchmarkSession = BenchmarkSession()
        benchmarkSession?.record(.recordingStart)

        audioRecorder.start()
        isRecording = true
        widgetManager.show(audioLevelPublisher: audioRecorder.levelPublisher)
        statusMessage = "Recording... press \(hotkey) to stop"
    }

    private func stopRecording() {
        let samples = audioRecorder.stop()
        isRecording = false
        widgetManager.hide()
        benchmarkSession?.record(.recordingStop)
        benchmarkSession?.audioSamples = samples.count

        Task {
            await transcribe(samples: samples)
        }
    }

    private func transcribe(samples: [Float]) async {
        isLoadingModel = true
        loadingStatus = "Loading Nemotron ASR..."
        loadingProgress = 0
        benchmarkSession?.record(.modelLoadStart)
        let memoryBefore = Memory.currentMB()

        let progress: @Sendable (Double, String) -> Void = { [weak self] fraction, status in
            Task { @MainActor [weak self] in
                self?.loadingProgress = fraction
                self?.loadingStatus = status
            }
        }

        do {
            _ = try await modelService.load(language: language, progress: progress)
            benchmarkSession?.record(.modelLoadEnd)
            benchmarkSession?.modelLoadMemoryMB = Memory.currentMB() - memoryBefore

            benchmarkSession?.record(.inferenceStart)
            let text = try await modelService.transcribe(
                samples: samples,
                language: language,
                progress: progress
            )
            benchmarkSession?.record(.inferenceEnd)
            benchmarkSession?.peakMemoryMB = Memory.currentMB()

            lastTranscript = text
            statusMessage = text.isEmpty ? "No speech detected" : "Transcribed \(text.count) chars"

            if !text.isEmpty {
                textInjector.type(text)
            }

            let entry = benchmarkStore.append(session: benchmarkSession, transcript: text, language: language)
            lastBenchmark = entry

            lastUsed = Date()
            scheduleEviction()
        } catch {
            statusMessage = "Error: \(error.localizedDescription)"
            lastTranscript = ""
        }
        isLoadingModel = false
        loadingProgress = 0
    }

    private func scheduleEviction() {
        evictionTask?.cancel()
        evictionTask = Task { [weak self] in
            guard let self else { return }
            if !self.keepWarmEnabled {
                await self.modelService.unload()
                return
            }
            try? await Task.sleep(for: .seconds(self.keepWarmTTL))
            guard !Task.isCancelled else { return }
            if let lastUsed = self.lastUsed,
               Date().timeIntervalSince(lastUsed) >= self.keepWarmTTL {
                await self.modelService.unload()
            }
        }
    }

    private func registerSleepWakeNotifications() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func handleWillSleep() {
        Task { [weak self] in
            await self?.modelService.unload()
        }
    }

    @objc private func handleDidWake() {
        prewarmModelIfAppropriate()
    }

    private func prewarmModelIfAppropriate() {
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        guard !isRecording, !isLoadingModel else { return }
        guard !isUnderMemoryPressure() else { return }
        prewarmTask?.cancel()
        prewarmTask = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.modelService.load(language: self.language, progress: { _, _ in })
            } catch {
                // Silently ignore prewarm failures.
            }
        }
    }

    private func isUnderMemoryPressure() -> Bool {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let hostPort = mach_host_self()
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        mach_port_deallocate(mach_task_self_, hostPort)
        guard kerr == KERN_SUCCESS else { return false }
        let totalPages = info.active_count + info.inactive_count + info.wire_count + info.free_count + info.purgeable_count
        guard totalPages > 0 else { return false }
        let freePages = info.free_count + info.inactive_count + info.purgeable_count
        let freeRatio = Double(freePages) / Double(totalPages)
        return freeRatio < 0.10
    }

    func openBenchmarkLog() {
        benchmarkStore.openInFinder()
    }

    func clearBenchmarkLog() {
        benchmarkStore.clear()
        lastBenchmark = nil
    }
}

enum BenchmarkEvent {
    case recordingStart
    case recordingStop
    case modelLoadStart
    case modelLoadEnd
    case inferenceStart
    case inferenceEnd
}

@MainActor
final class BenchmarkSession {
    private var events: [BenchmarkEvent: Date] = [:]
    var audioSamples = 0
    var modelLoadMemoryMB: Double = 0
    var peakMemoryMB: Double = 0

    func record(_ event: BenchmarkEvent) {
        events[event] = Date()
    }

    func time(from: BenchmarkEvent, to: BenchmarkEvent) -> TimeInterval? {
        guard let start = events[from], let end = events[to] else { return nil }
        return end.timeIntervalSince(start)
    }

    var audioDurationMs: Double {
        Double(audioSamples) / 16000.0 * 1000.0
    }
}

struct BenchmarkEntry: Codable, Identifiable {
    let id = UUID()
    let timestamp: Date
    let audioDurationMs: Double
    let modelLoadMs: Double
    let inferenceMs: Double
    let e2eLatencyMs: Double
    let rtf: Double
    let peakMemoryMB: Double
    let modelLoadMemoryMB: Double
    let transcript: String
    let language: String

    private enum CodingKeys: String, CodingKey {
        case timestamp, audioDurationMs, modelLoadMs, inferenceMs, e2eLatencyMs, rtf, peakMemoryMB, modelLoadMemoryMB, transcript, language
    }
}

final class BenchmarkStore {
    private let logURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("NemotronDictate")
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        logURL = support.appendingPathComponent("benchmarks.jsonl")
    }

    @MainActor
    func append(session: BenchmarkSession?, transcript: String, language: String) -> BenchmarkEntry? {
        guard let session else { return nil }
        let modelLoadMs = session.time(from: .modelLoadStart, to: .modelLoadEnd).map { $0 * 1000 } ?? 0
        let inferenceMs = session.time(from: .inferenceStart, to: .inferenceEnd).map { $0 * 1000 } ?? 0
        let e2eLatencyMs = session.time(from: .recordingStop, to: .inferenceEnd).map { $0 * 1000 } ?? 0
        let rtf = session.audioDurationMs > 0 ? inferenceMs / session.audioDurationMs : 0

        let entry = BenchmarkEntry(
            timestamp: Date(),
            audioDurationMs: session.audioDurationMs,
            modelLoadMs: modelLoadMs,
            inferenceMs: inferenceMs,
            e2eLatencyMs: e2eLatencyMs,
            rtf: rtf,
            peakMemoryMB: session.peakMemoryMB,
            modelLoadMemoryMB: session.modelLoadMemoryMB,
            transcript: transcript,
            language: language
        )

        if let data = try? JSONEncoder().encode(entry),
           let line = String(data: data, encoding: .utf8) {
            if let fh = FileHandle(forWritingAtPath: logURL.path) {
                fh.seekToEndOfFile()
                fh.write((line + "\n").data(using: .utf8)!)
                fh.closeFile()
            } else {
                FileManager.default.createFile(atPath: logURL.path, contents: (line + "\n").data(using: .utf8))
            }
        }
        return entry
    }

    func openInFinder() {
        NSWorkspace.shared.open(logURL.deletingLastPathComponent())
    }

    func clear() {
        try? FileManager.default.removeItem(at: logURL)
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

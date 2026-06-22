import SwiftUI
import AppKit

struct MenuView: View {
    @ObservedObject var appState: AppState

    private var hasConflict: Bool {
        knownConflicts.contains(appState.hotkey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: appState.isRecording ? "mic.fill" : "mic")
                    .foregroundStyle(appState.isRecording ? .red : .accentColor)
                Text(appState.statusMessage)
                    .font(.body)
                Spacer()
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Status: \(appState.statusMessage)")

            if appState.isLoadingModel {
                VStack(alignment: .leading, spacing: 4) {
                    Text(appState.loadingStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProgressView(value: appState.loadingProgress)
                        .progressViewStyle(.linear)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Loading: \(appState.loadingStatus)")
            }

            if !appState.lastTranscript.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Last transcript")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(appState.lastTranscript)
                        .font(.caption)
                        .lineLimit(3)
                        .padding(8)
                        .background(Color(NSColor.controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(appState.lastTranscript, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .accessibilityLabel("Copy last transcript")
                    .accessibilityHint("Copies the last transcribed text to the clipboard")
                }
            }

            Divider()

            Button {
                appState.toggleRecording()
            } label: {
                Label(
                    appState.isRecording ? "Stop dictation" : "Start dictation",
                    systemImage: appState.isRecording ? "stop.circle.fill" : "mic.circle.fill"
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(appState.isRecording ? "Stop dictation" : "Start dictation")
            .accessibilityHint("Toggles voice recording on or off")

            Divider()

            // Shortcut configuration — now inline in the menu bar dropdown.
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Shortcut")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Default") {
                        appState.resetShortcutToDefault()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Reset shortcut to default")
                }

                HStack(spacing: 8) {
                    ShortcutRecorder(
                        keyCode: $appState.keyCode,
                        modifierFlags: $appState.modifierFlags,
                        name: $appState.hotkey
                    )
                    .onChange(of: appState.keyCode) { applyShortcut() }
                    .onChange(of: appState.modifierFlags) { applyShortcut() }

                    Text(appState.hotkey)
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(NSColor.controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )
                }

                if hasConflict {
                    Label("This shortcut may conflict with a system shortcut.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Text("Click the field and press a key combo. Press Esc to cancel. The microphone key can be assigned but macOS may intercept it.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Intercept dedicated Dictation key", isOn: $appState.interceptSystemDictation)
                    .font(.caption)

                Text("When enabled, the special Dictation key on newer MacBooks triggers NemotronDictate. Use the shortcut above for F5.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if appState.keyCode == 96 && appState.modifierFlags.isEmpty {
                    Label("F5 is already your custom shortcut; the Dictation key is handled separately.", systemImage: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Keep model warm", isOn: $appState.keepWarmEnabled)
                    .font(.caption)

                Picker("Language", selection: $appState.language) {
                    Text("Russian").tag("ru-RU")
                    Text("English (US)").tag("en-US")
                    Text("Auto").tag("auto")
                }
                .pickerStyle(.segmented)
                .font(.caption)
            }

            Divider()

            if let benchmark = appState.lastBenchmark {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Last benchmark").font(.caption).foregroundStyle(.secondary)
                    BenchmarkRow(label: "Model load", value: String(format: "%.0f ms", benchmark.modelLoadMs))
                    BenchmarkRow(label: "Inference", value: String(format: "%.0f ms", benchmark.inferenceMs))
                    BenchmarkRow(label: "E2E latency", value: String(format: "%.0f ms", benchmark.e2eLatencyMs))
                    BenchmarkRow(label: "RTF", value: String(format: "%.3f", benchmark.rtf))
                    BenchmarkRow(label: "Peak RAM", value: String(format: "%.0f MB", benchmark.peakMemoryMB))
                }
                .font(.caption2)
                .monospacedDigit()
            }

            HStack {
                Button("Open log") { appState.openBenchmarkLog() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .accessibilityLabel("Open benchmark log")
                Spacer()
                Button("Clear log") { appState.clearBenchmarkLog() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .accessibilityLabel("Clear benchmark log")
            }

            Button("Quit") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.plain)
                .font(.caption)
                .accessibilityLabel("Quit application")
        }
        .padding()
        .frame(width: 320)
    }

    private func applyShortcut() {
        appState.setShortcut(
            keyCode: appState.keyCode,
            modifierFlags: appState.modifierFlags,
            name: appState.hotkey
        )
    }

    private let knownConflicts: Set<String> = [
        "Cmd+Space",
        "Cmd+Tab",
        "Cmd+Shift+3",
        "Cmd+Shift+4",
        "Cmd+Shift+5",
        "Cmd+Option+Esc",
        "Ctrl+Up",
        "Ctrl+Down",
        "Ctrl+Left",
        "Ctrl+Right",
        "Option+Cmd+Space",
        "Cmd+H",
        "Cmd+M",
        "Cmd+Q",
        "Cmd+W",
        "Cmd+N",
        "Cmd+O",
        "Cmd+S",
        "Cmd+P",
        "Cmd+Z",
        "Cmd+Shift+Z",
        "Cmd+X",
        "Cmd+C",
        "Cmd+V",
        "Cmd+A",
        "Cmd+F",
        "Cmd+G",
        "Cmd+T",
        "Cmd+Shift+T",
    ]
}

private struct BenchmarkRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }
}

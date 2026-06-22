import SwiftUI
import AppKit

@main
struct NemotronDictateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState()

    private var menuBarIcon: String {
        if appState.isLoadingModel {
            return "arrow.clockwise"
        }
        return appState.isRecording ? "mic.fill" : "mic"
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(appState: appState)
        } label: {
            Image(systemName: menuBarIcon)
                .foregroundStyle(appState.isRecording ? .red : .primary)
                .contentTransition(.symbolEffect(.replace))
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

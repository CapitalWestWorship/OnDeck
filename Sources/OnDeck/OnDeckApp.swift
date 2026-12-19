import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the window keeps OnDeck running (like OnSite), so the "OnDeck" MIDI port stays open
    /// and ProPresenter cues still fire. Reopen it from the Dock or the menu bar icon; ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct OnDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("OnDeck", id: "main") {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1000, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 780)
        .commands { OnDeckCommands(model: model) }

        // Settings get their own window so it stays open while you copy keys from a browser.
        Window("OnDeck Settings", id: "settings") {
            SettingsPanel()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        // Menu bar icon: brings the window back after it's closed, and shows whether cues are armed.
        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            Image(systemName: model.isPaused ? "pause.circle" : "music.note.list")
        }
    }
}

/// The menu under OnDeck's menu bar icon.
struct MenuBarContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let live = model.liveOccurrence {
            Text(model.isPaused ? "\(live.window.name) is live (cues paused)" : "\(live.window.name) is live")
        } else if let next = model.currentOccurrence {
            Text("Next: \(next.window.name) \(ServiceClock.relative(next.start, from: model.now))")
        } else {
            Text("No service windows")
        }
        if model.config.demoMode {
            Text("Demo mode: nothing is actually sent")
        }
        Divider()
        Button("Open OnDeck") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Toggle("Pause MIDI Cues", isOn: $model.isPaused)
        Button("Settings…") {
            openWindow(id: "settings")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("Quit OnDeck") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// App version and where new versions are published.
enum AppInfo {
    /// From Support/Info.plist. Shows "dev" under `swift run`, which has no Info.plist.
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
    static let latestReleaseURL = URL(string: "https://github.com/CapitalWestWorship/OnDeck/releases/latest")!

    static func openLatestRelease() {
        NSWorkspace.shared.open(latestReleaseURL)
    }
}

/// Menu item that opens the Settings window (needs a View to reach openWindow).
struct OpenSettingsMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Settings…") { openWindow(id: "settings") }
            .keyboardShortcut(",", modifiers: .command)
    }
}

/// The Mac menu bar: quick switches that don't need the window.
struct OnDeckCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Latest Release on GitHub…") { AppInfo.openLatestRelease() }
        }
        CommandGroup(replacing: .appSettings) {
            OpenSettingsMenuItem()
        }
        CommandGroup(replacing: .newItem) {
            Button("New Cue") { model.addCue() }
                .keyboardShortcut("n", modifiers: .command)
        }
        CommandMenu("Service") {
            Button("Refresh Roster") { Task { await model.refreshRoster() } }
                .keyboardShortcut("r", modifiers: .command)
            Toggle("Pause MIDI Cues", isOn: $model.isPaused)
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
            Toggle("Demo Mode (Nothing Is Sent)", isOn: Binding(
                get: { model.config.demoMode },
                set: { newValue in
                    model.config.demoMode = newValue
                    Task { await model.refreshRoster() }
                }))
        }
        CommandMenu("Send") {
            Button("Send Test Message") { Task { await model.sendTest() } }
                .keyboardShortcut("t", modifiers: [.command, .shift])
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            StatusStrip()
            Rectangle().fill(Theme.rail).frame(height: 1)
            HStack(spacing: 0) {
                CueSheet()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(Theme.rail).frame(width: 1)
                SidePanel()
                    .frame(width: 330)
            }
            Rectangle().fill(Theme.rail).frame(height: 1)
            MessageBar()
        }
        .background(Theme.house)
        .foregroundStyle(Theme.chalk)
        .ignoresSafeArea(.container, edges: .top)
    }
}

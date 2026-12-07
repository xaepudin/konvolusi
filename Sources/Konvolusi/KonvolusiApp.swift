import AppKit
import SwiftUI

extension Notification.Name {
    /// Posted when the app is reopened (Dock click, Spotlight, Finder) with no
    /// visible windows. The menu bar label listens and opens the main window.
    static let konvolusiOpenMainWindow = Notification.Name("KonvolusiOpenMainWindow")
}

/// The app is a menu bar agent whenever its windows are closed. Opt out of
/// AppKit's default last-window termination so closing the window keeps real-time
/// audio processing alive in the menu bar.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NotificationCenter.default.post(name: .konvolusiOpenMainWindow, object: nil)
        }
        return true
    }
}

@main
struct KonvolusiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    private let suppressWelcomeAtLaunch = CommandLine.arguments.contains("--show-main")

    init() {
        // `--diagnose` exercises the live audio path and exits before any UI exists.
        Diagnostics.runIfRequested()

        let model = AppModel()
        _model = State(initialValue: model)

        // Core Audio IO created before launch completes never receives callbacks;
        // defer startup until `didFinishLaunchingNotification` fires once.
        NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification,
                                               object: nil,
                                               queue: .main) { _ in
            guard !launchHandled else { return }
            launchHandled = true
            MainActor.assumeIsolated {
                DockVisibility.apply()
                model.start()
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model, meters: model.meters, status: model.status)
        } label: {
            MenuBarLabel(status: model.status)
        }
        .menuBarExtraStyle(.window)

        Window("Konvolusi", id: "main") {
            MainWindowView(model: model,
                           meters: model.meters,
                           status: model.status,
                           suppressWelcome: suppressWelcomeAtLaunch)
        }
        .defaultSize(width: 960, height: 640)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Add Impulse Responses…", action: model.addImpulseResponseFiles)
                    .keyboardShortcut("i", modifiers: .command)
                Button("Show Library in Finder", action: model.revealLibraryFolder)
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Refresh Library", action: model.refreshLibrary)
                    .keyboardShortcut("r", modifiers: .command)
            }

            CommandMenu("Audio") {
                Button(model.isRunning ? "Stop Engine" : "Start Engine", action: model.toggleRunning)
                    .keyboardShortcut(.return, modifiers: .command)

                Button(model.bypassed ? "Disable Bypass" : "Enable Bypass", action: model.toggleBypass)
                    .keyboardShortcut("b", modifiers: .command)

                Toggle("Normalize Loudness", isOn: $model.normalize)
                    .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Reset Output Gain", action: model.resetGain)
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(abs(model.gainDB) < 0.05)

                Divider()

                Button("Previous Impulse Response", action: model.selectPreviousIR)
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(model.items.count < 2)

                Button("Next Impulse Response", action: model.selectNextIR)
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(model.items.count < 2)

                Divider()

                Button("Engine Diagnostics…") {
                    NotificationCenter.default.post(name: .konvolusiOpenMainWindow, object: nil)
                    model.isDiagnosticsPresented = true
                }
                .keyboardShortcut("d", modifiers: .command)
            }
        }

        Settings {
            SettingsView(model: model)
        }
    }
}

/// Isolated so high-rate meter ticks never invalidate the `MenuBarExtra` scene.
private struct MenuBarLabel: View {
    var status: StatusStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let isActive = status.isRunning && !status.isBypassed
        Image(nsImage: KonvolusiMark.image(running: isActive, size: KonvolusiMark.menuBarSize))
            .renderingMode(.template)
            .opacity(status.isRunning ? (status.isBypassed ? 0.55 : 1.0) : 0.65)
            .accessibilityLabel("Konvolusi")
            .accessibilityValue(status.isRunning ? (status.isBypassed ? "Bypassed" : "Running") : "Stopped")
            .accessibilityHint("Opens the Konvolusi menu bar controls")
            .onReceive(NotificationCenter.default.publisher(for: .konvolusiOpenMainWindow)) { _ in
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}

/// Guards against a second launch notification starting a second engine.
private var launchHandled = false

import AppKit
import SwiftUI

enum PreferenceKey {
    static let hasCompletedOnboarding = "HasCompletedOnboarding"
}

/// Window/Dock lifecycle. The app is a menu bar agent whenever no window is open.
/// Opening the main window temporarily makes it a regular app so it appears in
/// the Dock and ⌘-Tab; closing the window returns it to the menu bar only without
/// stopping audio.
enum DockVisibility {
    static func apply() {
        NSApp.setActivationPolicy(.accessory)
    }

    static func showForWindow() {
        NSApp.setActivationPolicy(.regular)
    }

    static func hideAfterWindow() {
        // Stay regular if the Settings window is still visible.
        let hasOtherVisibleWindow = NSApp.windows.contains {
            $0.isVisible && $0.level == .normal && $0.title != "Konvolusi"
        }
        if !hasOtherVisibleWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

/// Native macOS Settings window (`⌘,`).
struct SettingsView: View {
    @Bindable var model: AppModel

    @AppStorage(PreferenceKey.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @Environment(\.openWindow) private var openWindow
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchAtLoginError: String?

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch Konvolusi at login", isOn: $launchAtLogin)
                    .disabled(!LaunchAtLogin.isSupported)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            try LaunchAtLogin.setEnabled(enabled)
                            launchAtLoginError = nil
                        } catch {
                            launchAtLoginError = error.localizedDescription
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }

                if !LaunchAtLogin.isSupported {
                    Text("Available when running Konvolusi from an installed .app bundle.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Toggle("Normalize impulse response loudness", isOn: $model.normalize)

                Text("Closing the main window removes Konvolusi from the Dock while keeping "
                    + "audio processing active in the menu bar. Quit from the menu bar to restore "
                    + "unprocessed system audio.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Library") {
                LabeledContent("Location") {
                    Text(model.folderURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 8) {
                    Button("Show in Finder", action: model.revealLibraryFolder)
                    Button("Restore Built-in Spaces", action: model.restoreBuiltInResponses)
                    Button("Refresh", action: model.refreshLibrary)
                }
            }

            Section("Audio & Permissions") {
                HStack(spacing: 8) {
                    Button("System Audio Recording Settings…", action: model.openPrivacySettings)
                    Button("Show Welcome Guide") {
                        hasCompletedOnboarding = false
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
            }

            Section("About Konvolusi") {
                LabeledContent("Version", value: "\(model.appVersion) (\(model.appBuild))")
                HStack(spacing: 14) {
                    Link("GitHub Repository", destination: URL(string: "https://github.com/xaepudin/konvolusi")!)
                    Link("GPL-3.0 License", destination: URL(string: "https://github.com/xaepudin/konvolusi/blob/main/LICENSE")!)
                    Link("CC0 Impulse Responses", destination: URL(string: "https://github.com/xaepudin/konvolusi/blob/main/LICENSE-IRS")!)
                }
                .font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 470)
        .onAppear {
            launchAtLogin = LaunchAtLogin.isEnabled
            DockVisibility.showForWindow()
        }
        .onDisappear {
            DockVisibility.hideAfterWindow()
        }
    }
}

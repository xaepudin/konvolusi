import AppKit
import SwiftUI

/// First-run welcome sheet over the main window. Explains the system audio tap
/// permission clearly before triggering the macOS system dialog.
struct OnboardingView: View {
    var model: AppModel

    @AppStorage(PreferenceKey.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header

            VStack(alignment: .leading, spacing: 14) {
                OnboardingRow(
                    icon: "waveform.badge.mic",
                    title: "Allow System Audio Recording",
                    detail: "When macOS prompts, grant access so Konvolusi can capture audio from other apps."
                )

                Divider()

                OnboardingRow(
                    icon: "speaker.wave.2.fill",
                    title: "Clean Hardware Replacement",
                    detail: "Original audio is muted while active so you hear only the convolved signal. "
                        + "Closing the window keeps Konvolusi running quietly in the menu bar."
                )

                Divider()

                OnboardingRow(
                    icon: "lock.shield.fill",
                    title: "100% Local Processing",
                    detail: "Audio is processed exclusively in memory on your Mac — no network access, "
                        + "no telemetry, and no recordings."
                )
            }
            .studioPanel(padding: 16, cornerRadius: 12)

            HStack(spacing: 10) {
                Button("Privacy Settings…", action: model.openPrivacySettings)
                    .buttonStyle(.bordered)
                    .accessibilityHint("Opens System Settings to Screen & System Audio Recording")

                Spacer()

                Button("Not Now") {
                    closeAndFocusMainWindow()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button("Start Konvolusi") {
                    hasCompletedOnboarding = true
                    model.startIfNeeded()
                    closeAndFocusMainWindow()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 520)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }

    private func closeAndFocusMainWindow() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first {
                $0.identifier?.rawValue.contains("main") == true || $0.title == "Konvolusi"
            }?.makeKeyAndOrderFront(nil)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Welcome to Konvolusi")
                    .font(.title.bold())
                Text("System-wide acoustic convolution for macOS.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct OnboardingRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 28, height: 28)
                .background(
                    Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

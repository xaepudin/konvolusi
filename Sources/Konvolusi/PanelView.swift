import AppKit
import SwiftUI

/// Compact, scannable menu bar popover for instant day-to-day adjustments
/// without opening the full studio window.
struct PanelView: View {
    @Bindable var model: AppModel
    var meters: MeterStore
    var status: StatusStore

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private var favoriteIDs: Set<URL> {
        Set(model.favoriteItems.map(\.url))
    }

    private var nonFavoriteItems: [ImpulseResponseItem] {
        model.items.filter { !favoriteIDs.contains($0.url) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow

            Divider()

            responseSwitcher

            mixSliders

            Divider()

            StereoMeterView(meters: meters, compact: true)

            if let alertText = model.errorMessage ?? model.hintMessage {
                compactAlert(text: alertText, isError: model.errorMessage != nil)
            }

            statusLine

            Divider()

            footerRow
        }
        .padding(14)
        .frame(width: 326)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.uiAppeared() }
        .onDisappear { model.uiDisappeared() }
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(statusTint.opacity(0.14))
                    .frame(width: 30, height: 30)
                Image(nsImage: KonvolusiMark.image(running: status.isRunning, size: 17))
                    .renderingMode(.template)
                    .interpolation(.high)
                    .foregroundStyle(statusTint)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Konvolusi")
                    .font(.headline)
                Text(model.engineStateLabel)
                    .font(.caption2)
                    .foregroundStyle(statusTint)
            }

            Spacer(minLength: 6)

            Button {
                model.toggleBypass()
            } label: {
                Text("Bypass")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(status.isBypassed ? .orange : nil)
            .help("Toggle instant A/B bypass (⌘B)")

            Toggle(
                "Engine Power",
                isOn: Binding(
                    get: { status.isRunning || status.isStarting },
                    set: { enabled in
                        if enabled { model.startIfNeeded() } else { model.toggleRunning() }
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .help(status.isRunning ? "Stop audio processing" : "Start audio processing")
        }
    }

    private var statusTint: Color {
        switch status.engineState {
        case .running:
            return status.isBypassed ? .orange : KonvolusiTheme.meterLow
        case .starting:
            return .yellow
        case .stopped:
            return .secondary
        case .failed:
            return .red
        }
    }

    private var responseSwitcher: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Impulse Response")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if let duration = model.selectedItem?.formattedDuration, !duration.isEmpty {
                    Text(duration)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            if model.isPreparingLibrary {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Generating built-in spaces…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 4) {
                    Button(action: model.selectPreviousIR) {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.items.count < 2)
                    .help("Previous impulse response")
                    .accessibilityLabel("Previous impulse response")

                    Picker("Impulse response", selection: $model.selectedURL) {
                        if !model.favoriteItems.isEmpty {
                            Section("Favorites") {
                                ForEach(model.favoriteItems) { item in
                                    Text("★ \(item.name)").tag(Optional(item.url))
                                }
                            }
                        }
                        ForEach(nonFavoriteItems) { item in
                            Text(item.name).tag(Optional(item.url))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Impulse response")

                    Button(action: model.selectNextIR) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.items.count < 2)
                    .help("Next impulse response")
                    .accessibilityLabel("Next impulse response")
                }
            }
        }
    }

    private var mixSliders: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Mix")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int((model.wet * 100).rounded()))% wet")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(model.bypassed ? .tertiary : .primary)
                }
                Slider(value: $model.wet, in: 0...1)
                    .controlSize(.small)
                    .disabled(model.bypassed)
                    .accessibilityLabel("Mix")
                    .accessibilityValue("\(Int((model.wet * 100).rounded())) percent wet")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Output Gain")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%+.1f dB", model.gainDB))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.primary)
                        .onTapGesture(count: 2) { model.resetGain() }
                        .help("Double-click to reset to 0.0 dB")
                }
                Slider(value: $model.gainDB, in: -24...24)
                    .controlSize(.small)
                    .accessibilityLabel("Output gain")
                    .accessibilityValue(String(format: "%+.1f decibels", model.gainDB))
            }
        }
    }

    private func compactAlert(text: String, isError: Bool) -> some View {
        let tint: Color = isError ? .red : .orange
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(tint)
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Open Privacy Settings…", action: model.openPrivacySettings)
                .controlSize(.mini)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }

    private var statusLine: some View {
        let snap = model.diagnostics
        let text: String
        if status.isRunning {
            let rate = AudioFormatting.formattedSampleRate(snap.sampleRate)
            let latency = String(format: "≈ %.0f ms", snap.latencyMs)
            text = "\(rate) · \(snap.deviceName) · \(latency)"
        } else if status.isStarting {
            text = "Starting audio tap…"
        } else {
            text = "Audio pass-through inactive"
        }

        return HStack(spacing: 6) {
            Text(text)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            if status.isRunning && !snap.isHealthy {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help("Dropouts detected — open Diagnostics in the main window for details.")
            }
        }
    }

    private var footerRow: some View {
        HStack(spacing: 8) {
            Button("Open Window") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.bordered)
            .help("Open the full Konvolusi workspace")

            Button("Settings…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)

            Spacer()

            Button("Quit") {
                model.quit()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Stop audio processing and quit Konvolusi")
        }
        .controlSize(.small)
    }
}

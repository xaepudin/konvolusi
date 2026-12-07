import SwiftUI

/// Live engine telemetry and troubleshooting inspector opened from the status
/// bar or `⌘D`.
struct DiagnosticsSheetView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var copiedReport = false
    @State private var showCLICheck = false

    private var snap: EngineDiagnosticsSnapshot { model.diagnostics }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            metricsGrid

            ringBufferGauge

            if let error = model.errorMessage {
                statusBanner(icon: "xmark.octagon.fill", tint: .red, text: error)
            }
            if let hint = model.hintMessage {
                statusBanner(icon: "exclamationmark.triangle.fill", tint: .orange, text: hint)
            }

            DisclosureGroup("Command-line end-to-end check", isExpanded: $showCLICheck) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Quit Konvolusi first, then run in Terminal to verify live capture and playback:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("open /Applications/Konvolusi.app --args --diagnose 6")
                        .font(.system(.caption, design: .monospaced))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                    Text("Log: \(AppLog.url.path)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
                .padding(.top, 6)
            }
            .font(.subheadline.weight(.medium))

            Divider()

            HStack(spacing: 8) {
                Button("Privacy Settings…", action: model.openPrivacySettings)
                Button("Open Log", action: model.openLog)
                Button("Show in Finder", action: model.revealLogs)
                Spacer()
                Button {
                    model.copyDiagnosticReport()
                    copiedReport = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        copiedReport = false
                    }
                } label: {
                    Label(copiedReport ? "Copied" : "Copy Report",
                          systemImage: copiedReport ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Engine Diagnostics")
                    .font(.title3.weight(.semibold))
                Text("Audio stays on this Mac. Diagnostic reports contain device and timing info only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            MetricTile(title: "Engine", value: model.engineStateLabel)
            MetricTile(title: "Output Device", value: snap.deviceName)
            MetricTile(
                title: "Sample Rate",
                value: model.isRunning ? "\(Int(snap.sampleRate)) Hz" : "—"
            )
            MetricTile(
                title: "Added Latency",
                value: model.isRunning
                    ? String(format: "≈ %.1f ms (block %d)", snap.latencyMs, snap.blockSize)
                    : "—"
            )
            MetricTile(
                title: "Dropouts",
                value: "\(snap.missingFrames) under / \(snap.droppedFrames) over",
                highlight: (snap.missingFrames > 0 || snap.droppedFrames > 0) ? .orange : nil
            )
            MetricTile(
                title: "Clock Drift Trims",
                value: "\(snap.driftDrops)",
                highlight: snap.driftDrops >= 20 ? .orange : nil
            )
        }
    }

    private var ringBufferGauge: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Ring Buffer Occupancy")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(snap.ringFill) / \(snap.ringCapacity) frames (target \(snap.bufferTargetFrames))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let width = geo.size.width
                let targetRatio = snap.ringCapacity > 0
                    ? min(1, Double(snap.bufferTargetFrames) / Double(snap.ringCapacity))
                    : 0
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.accentColor.opacity(0.75))
                        .frame(width: max(0, width * snap.ringFillRatio))
                    if targetRatio > 0 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.55))
                            .frame(width: 1.5, height: 12)
                            .offset(x: width * targetRatio)
                    }
                }
            }
            .frame(height: 8)
        }
        .studioPanel(padding: 12, cornerRadius: 10)
    }

    private func statusBanner(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct MetricTile: View {
    let title: String
    let value: String
    var highlight: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.medium).monospacedDigit())
                .foregroundStyle(highlight ?? .primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioPanel(padding: 10, cornerRadius: 9)
    }
}

import IRSKit
import SwiftUI

/// Hero acoustic display showing the active impulse response's real-time decay
/// envelope, stereo profile, specs, and suggested mix shortcut.
struct ImpulseScopeView: View {
    let item: ImpulseResponseItem?
    let envelope: ImpulseEnvelope?
    let wet: Double
    let isRunning: Bool
    let isBypassed: Bool
    let isFavorite: Bool
    let latencyMs: Double
    let onToggleFavorite: () -> Void
    let onApplySuggestedMix: () -> Void

    private var isProcessingActive: Bool {
        isRunning && !isBypassed
    }

    private var showSuggestedMixAction: Bool {
        guard let suggested = item?.suggestedMix else { return false }
        return abs(suggested - wet) > 0.03
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow

            scopeCanvas
                .frame(height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                )

            footerRow
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [KonvolusiTheme.scopeBackgroundTop, KonvolusiTheme.scopeBackgroundBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
    }

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item?.name ?? "No Impulse Response")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if let item {
                        Text(item.isBuiltIn ? item.category.rawValue : "Imported")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                }

                specsLine
            }

            Spacer(minLength: 12)

            if isBypassed && isRunning {
                Label("Bypassed", systemImage: "arrow.uturn.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.16), in: Capsule())
            }

            if item != nil {
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isFavorite ? KonvolusiTheme.impulseHighlight : .white.opacity(0.55))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
                .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
            }
        }
    }

    private var specsLine: some View {
        HStack(spacing: 12) {
            if let envelope {
                specItem(formatDuration(envelope.duration))
                specItem(envelope.isStereo ? "Stereo" : "Mono")
                specItem(AudioFormatting.formattedSampleRate(envelope.sampleRate))
            } else if let meta = item?.metadata {
                specItem(formatDuration(meta.duration))
                specItem(meta.isStereo ? "Stereo" : "Mono")
                specItem(AudioFormatting.formattedSampleRate(meta.sampleRate))
            }
            if isRunning && latencyMs > 0 {
                specItem(String(format: "≈ %.0f ms latency", latencyMs))
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white.opacity(0.58))
    }

    private func specItem(_ text: String) -> some View {
        Text(text)
    }

    private var scopeCanvas: some View {
        ZStack {
            Color.black.opacity(0.28)

            if let envelope {
                Canvas { context, size in
                    drawGrid(in: &context, size: size, duration: envelope.duration)
                    drawEnvelope(envelope, in: &context, size: size)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Impulse response decay waveform")
                .accessibilityValue(
                    "\(item?.name ?? "Impulse response"), \(formatDuration(envelope.duration)), "
                    + "\(envelope.isStereo ? "stereo" : "mono")"
                )
            } else {
                Text("Select or drop an impulse response file")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize, duration: Double) {
        let midY = size.height / 2

        // Center zero axis
        var axis = Path()
        axis.move(to: CGPoint(x: 0, y: midY))
        axis.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(axis, with: .color(.white.opacity(0.14)), lineWidth: 1)

        // Subtle vertical quarter gridlines
        for fraction in [0.25, 0.5, 0.75] {
            let x = size.width * fraction
            var line = Path()
            line.move(to: CGPoint(x: x, y: 8))
            line.addLine(to: CGPoint(x: x, y: size.height - 8))
            context.stroke(
                line,
                with: .color(.white.opacity(0.06)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 4])
            )
        }

        // Subtle time endpoint label
        let endLabel = Text(formatDuration(duration))
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.35))
        context.draw(endLabel, at: CGPoint(x: size.width - 28, y: size.height - 12))
    }

    private func drawEnvelope(_ envelope: ImpulseEnvelope, in context: inout GraphicsContext, size: CGSize) {
        let count = min(envelope.leftPeaks.count, envelope.rightPeaks.count)
        guard count > 0 else { return }

        let midY = size.height / 2
        let maxHalfHeight = (size.height - 20) / 2
        let step = size.width / CGFloat(count)
        let barWidth = max(1.5, step * 0.62)

        // Scale visual energy gently with wet mix and active state so the scope
        // responds immediately as the user drags Mix or toggles Bypass.
        let activityScale: Double = isProcessingActive ? (0.35 + 0.65 * wet) : 0.35

        let gradient = Gradient(colors: isProcessingActive
            ? [KonvolusiTheme.impulseHighlight, KonvolusiTheme.impulsePrimary, KonvolusiTheme.impulseSecondary]
            : [Color.white.opacity(0.45), Color.white.opacity(0.22)])

        let shading = GraphicsContext.Shading.linearGradient(
            gradient,
            startPoint: CGPoint(x: 0, y: midY),
            endPoint: CGPoint(x: size.width, y: midY)
        )

        var upperPath = Path()
        var lowerPath = Path()

        for index in 0..<count {
            let x = CGFloat(index) * step + (step - barWidth) / 2
            // Gentle perceptual curve (pow 0.55) so quiet reverb tails stay legible.
            let leftMag = pow(Double(envelope.leftPeaks[index]), 0.55) * activityScale
            let rightMag = pow(Double(envelope.rightPeaks[index]), 0.55) * activityScale

            let topHeight = max(1.0, CGFloat(leftMag) * maxHalfHeight)
            let bottomHeight = max(1.0, CGFloat(rightMag) * maxHalfHeight)

            upperPath.addRoundedRect(
                in: CGRect(x: x, y: midY - topHeight, width: barWidth, height: topHeight),
                cornerSize: CGSize(width: barWidth / 2, height: barWidth / 2)
            )
            lowerPath.addRoundedRect(
                in: CGRect(x: x, y: midY, width: barWidth, height: bottomHeight),
                cornerSize: CGSize(width: barWidth / 2, height: barWidth / 2)
            )
        }

        context.fill(upperPath, with: shading)
        context.fill(lowerPath, with: shading, style: FillStyle())
    }

    @ViewBuilder
    private var footerRow: some View {
        HStack(spacing: 12) {
            if let summary = item?.summary {
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(2)
            } else if let item {
                Text(item.filename)
                    .font(.caption.monospaced())
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if showSuggestedMixAction, let suggested = item?.suggestedMix {
                Button {
                    onApplySuggestedMix()
                } label: {
                    Text("Try \(Int((suggested * 100).rounded()))% mix")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(KonvolusiTheme.impulsePrimary)
                .help("Set Mix to the recommended starting blend for this impulse response.")
            }
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        if seconds < 0.01 { return "1 tap" }
        if seconds < 1.0 { return String(format: "%.2f s", seconds) }
        return String(format: "%.2f s", seconds)
    }
}

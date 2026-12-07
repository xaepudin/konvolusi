import SwiftUI

/// Pro stereo L/R RMS & peak-hold level meters with dBFS scale and clip alert.
struct StereoMeterView: View {
    let meters: MeterStore
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 14) {
            if !compact {
                HStack {
                    Text("Levels")
                        .font(.headline)
                    Spacer()
                    if meters.isClipping {
                        Button("CLIP") {
                            meters.clearClip()
                        }
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(KonvolusiTheme.meterHot, in: Capsule())
                        .buttonStyle(.plain)
                        .help("Output clipped above 0 dBFS. Lower Output Gain or click to clear.")
                    } else {
                        Text("dBFS")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            StereoBarPair(
                title: "Input",
                left: meters.inputLeft,
                right: meters.inputRight,
                peakLeft: nil,
                peakRight: nil,
                compact: compact
            )

            StereoBarPair(
                title: "Output",
                left: meters.outputLeft,
                right: meters.outputRight,
                peakLeft: meters.peakLeft,
                peakRight: meters.peakRight,
                compact: compact
            )

            if !compact {
                scaleMarks
            }
        }
    }

    private var scaleMarks: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: 48)
            HStack {
                Text("−60")
                Spacer()
                Text("−36")
                Spacer()
                Text("−18")
                Spacer()
                Text("−6")
                Spacer()
                Text("0")
            }
            .font(.system(size: 9, weight: .medium).monospacedDigit())
            .foregroundStyle(.tertiary)
            Spacer().frame(width: 48)
        }
        .accessibilityHidden(true)
    }
}

private struct StereoBarPair: View {
    let title: String
    let left: Double
    let right: Double
    let peakLeft: Double?
    let peakRight: Double?
    let compact: Bool

    private var maxChannel: Double { max(left, right) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .font(compact ? .caption.weight(.medium) : .subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: compact ? 42 : 46, alignment: .leading)

            VStack(spacing: compact ? 2.5 : 3.5) {
                SingleMeterBar(
                    level: AudioFormatting.normalizedMeter(from: left),
                    peak: peakLeft.map { AudioFormatting.normalizedMeter(from: $0) },
                    height: compact ? 4 : 6
                )
                SingleMeterBar(
                    level: AudioFormatting.normalizedMeter(from: right),
                    peak: peakRight.map { AudioFormatting.normalizedMeter(from: $0) },
                    height: compact ? 4 : 6
                )
            }
            .accessibilityHidden(true)

            Text(AudioFormatting.formattedDB(maxChannel))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: compact ? 38 : 44, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) stereo level")
        .accessibilityValue(
            "Left \(AudioFormatting.formattedDB(left)), Right \(AudioFormatting.formattedDB(right))"
        )
    }
}

private struct SingleMeterBar: View {
    let level: Double
    let peak: Double?
    let height: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(Color.primary.opacity(0.08))

                if level > 0.002 {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: KonvolusiTheme.meterLow, location: 0.0),
                                    .init(color: KonvolusiTheme.meterLow, location: 0.72),
                                    .init(color: KonvolusiTheme.meterMid, location: 0.88),
                                    .init(color: KonvolusiTheme.meterHot, location: 1.0),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: max(height, width * level))
                        }
                }

                if let peak, peak > 0.01 {
                    Rectangle()
                        .fill(peak > 0.94 ? KonvolusiTheme.meterHot : Color.primary.opacity(0.55))
                        .frame(width: 2, height: height)
                        .offset(x: min(width - 2, max(0, width * peak - 1)))
                }
            }
        }
        .frame(height: height)
    }
}

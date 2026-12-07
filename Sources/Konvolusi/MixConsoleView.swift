import SwiftUI

/// Precision signal-shaping console: Wet/Dry mix with quick presets, Output
/// Gain with unity reset, and loudness normalization toggle.
struct MixConsoleView: View {
    @Bindable var model: AppModel

    private let mixPresets: [Double] = [0.25, 0.50, 0.75, 1.0]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Signal Mix")
                .font(.headline)

            mixSection

            Divider()

            gainSection
        }
    }

    private var mixSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Wet / Dry Mix")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(Int((model.wet * 100).rounded()))% wet")
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(model.bypassed ? .secondary : .primary)
            }

            Slider(value: $model.wet, in: 0...1)
                .disabled(model.bypassed)
                .help("Blends the convolved signal with time-aligned dry audio.")
                .accessibilityLabel("Wet dry mix")
                .accessibilityValue("\(Int((model.wet * 100).rounded())) percent wet")

            HStack(spacing: 6) {
                ForEach(mixPresets, id: \.self) { preset in
                    let isActive = abs(model.wet - preset) < 0.015
                    Button("\(Int(preset * 100))%") {
                        model.wet = preset
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(isActive ? .accentColor : nil)
                    .disabled(model.bypassed)
                }
                Spacer()
            }
        }
    }

    private var gainSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Output Gain")
                    .font(.subheadline.weight(.medium))
                Spacer()
                if abs(model.gainDB) >= 0.05 {
                    Button("Reset") {
                        model.resetGain()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .help("Reset output gain to 0.0 dB (⌘0)")
                }
                Text(String(format: "%+.1f dB", model.gainDB))
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .frame(minWidth: 62, alignment: .trailing)
                    .onTapGesture(count: 2) {
                        model.resetGain()
                    }
                    .help("Double-click to reset to 0.0 dB")
            }

            Slider(value: $model.gainDB, in: -24...24)
                .help("Make-up gain applied after convolution, from −24 dB to +24 dB.")
                .accessibilityLabel("Output gain")
                .accessibilityValue(String(format: "%+.1f decibels", model.gainDB))

            HStack {
                Text("−24 dB")
                Spacer()
                Text("0 dB")
                Spacer()
                Text("+24 dB")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
    }
}

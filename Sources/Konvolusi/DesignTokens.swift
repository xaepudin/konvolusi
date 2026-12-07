import SwiftUI

enum KonvolusiTheme {
    /// Warm acoustic impulse amber/coral drawn directly from the app icon's ripple.
    static let impulsePrimary = Color(red: 0.96, green: 0.56, blue: 0.36)
    static let impulseSecondary = Color(red: 0.88, green: 0.34, blue: 0.34)
    static let impulseHighlight = Color(red: 1.00, green: 0.82, blue: 0.64)

    /// Deep acoustic scope surface — always slightly darker than the window so
    /// the impulse waveform reads like an instrument display in both Light and Dark modes.
    static let scopeBackgroundTop = Color(red: 0.085, green: 0.095, blue: 0.135)
    static let scopeBackgroundBottom = Color(red: 0.055, green: 0.090, blue: 0.115)

    /// Studio meter colors.
    static let meterLow = Color(red: 0.22, green: 0.78, blue: 0.48)
    static let meterMid = Color(red: 0.96, green: 0.74, blue: 0.22)
    static let meterHot = Color(red: 0.94, green: 0.30, blue: 0.28)
}

enum AudioFormatting {
    static func decibels(from linear: Double) -> Double? {
        guard linear > 1e-6 else { return nil }
        return max(-60, 20 * log10(linear))
    }

    static func normalizedMeter(from linear: Double) -> Double {
        guard let db = decibels(from: linear) else { return 0 }
        return min(1, max(0, (db + 60) / 60))
    }

    static func formattedDB(_ linear: Double) -> String {
        guard let db = decibels(from: linear) else { return "−∞" }
        return String(format: "%.0f dB", db)
    }

    static func formattedSampleRate(_ rate: Double) -> String {
        guard rate > 0 else { return "—" }
        let khz = rate / 1000
        if abs(khz.rounded() - khz) < 0.01 {
            return String(format: "%.0f kHz", khz)
        }
        return String(format: "%.1f kHz", khz)
    }
}

extension View {
    /// Clean, native-feeling inset panel surface for macOS workspace cards.
    func studioPanel(padding: CGFloat = 16, cornerRadius: CGFloat = 12) -> some View {
        self
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

import Foundation
import IRSKit

enum IRCategory: String, CaseIterable, Identifiable, Hashable {
    case spaces = "Spaces"
    case character = "Character"
    case utility = "Utility"
    case custom = "Imported"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .spaces: return "building.columns"
        case .character: return "radio"
        case .utility: return "slider.horizontal.3"
        case .custom: return "tray.and.arrow.down"
        }
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable, Hashable {
    case all = "All"
    case favorites = "Favorites"
    case spaces = "Spaces"
    case character = "Character"
    case utility = "Utility"
    case custom = "Imported"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .all: return "All"
        case .favorites: return "★"
        case .spaces: return "Spaces"
        case .character: return "Tone"
        case .utility: return "EQ"
        case .custom: return "Custom"
        }
    }
}

struct BuiltInIRProfile {
    let category: IRCategory
    let summary: String
    let suggestedMix: Double
}

enum IRCatalog {
    static let builtInNames: Set<String> = Set(IRSynthesis.builtInLibrary().map(\.name))

    static let profiles: [String: BuiltInIRProfile] = [
        "Large Hall": BuiltInIRProfile(
            category: .spaces,
            summary: "Expansive concert hall with progressive high-frequency damping",
            suggestedMix: 0.45
        ),
        "Cathedral": BuiltInIRProfile(
            category: .spaces,
            summary: "Enormous, slow stone decay with long pre-delay",
            suggestedMix: 0.30
        ),
        "Small Room": BuiltInIRProfile(
            category: .spaces,
            summary: "Natural everyday room ambience with clear direct sound",
            suggestedMix: 0.30
        ),
        "Studio Room": BuiltInIRProfile(
            category: .spaces,
            summary: "Tight, controlled tracking room for daily listening",
            suggestedMix: 0.35
        ),
        "Warm Desk": BuiltInIRProfile(
            category: .spaces,
            summary: "Barely-there near-field space that opens up headphones",
            suggestedMix: 0.25
        ),
        "Plate": BuiltInIRProfile(
            category: .spaces,
            summary: "Dense, bright studio plate reverb with instant onset",
            suggestedMix: 0.40
        ),
        "Stairwell": BuiltInIRProfile(
            category: .spaces,
            summary: "Hard parallel-wall reflections with rhythmic metallic flutter",
            suggestedMix: 0.35
        ),
        "Car Cabin": BuiltInIRProfile(
            category: .character,
            summary: "Close glass comb reflections and warm low-end cabin boom",
            suggestedMix: 0.55
        ),
        "Cassette Tape": BuiltInIRProfile(
            category: .character,
            summary: "Warm bass head bump with gently rolled-off high frequencies",
            suggestedMix: 0.85
        ),
        "Old Radio Speaker": BuiltInIRProfile(
            category: .character,
            summary: "Band-limited 1930s tabletop speaker coloration",
            suggestedMix: 1.0
        ),
        "Telephone": BuiltInIRProfile(
            category: .character,
            summary: "Classic 300 Hz – 3.4 kHz narrowband telephone line",
            suggestedMix: 1.0
        ),
        "Tin Can": BuiltInIRProfile(
            category: .character,
            summary: "Physical modal shell with sparse inharmonic metal resonances",
            suggestedMix: 0.70
        ),
        "Speech Lift": BuiltInIRProfile(
            category: .utility,
            summary: "Cuts low rumble and lifts vocal presence for clear dialogue",
            suggestedMix: 1.0
        ),
        "Night Mode": BuiltInIRProfile(
            category: .utility,
            summary: "Equal-loudness bass and treble lift for quiet late-night listening",
            suggestedMix: 1.0
        ),
        "Identity (control)": BuiltInIRProfile(
            category: .utility,
            summary: "Single-sample transparent impulse for reference A/B checks",
            suggestedMix: 1.0
        ),
    ]

    static func profile(for name: String) -> BuiltInIRProfile? {
        profiles[name]
    }
}

struct ImpulseResponseItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let isBuiltIn: Bool
    let category: IRCategory
    let summary: String?
    let suggestedMix: Double?
    var metadata: IRFileMetadata?

    var id: URL { url }

    var filename: String { url.lastPathComponent }

    var formattedDuration: String {
        guard let duration = metadata?.duration else { return "" }
        if duration < 0.01 { return "1 tap" }
        if duration < 1.0 { return String(format: "%.2f s", duration) }
        return String(format: "%.1f s", duration)
    }

    var channelLabel: String {
        guard let count = metadata?.channelCount else { return "—" }
        return count > 1 ? "Stereo" : "Mono"
    }
}

struct EngineDiagnosticsSnapshot: Equatable {
    var state: AudioEngine.State = .stopped
    var sampleRate: Double = 48_000
    var deviceName: String = "—"
    var captureFormat: String = "—"
    var impulseResponseName: String?
    var impulseResponseError: String?
    var latencyMs: Double = 0
    var blockSize: Int = 0
    var ringFill: Int = 0
    var ringCapacity: Int = AudioEngine.defaultRingCapacity
    var bufferTargetFrames: Int = 0
    var missingFrames: Int = 0
    var droppedFrames: Int = 0
    var driftDrops: Int = 0
    var outputStarted: Bool = false
    var isWaitingForPermission: Bool = false

    var isHealthy: Bool {
        missingFrames == 0 && droppedFrames == 0 && driftDrops < 20
    }

    var ringFillRatio: Double {
        guard ringCapacity > 0 else { return 0 }
        return min(1, max(0, Double(ringFill) / Double(ringCapacity)))
    }
}

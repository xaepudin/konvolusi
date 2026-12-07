import Foundation
import Observation

/// High-rate stereo meter values displayed while a surface is visible.
///
/// Kept isolated from `StatusStore` and `AppModel` so 20 Hz updates only
/// invalidate the meter views themselves — never the `MenuBarExtra` label or
/// sidebar list.
@MainActor
@Observable
final class MeterStore {
    var inputLeft: Double = 0
    var inputRight: Double = 0
    var outputLeft: Double = 0
    var outputRight: Double = 0

    var peakLeft: Double = 0
    var peakRight: Double = 0
    var isClipping = false

    private var clipHoldTicks = 0

    func update(inL: Float, inR: Float, outL: Float, outR: Float, peakL: Float, peakR: Float) {
        let rmsDecay = 0.72
        let peakDecay = 0.90

        inputLeft = max(Double(inL), inputLeft * rmsDecay)
        inputRight = max(Double(inR), inputRight * rmsDecay)
        outputLeft = max(Double(outL), outputLeft * rmsDecay)
        outputRight = max(Double(outR), outputRight * rmsDecay)

        peakLeft = max(Double(peakL), peakLeft * peakDecay)
        peakRight = max(Double(peakR), peakRight * peakDecay)

        if max(peakL, peakR) >= 0.995 {
            isClipping = true
            clipHoldTicks = 40 // ~2 s at 20 Hz
        } else if clipHoldTicks > 0 {
            clipHoldTicks -= 1
            if clipHoldTicks == 0 {
                isClipping = false
            }
        }
    }

    func reset() {
        inputLeft = 0
        inputRight = 0
        outputLeft = 0
        outputRight = 0
        peakLeft = 0
        peakRight = 0
        isClipping = false
        clipHoldTicks = 0
    }

    func clearClip() {
        isClipping = false
        clipHoldTicks = 0
    }
}

/// Rarely-changing engine status observed by the menu bar icon and status pills.
@MainActor
@Observable
final class StatusStore {
    var engineState: AudioEngine.State = .stopped
    var isBypassed = false

    var isRunning: Bool {
        if case .running = engineState { return true }
        return false
    }

    var isStarting: Bool {
        if case .starting = engineState { return true }
        return false
    }
}

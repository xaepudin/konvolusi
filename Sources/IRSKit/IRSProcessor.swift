import Foundation
import Synchronization

/// A ready-to-use stereo convolution pair built from one impulse response.
///
/// Instances are immutable after initialization (except for audio-thread
/// streaming buffers), so once built they can be handed to the audio thread and
/// swapped atomically (`IRSProcessor`).
public final class ConvolverPair: @unchecked Sendable {
    public let left: PartitionedConvolver
    public let right: PartitionedConvolver
    public let blockSize: Int
    public let name: String
    public let isStereo: Bool

    public init(impulseResponse: ImpulseResponse, blockSize: Int = 256) {
        let leftIR = impulseResponse.channels.first ?? []
        let rightIR = impulseResponse.channelCount > 1 ? impulseResponse.channels[1] : leftIR
        self.left = PartitionedConvolver(impulseResponse: leftIR, blockSize: blockSize)
        self.right = PartitionedConvolver(impulseResponse: rightIR, blockSize: blockSize)
        self.blockSize = blockSize
        self.name = impulseResponse.name
        self.isStereo = impulseResponse.channelCount > 1
    }

    public var latency: Int { blockSize }

    public func reset() {
        left.reset()
        right.reset()
    }

    public func process(inputLeft: UnsafePointer<Float>,
                        inputRight: UnsafePointer<Float>,
                        outputLeft: UnsafeMutablePointer<Float>,
                        outputRight: UnsafeMutablePointer<Float>,
                        frameCount: Int) {
        left.process(input: inputLeft, output: outputLeft, frameCount: frameCount)
        right.process(input: inputRight, output: outputRight, frameCount: frameCount)
    }
}

/// Real-time processor: two partitioned convolvers plus smoothed dry/wet,
/// output gain, and bypass. Loading a new impulse response is done from a
/// control thread and published to the audio thread through an atomic pointer
/// swap.
public final class IRSProcessor: @unchecked Sendable {
    /// Upper bound on the partition size. The size actually used is chosen per
    /// impulse response (see `preferredBlockSize`), because the cost per sample
    /// scales as impulseResponseLength / blockSize.
    public let maxBlockSize: Int

    private let pairSlot = Atomic<UInt>(0)          // Owned Unmanaged<ConvolverPair> bit pattern
    private let resetGeneration = Atomic<Int64>(0)  // Incremented on control thread, observed on audio thread
    private let retireLock = NSLock()
    private var retired: [(pair: ConvolverPair, at: Date)] = []
    private static let retireLimit = 4
    private static let retireAge: TimeInterval = 5

    private let wetBits = Atomic<UInt32>(Float(1).bitPattern)
    private let gainBits = Atomic<UInt32>(Float(1).bitPattern)
    private let bypassBits = Atomic<UInt32>(0)

    // Audio-thread-only state (never mutated from control threads while audio runs).
    private var dryLeft: UnsafeMutablePointer<Float>
    private var dryRight: UnsafeMutablePointer<Float>
    private var dryIndex = 0
    private var lastSeenPairBits: UInt = 0
    private var lastSeenResetGeneration: Int64 = 0
    private var hasProcessedAudio = false
    private var smoothedWet: Float = 1
    private var smoothedGain: Float = 1

    /// Per-sample one-pole smoothing coefficient (~4 ms time constant at 48 kHz).
    /// Eliminates zipper noise when dragging sliders without feeling sluggish.
    private static let smoothCoeff: Float = 0.005

    public private(set) var impulseResponseName: String?
    public private(set) var impulseResponseLatency: Int = 0

    public init(maxBlockSize: Int = 1024) {
        self.maxBlockSize = max(8, maxBlockSize)
        // The dry delay line is sized for the largest possible delay and only
        // part of it is used, so switching impulse responses never has to
        // reallocate on the audio thread.
        dryLeft = UnsafeMutablePointer<Float>.allocate(capacity: self.maxBlockSize)
        dryRight = UnsafeMutablePointer<Float>.allocate(capacity: self.maxBlockSize)
        dryLeft.initialize(repeating: 0, count: self.maxBlockSize)
        dryRight.initialize(repeating: 0, count: self.maxBlockSize)
    }

    /// Larger partitions mean fewer frequency-domain multiply-accumulates per
    /// sample, at the cost of added latency. Long, diffuse impulse responses
    /// (halls, cathedrals) already impose far more perceptual delay than the
    /// block itself, so they can afford to pay in latency and save CPU; short
    /// coloration responses stay snappy.
    public static func preferredBlockSize(forFrameCount frames: Int,
                                          sampleRate: Double,
                                          maximum: Int) -> Int {
        let seconds = sampleRate > 0 ? Double(frames) / sampleRate : 0
        let preferred: Int
        if seconds <= 0.55 {
            preferred = 256
        } else if seconds <= 1.7 {
            preferred = 512
        } else {
            preferred = 1024
        }
        return min(preferred, maximum)
    }

    deinit {
        dryLeft.deallocate()
        dryRight.deallocate()
        let bits = pairSlot.exchange(0, ordering: .acquiringAndReleasing)
        if let pointer = UnsafeMutableRawPointer(bitPattern: bits) {
            _ = Unmanaged<ConvolverPair>.fromOpaque(pointer).takeRetainedValue()
        }
        retireLock.withLock {
            retired.removeAll()
        }
    }

    // MARK: - Parameters (control thread writes, audio thread reads)

    /// Wet amount, 0 = fully dry, 1 = fully convolved.
    public var wet: Float {
        get { Float(bitPattern: wetBits.load(ordering: .relaxed)) }
        set { wetBits.store(newValue.clamped(to: 0...1).bitPattern, ordering: .relaxed) }
    }

    /// Linear output gain.
    public var gain: Float {
        get { Float(bitPattern: gainBits.load(ordering: .relaxed)) }
        set { gainBits.store(max(0, newValue).bitPattern, ordering: .relaxed) }
    }

    public var gainDecibels: Float {
        get { gain <= 0 ? -120 : 20 * log10(gain) }
        set { gain = pow(10, newValue / 20) }
    }

    public var isBypassed: Bool {
        get { bypassBits.load(ordering: .relaxed) != 0 }
        set { bypassBits.store(newValue ? 1 : 0, ordering: .relaxed) }
    }

    /// Latency of the active impulse response, in samples (0 when none is loaded).
    public var latency: Int { currentPair()?.latency ?? 0 }

    // MARK: - Impulse response management

    private func currentPair() -> ConvolverPair? {
        let bits = pairSlot.load(ordering: .acquiring)
        guard let pointer = UnsafeMutableRawPointer(bitPattern: bits) else { return nil }
        return Unmanaged<ConvolverPair>.fromOpaque(pointer).takeUnretainedValue()
    }

    /// Publishes a new impulse response to the audio thread. Safe to call while
    /// audio is running; the previous response is kept alive for several seconds
    /// so any in-flight render callback can finish with it.
    public func load(_ impulseResponse: ImpulseResponse) {
        let blockSize = Self.preferredBlockSize(forFrameCount: impulseResponse.frameCount,
                                                sampleRate: impulseResponse.sampleRate,
                                                maximum: maxBlockSize)
        let pair = ConvolverPair(impulseResponse: impulseResponse, blockSize: blockSize)
        let newBits = UInt(bitPattern: Unmanaged.passRetained(pair).toOpaque())
        let oldBits = pairSlot.exchange(newBits, ordering: .acquiringAndReleasing)
        retireOldPair(bits: oldBits)
        impulseResponseName = pair.name
        impulseResponseLatency = pair.latency
    }

    public func unload() {
        let oldBits = pairSlot.exchange(0, ordering: .acquiringAndReleasing)
        retireOldPair(bits: oldBits)
        impulseResponseName = nil
        impulseResponseLatency = 0
    }

    private func retireOldPair(bits: UInt) {
        retireLock.withLock {
            if let pointer = UnsafeMutableRawPointer(bitPattern: bits) {
                // Consume the +1 retain from `passRetained` so the retired array
                // is the sole remaining owner (no leak).
                let old = Unmanaged<ConvolverPair>.fromOpaque(pointer).takeRetainedValue()
                retired.append((old, Date()))
            }
            let cutoff = Date().addingTimeInterval(-Self.retireAge)
            while retired.count > Self.retireLimit, let first = retired.first, first.at < cutoff {
                retired.removeFirst()
            }
        }
    }

    /// Requests a thread-safe reset of streaming history on the next audio
    /// callback (no concurrent mutation of audio-thread buffers).
    public func reset() {
        resetGeneration.wrappingAdd(1, ordering: .releasing)
    }

    // MARK: - Audio thread

    private func resetAudioThreadState(pair: ConvolverPair?, resetConvolver: Bool) {
        if resetConvolver {
            pair?.reset()
        }
        dryLeft.update(repeating: 0, count: maxBlockSize)
        dryRight.update(repeating: 0, count: maxBlockSize)
        dryIndex = 0
        hasProcessedAudio = false
    }

    /// Processes `frameCount` frames. When no impulse response is loaded this is
    /// a gapless, latency-free pass-through (times gain).
    public func process(inputLeft: UnsafePointer<Float>,
                        inputRight: UnsafePointer<Float>,
                        outputLeft: UnsafeMutablePointer<Float>,
                        outputRight: UnsafeMutablePointer<Float>,
                        frameCount: Int) {
        guard frameCount > 0 else { return }

        let pairBits = pairSlot.load(ordering: .acquiring)
        let pair: ConvolverPair? = UnsafeMutableRawPointer(bitPattern: pairBits).map {
            Unmanaged<ConvolverPair>.fromOpaque($0).takeUnretainedValue()
        }
        let gen = resetGeneration.load(ordering: .acquiring)

        // Apply any pending reset or pair swap safely on the audio thread.
        if gen != lastSeenResetGeneration {
            lastSeenResetGeneration = gen
            lastSeenPairBits = pairBits
            resetAudioThreadState(pair: pair, resetConvolver: true)
        } else if pairBits != lastSeenPairBits {
            lastSeenPairBits = pairBits
            // Newly constructed pairs are already cleanly reset; only flush the
            // dry delay line so the new block latency aligns cleanly.
            dryLeft.update(repeating: 0, count: maxBlockSize)
            dryRight.update(repeating: 0, count: maxBlockSize)
            dryIndex = 0
        }

        let targetWet = Float(bitPattern: wetBits.load(ordering: .relaxed))
        let targetGain = Float(bitPattern: gainBits.load(ordering: .relaxed))
        let bypassed = bypassBits.load(ordering: .relaxed) != 0

        if !hasProcessedAudio {
            smoothedWet = targetWet
            smoothedGain = targetGain
            hasProcessedAudio = true
        }

        let coeff = Self.smoothCoeff

        guard let pair, !bypassed else {
            var g = smoothedGain
            if abs(g - targetGain) < 1e-6 {
                g = targetGain
                for frame in 0..<frameCount {
                    outputLeft[frame] = inputLeft[frame] * g
                    outputRight[frame] = inputRight[frame] * g
                }
            } else {
                for frame in 0..<frameCount {
                    g += coeff * (targetGain - g)
                    outputLeft[frame] = inputLeft[frame] * g
                    outputRight[frame] = inputRight[frame] * g
                }
            }
            smoothedGain = g
            smoothedWet = targetWet
            return
        }

        let needWet = targetWet > 0 || smoothedWet > 1e-5
        if needWet {
            pair.process(inputLeft: inputLeft, inputRight: inputRight,
                         outputLeft: outputLeft, outputRight: outputRight,
                         frameCount: frameCount)
        }

        // The dry signal always runs through a delay line matching the block
        // engine's own delay, so sweeping wet/dry never shifts in time.
        let delayLength = max(1, min(pair.latency, maxBlockSize))
        if dryIndex >= delayLength { dryIndex = 0 }

        var w = smoothedWet
        var g = smoothedGain
        let isSteady = abs(w - targetWet) < 1e-6 && abs(g - targetGain) < 1e-6

        if isSteady {
            w = targetWet
            g = targetGain
            let dryAmount = max(0, 1 - w)
            for frame in 0..<frameCount {
                let delayedLeft = dryLeft[dryIndex]
                let delayedRight = dryRight[dryIndex]
                dryLeft[dryIndex] = inputLeft[frame]
                dryRight[dryIndex] = inputRight[frame]
                dryIndex += 1
                if dryIndex >= delayLength { dryIndex = 0 }

                if !needWet {
                    outputLeft[frame] = delayedLeft * g
                    outputRight[frame] = delayedRight * g
                } else if dryAmount > 0 {
                    outputLeft[frame] = (outputLeft[frame] * w + delayedLeft * dryAmount) * g
                    outputRight[frame] = (outputRight[frame] * w + delayedRight * dryAmount) * g
                } else {
                    outputLeft[frame] *= g
                    outputRight[frame] *= g
                }
            }
        } else {
            for frame in 0..<frameCount {
                w += coeff * (targetWet - w)
                g += coeff * (targetGain - g)
                let dryAmount = max(0, 1 - w)
                let delayedLeft = dryLeft[dryIndex]
                let delayedRight = dryRight[dryIndex]
                dryLeft[dryIndex] = inputLeft[frame]
                dryRight[dryIndex] = inputRight[frame]
                dryIndex += 1
                if dryIndex >= delayLength { dryIndex = 0 }

                if !needWet {
                    outputLeft[frame] = delayedLeft * g
                    outputRight[frame] = delayedRight * g
                } else {
                    outputLeft[frame] = (outputLeft[frame] * w + delayedLeft * dryAmount) * g
                    outputRight[frame] = (outputRight[frame] * w + delayedRight * dryAmount) * g
                }
            }
        }

        smoothedWet = w
        smoothedGain = g
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

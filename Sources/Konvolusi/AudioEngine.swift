import Accelerate
import CoreAudio
import Foundation
import IRSKit

/// Wires the four pieces together:
///
///     system audio ──▶ process tap ──▶ ring buffer ──▶ IRS convolver ──▶ output unit
///
/// The tap mutes the original audio at the hardware while it is being read, so
/// what leaves the machine is only the convolved signal.
final class AudioEngine: @unchecked Sendable {
    enum State: Equatable {
        case stopped
        case starting
        case running
        case failed(String)
    }

    static let defaultRingCapacity = 32_768

    let processor = IRSProcessor(maxBlockSize: 1024)

    // Stereo RMS levels & output peak (written on audio threads, polled at 20 Hz when UI visible).
    let inputLevelLeft = AtomicLevel(0)
    let inputLevelRight = AtomicLevel(0)
    let outputLevelLeft = AtomicLevel(0)
    let outputLevelRight = AtomicLevel(0)
    let outputPeakLeft = AtomicLevel(0)
    let outputPeakRight = AtomicLevel(0)

    /// 64-bit counters that never lose precision over long sessions.
    let renderCallbacks = AtomicCounter(0)
    let capturedFrames = AtomicCounter(0)
    let maxTapFrames = AtomicCounter(0)
    let maxRenderFrames = AtomicCounter(0)
    private let ringFillCounter = AtomicCounter(0)
    private let driftDropsCounter = AtomicCounter(0)

    private(set) var state: State = .stopped
    private(set) var sampleRate: Double = 48_000
    private(set) var sourceDescription = "—"
    private(set) var captureFormatDescription = "—"
    private(set) var impulseResponseName: String?
    private(set) var impulseResponseError: String?
    private(set) var impulseResponseEnvelope: ImpulseEnvelope?
    private(set) var outputStarted = false

    var ringFill: Int { Int(ringFillCounter.load()) }
    var ringCapacity: Int { ring?.capacity ?? Self.defaultRingCapacity }
    var driftDrops: Int { Int(driftDropsCounter.load()) }
    var missingFrames: Int { Int(ring?.missingFrames.load() ?? 0) }
    var droppedFrames: Int { Int(ring?.droppedFrames.load() ?? 0) }

    var maxInputLevel: Float { max(inputLevelLeft.load(), inputLevelRight.load()) }
    var maxOutputLevel: Float { max(outputLevelLeft.load(), outputLevelRight.load()) }

    var onStateChange: ((State) -> Void)?
    var onImpulseResponseChange: ((ImpulseEnvelope?, String?, String?) -> Void)?

    private var selectedIR: URL?
    var normalizeImpulseResponse = true {
        didSet {
            guard normalizeImpulseResponse != oldValue else { return }
            reloadImpulseResponse()
        }
    }
    var impulseResponseURL: URL? {
        get { selectedIR }
        set {
            guard selectedIR != newValue else { return }
            selectedIR = newValue
            reloadImpulseResponse()
        }
    }

    private var tap: SystemAudioTap?
    private var capture: TapCapture?
    private var output: OutputUnit?
    private var ring: AudioRingBuffer?

    private let scratchCapacity = 16_384
    private let scratchLeft: UnsafeMutablePointer<Float>
    private let scratchRight: UnsafeMutablePointer<Float>
    private let renderLeft: UnsafeMutablePointer<Float>
    private let renderRight: UnsafeMutablePointer<Float>

    /// Ring occupancy to hold: enough to cover one buffer from each side plus a
    /// little jitter margin, measured from what the devices actually deliver.
    var bufferTargetFrames: Int {
        let tapFrames = Int(maxTapFrames.load())
        let renderFrames = Int(maxRenderFrames.load())
        let base = max(tapFrames, 256)
        let other = renderFrames > 0 ? renderFrames : base
        return base + other
    }

    private var generation = 0
    private var loadGeneration = 0
    private var driftCounter = 0
    private var setupQueue: DispatchQueue?
    private(set) var isWaitingForPermission = false
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var deviceChangeWorkItem: DispatchWorkItem?
    private let loadQueue = DispatchQueue(label: "com.xaepudin.konvolusi.ir-loader", qos: .userInitiated)

    init() {
        scratchLeft = UnsafeMutablePointer<Float>.allocate(capacity: scratchCapacity)
        scratchRight = UnsafeMutablePointer<Float>.allocate(capacity: scratchCapacity)
        renderLeft = UnsafeMutablePointer<Float>.allocate(capacity: scratchCapacity)
        renderRight = UnsafeMutablePointer<Float>.allocate(capacity: scratchCapacity)
        scratchLeft.initialize(repeating: 0, count: scratchCapacity)
        scratchRight.initialize(repeating: 0, count: scratchCapacity)
        renderLeft.initialize(repeating: 0, count: scratchCapacity)
        renderRight.initialize(repeating: 0, count: scratchCapacity)
        installDeviceListener()
    }

    deinit {
        if let deviceListener {
            var address = caAddress(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(CoreAudio.systemObject, &address, DispatchQueue.main, deviceListener)
        }
        stop()
        scratchLeft.deallocate()
        scratchRight.deallocate()
        renderLeft.deallocate()
        renderRight.deallocate()
    }

    // MARK: - Lifecycle

    func start() {
        stop()
        generation += 1
        let token = generation
        let began = Date()
        state = .starting
        isWaitingForPermission = false
        onStateChange?(state)
        AppLog.write("engine starting (token \(token))")

        let queue = DispatchQueue(label: "com.xaepudin.konvolusi.engine-setup.\(token)", qos: .userInitiated)
        setupQueue = queue
        queue.async { [weak self] in
            self?.performSetup(token: token, began: began)
        }
    }

    /// Blocking part of the startup, off the main thread.
    private func performSetup(token: Int, began: Date) {
        do {
            let tap = try SystemAudioTap()
            let rate = tap.sampleRate
            let ring = AudioRingBuffer(capacity: Self.defaultRingCapacity)
            let capture = TapCapture(deviceID: tap.aggregateDeviceID,
                                     format: tap.streamFormat,
                                     ring: ring,
                                     levelLeft: inputLevelLeft,
                                     levelRight: inputLevelRight,
                                     frameCounter: capturedFrames,
                                     maxCallbackFrames: maxTapFrames)
            let output = try OutputUnit(engine: self, sampleRate: rate)
            try capture.start()

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard self.generation == token else {
                    AppLog.write("engine setup for token \(token) discarded")
                    capture.stop()
                    output.stop()
                    tap.destroy()
                    return
                }
                self.tap = tap
                self.ring = ring
                self.capture = capture
                self.output = output
                self.sampleRate = rate
                self.sourceDescription = CoreAudio.deviceName(CoreAudio.defaultOutputDevice())
                self.captureFormatDescription = CoreAudio.describe(tap.streamFormat)
                self.driftDropsCounter.store(0)
                self.driftCounter = 0
                self.processor.reset()
                self.performImpulseResponseLoad(applyToProcessor: true)
                self.startOutputWhenReady(token: token, began: began)
                self.state = .running
                self.onStateChange?(self.state)
                AppLog.write("engine running: \(Int(rate)) Hz, tap \(self.captureFormatDescription), "
                    + "device '\(self.sourceDescription)', buffer target \(self.bufferTargetFrames)")
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.isWaitingForPermission = true
                self.state = .failed(error.localizedDescription)
                self.onStateChange?(self.state)
                AppLog.write("engine failed: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        generation += 1
        deviceChangeWorkItem?.cancel()
        deviceChangeWorkItem = nil
        output?.stop()
        output = nil
        capture?.stop()
        capture = nil
        // Destroying the tap releases the hardware mute.
        tap?.destroy()
        tap = nil
        ring = nil
        outputStarted = false
        isWaitingForPermission = false
        processor.reset()
        inputLevelLeft.store(0)
        inputLevelRight.store(0)
        outputLevelLeft.store(0)
        outputLevelRight.store(0)
        outputPeakLeft.store(0)
        outputPeakRight.store(0)
        capturedFrames.store(0)
        renderCallbacks.store(0)
        maxTapFrames.store(0)
        maxRenderFrames.store(0)
        ringFillCounter.store(0)
        if state != .stopped {
            state = .stopped
            onStateChange?(state)
            AppLog.write("engine stopped")
        }
    }

    func restart() {
        start()
    }

    func toggle() {
        if state == .running { stop() } else { start() }
    }

    private func startOutputWhenReady(token: Int, began: Date, ticks: Int = 0) {
        guard generation == token, let ring, let output else { return }
        let captured = capturedFrames.load()
        let target = bufferTargetFrames
        let ready = captured > 0 && ring.fill >= target
        let startWithSilence = ticks >= 200       // ~2 s
        let tapDelay = Date().timeIntervalSince(began)

        guard ready || startWithSilence else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
                self?.startOutputWhenReady(token: token, began: began, ticks: ticks + 1)
            }
            return
        }

        let excess = ring.fill - target
        if excess > 0 { ring.dropOldest(excess) }

        do {
            try output.start()
            outputStarted = true
            AppLog.write(String(format: "output started after %.2fs (captured %lld frames, tap buffer %lld, "
                                + "trimmed %d frames, fill %d%@)",
                                tapDelay, captured, maxTapFrames.load(), max(0, excess), ring.fill,
                                ready ? "" : ", started with silence while waiting for audio"))
        } catch {
            let message = error.localizedDescription
            AppLog.write("output unit failed to start: \(message)")
            stop()
            state = .failed("Playback could not start: \(message)")
            onStateChange?(state)
        }
    }

    private func installDeviceListener() {
        var address = caAddress(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async { self?.handleDefaultDeviceChange() }
        }
        let status = AudioObjectAddPropertyListenerBlock(CoreAudio.systemObject, &address, DispatchQueue.main, block)
        if status == noErr { deviceListener = block }
    }

    private func handleDefaultDeviceChange() {
        guard state == .running else { return }
        deviceChangeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.state == .running else { return }
            self.start()
        }
        deviceChangeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    // MARK: - Impulse response

    /// Loads, resamples to the running sample rate and publishes the impulse
    /// response. Even when stopped, decodes the waveform envelope so the UI
    /// scope stays responsive while auditioning or browsing offline.
    func reloadImpulseResponse() {
        performImpulseResponseLoad(applyToProcessor: state == .running)
    }

    private func performImpulseResponseLoad(applyToProcessor: Bool) {
        loadGeneration += 1
        let token = loadGeneration
        let url = selectedIR
        let rate = applyToProcessor ? sampleRate : nil
        let normalize = normalizeImpulseResponse

        loadQueue.async { [weak self] in
            guard let self else { return }
            guard let url else {
                if applyToProcessor { self.processor.unload() }
                DispatchQueue.main.async {
                    guard self.loadGeneration == token else { return }
                    self.impulseResponseName = nil
                    self.impulseResponseError = nil
                    self.impulseResponseEnvelope = nil
                    self.onImpulseResponseChange?(nil, nil, nil)
                }
                return
            }
            do {
                let response = try IRFile.load(url: url, targetSampleRate: rate, normalize: normalize)
                let envelope = response.amplitudeEnvelope(bins: 140)
                if applyToProcessor {
                    self.processor.load(response)
                    let block = self.processor.latency
                    let effectiveRate = rate ?? response.sampleRate
                    AppLog.write("loaded impulse response '\(response.name)' "
                        + "\(response.frameCount) taps, \(response.channelCount)ch, "
                        + "\(String(format: "%.2f", response.duration))s at \(Int(effectiveRate)) Hz -> "
                        + "block \(block) (\(String(format: "%.1f", Double(block) / effectiveRate * 1000)) ms), "
                        + "total added latency \(Int(self.totalLatencyMilliseconds)) ms")
                }
                DispatchQueue.main.async {
                    guard self.loadGeneration == token else { return }
                    self.impulseResponseName = response.name
                    self.impulseResponseError = nil
                    self.impulseResponseEnvelope = envelope
                    self.onImpulseResponseChange?(envelope, response.name, nil)
                }
            } catch {
                AppLog.write("impulse response failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    guard self.loadGeneration == token else { return }
                    self.impulseResponseError = error.localizedDescription
                    self.onImpulseResponseChange?(self.impulseResponseEnvelope,
                                                  self.impulseResponseName,
                                                  error.localizedDescription)
                }
            }
        }
    }

    /// Impulse response length + current buffering latency in frames.
    var totalLatencyFrames: Int {
        processor.latency + max(ringFill, bufferTargetFrames)
    }

    var totalLatencyMilliseconds: Double {
        sampleRate > 0 ? Double(totalLatencyFrames) / sampleRate * 1000 : 0
    }

    // MARK: - Audio thread

    /// Called by the output unit on Core Audio's real-time render thread.
    /// Zero allocations, zero locks, zero logging.
    func renderOutput(frameCount: Int, ioData: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let countSoFar = renderCallbacks.add(1)
        let isFirstCallback = countSoFar == 1
        maxRenderFrames.storeMaximum(Int64(frameCount))

        let list = UnsafeMutableAudioBufferListPointer(ioData)
        guard let ring, list.count >= 1, let firstData = list[0].mData else {
            for buffer in list {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            return noErr
        }
        let left = firstData.assumingMemoryBound(to: Float.self)
        let right: UnsafeMutablePointer<Float>
        if list.count >= 2, let secondData = list[1].mData {
            right = secondData.assumingMemoryBound(to: Float.self)
        } else {
            right = left
        }

        if isFirstCallback {
            let excess = ring.fill - bufferTargetFrames
            if excess > 0 {
                ring.dropOldest(excess)
            }
        }

        var offset = 0
        var blockRmsLeft: Float = 0
        var blockRmsRight: Float = 0
        var blockPeakLeft: Float = 0
        var blockPeakRight: Float = 0

        while offset < frameCount {
            let count = min(scratchCapacity, frameCount - offset)
            let received = ring.read(into: scratchLeft, scratchRight, count: count)
            if received < count {
                let missing = count - received
                memset(scratchLeft + received, 0, missing * MemoryLayout<Float>.size)
                memset(scratchRight + received, 0, missing * MemoryLayout<Float>.size)
            }
            processor.process(inputLeft: scratchLeft, inputRight: scratchRight,
                              outputLeft: renderLeft, outputRight: renderRight,
                              frameCount: count)
            memcpy(left + offset, renderLeft, count * MemoryLayout<Float>.size)
            memcpy(right + offset, renderRight, count * MemoryLayout<Float>.size)

            var rmsL: Float = 0
            var rmsR: Float = 0
            var peakL: Float = 0
            var peakR: Float = 0
            vDSP_rmsqv(renderLeft, 1, &rmsL, vDSP_Length(count))
            vDSP_rmsqv(renderRight, 1, &rmsR, vDSP_Length(count))
            vDSP_maxmgv(renderLeft, 1, &peakL, vDSP_Length(count))
            vDSP_maxmgv(renderRight, 1, &peakR, vDSP_Length(count))
            blockRmsLeft = max(blockRmsLeft, rmsL)
            blockRmsRight = max(blockRmsRight, rmsR)
            blockPeakLeft = max(blockPeakLeft, peakL)
            blockPeakRight = max(blockPeakRight, peakR)

            offset += count
        }

        outputLevelLeft.store(blockRmsLeft)
        outputLevelRight.store(blockRmsRight)
        outputPeakLeft.storeMaximum(blockPeakLeft)
        outputPeakRight.storeMaximum(blockPeakRight)

        applyDriftControl(ring: ring)
        return noErr
    }

    private func applyDriftControl(ring: AudioRingBuffer) {
        let fill = ring.fill
        ringFillCounter.store(Int64(fill))
        let target = max(bufferTargetFrames, 256)
        let highWater = target + target / 2
        if fill > highWater {
            driftCounter += 1
            if driftCounter > 4 {
                ring.dropOldest(1)
                driftDropsCounter.add(1)
                driftCounter = 0
            }
        } else {
            driftCounter = 0
        }
    }
}

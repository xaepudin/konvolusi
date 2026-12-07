import AppKit
import Foundation
import IRSKit
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class AppModel {
    private(set) var items: [ImpulseResponseItem] = []

    var selectedURL: URL? {
        didSet {
            guard selectedURL != oldValue else { return }
            engine.impulseResponseURL = selectedURL
            UserDefaults.standard.set(selectedURL?.path, forKey: Keys.selected)
            refreshDiagnostics()
        }
    }

    var wet: Double {
        didSet {
            let clamped = min(1, max(0, wet))
            if clamped != wet { wet = clamped; return }
            engine.processor.wet = Float(wet)
            UserDefaults.standard.set(wet, forKey: Keys.wet)
        }
    }

    var gainDB: Double {
        didSet {
            let clamped = min(24, max(-24, gainDB))
            if clamped != gainDB { gainDB = clamped; return }
            engine.processor.gainDecibels = Float(gainDB)
            UserDefaults.standard.set(gainDB, forKey: Keys.gain)
        }
    }

    var bypassed: Bool {
        didSet {
            engine.processor.isBypassed = bypassed
            status.isBypassed = bypassed
            UserDefaults.standard.set(bypassed, forKey: Keys.bypass)
        }
    }

    var normalize: Bool {
        didSet {
            engine.normalizeImpulseResponse = normalize
            UserDefaults.standard.set(normalize, forKey: Keys.normalize)
        }
    }

    private(set) var favoriteFilenames: Set<String> = []
    private(set) var activeEnvelope: ImpulseEnvelope?
    private(set) var errorMessage: String?
    private(set) var hintMessage: String?
    private(set) var isPreparingLibrary = false
    private(set) var diagnostics = EngineDiagnosticsSnapshot()
    var isDiagnosticsPresented = false

    /// Meter levels live in a separate `@Observable` store so 20 Hz updates
    /// never invalidate unrelated views or the menu bar label.
    let meters = MeterStore()
    let status = StatusStore()

    var isRunning: Bool { status.isRunning }

    @ObservationIgnored let engine = AudioEngine()
    @ObservationIgnored let folderURL: URL

    @ObservationIgnored private var healthTimer: Timer?
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private var visibleSurfaces = 0
    @ObservationIgnored private var silenceHintActive = false
    @ObservationIgnored private var silentTicks = 0
    @ObservationIgnored private var stalledTicks = 0
    @ObservationIgnored private var lastCallbackCount: Int64 = 0
    @ObservationIgnored private var lastCapturedFrames: Int64 = 0
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var metadataCache: [URL: IRFileMetadata] = [:]
    @ObservationIgnored private let metadataQueue = DispatchQueue(label: "com.xaepudin.konvolusi.metadata", qos: .utility)
    private static var instanceCount = 0

    private enum Keys {
        static let selected = "SelectedIR"
        static let wet = "Wet"
        static let gain = "GainDB"
        static let bypass = "Bypassed"
        static let normalize = "Normalize"
        static let favorites = "FavoriteIRs"
    }

    init() {
        Self.instanceCount += 1
        AppLog.write("AppModel #\(Self.instanceCount) init (bundle \(Bundle.main.bundleIdentifier ?? "-"))")

        let defaults = UserDefaults.standard
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        folderURL = base.appendingPathComponent("Konvolusi/Impulse Responses")

        wet = defaults.object(forKey: Keys.wet) as? Double ?? 1.0
        gainDB = defaults.object(forKey: Keys.gain) as? Double ?? 0.0
        bypassed = defaults.bool(forKey: Keys.bypass)
        normalize = defaults.object(forKey: Keys.normalize) as? Bool ?? true
        favoriteFilenames = Set(defaults.stringArray(forKey: Keys.favorites) ?? [])

        status.isBypassed = bypassed

        if let path = defaults.string(forKey: Keys.selected) {
            selectedURL = URL(fileURLWithPath: path)
        }
    }

    // MARK: - Computed selections

    var selectedItem: ImpulseResponseItem? {
        guard let selectedURL else { return nil }
        return items.first { $0.url == selectedURL }
    }

    var favoriteItems: [ImpulseResponseItem] {
        items.filter { favoriteFilenames.contains($0.filename) }
    }

    func isFavorite(_ item: ImpulseResponseItem) -> Bool {
        favoriteFilenames.contains(item.filename)
    }

    func toggleFavorite(_ item: ImpulseResponseItem) {
        if favoriteFilenames.contains(item.filename) {
            favoriteFilenames.remove(item.filename)
        } else {
            favoriteFilenames.insert(item.filename)
        }
        UserDefaults.standard.set(Array(favoriteFilenames).sorted(), forKey: Keys.favorites)
    }

    func canRemove(_ item: ImpulseResponseItem) -> Bool {
        guard !item.isBuiltIn,
              item.url.deletingLastPathComponent().standardizedFileURL == folderURL.standardizedFileURL else {
            return false
        }
        return true
    }

    var canRemoveSelected: Bool {
        guard let selectedItem else { return false }
        return canRemove(selectedItem)
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        AppLog.write("AppModel.start()")

        engine.processor.wet = Float(wet)
        engine.processor.gainDecibels = Float(gainDB)
        engine.processor.isBypassed = bypassed
        engine.normalizeImpulseResponse = normalize

        engine.onStateChange = { [weak self] state in
            DispatchQueue.main.async { self?.apply(state) }
        }
        engine.onImpulseResponseChange = { [weak self] envelope, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.activeEnvelope = envelope
                if let error {
                    self.errorMessage = error
                } else if self.engine.state == .running || self.engine.state == .stopped {
                    // Clear prior IR-decode errors once a valid IR loads.
                    self.errorMessage = nil
                }
                self.refreshDiagnostics()
            }
        }

        prepareLibrary()
        startHealthTimer()
    }

    // MARK: - Library

    private func prepareLibrary() {
        refreshList()
        if !items.isEmpty {
            selectFallbackIfNeeded()
            startIfReady()
            return
        }

        isPreparingLibrary = true
        let target = folderURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                try IRSynthesis.writeDemoFiles(to: target)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPreparingLibrary = false
                    self.refreshList()
                    self.selectFallbackIfNeeded()
                    self.startIfReady()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPreparingLibrary = false
                    self.errorMessage = "Could not create the built-in impulse responses: \(error.localizedDescription)"
                }
            }
        }
    }

    func restoreBuiltInResponses() {
        isPreparingLibrary = true
        let target = folderURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                for response in IRSynthesis.builtInLibrary() {
                    let url = target.appendingPathComponent("\(response.name).irs")
                    if !FileManager.default.fileExists(atPath: url.path) {
                        try IRFile.write(response, to: url)
                    }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPreparingLibrary = false
                    self.errorMessage = nil
                    self.refreshLibrary()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPreparingLibrary = false
                    self.errorMessage = "Could not restore built-in responses: \(error.localizedDescription)"
                }
            }
        }
    }

    private func startIfReady() {
        guard UserDefaults.standard.bool(forKey: PreferenceKey.hasCompletedOnboarding) else { return }
        startIfNeeded()
    }

    func refreshList() {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []

        let urls = contents
            .filter { IRFile.isImpulseResponse($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        items = urls.map { url in
            let name = url.deletingPathExtension().lastPathComponent
            let builtIn = IRCatalog.builtInNames.contains(name)
            let profile = IRCatalog.profile(for: name)
            return ImpulseResponseItem(
                url: url,
                name: name,
                isBuiltIn: builtIn,
                category: profile?.category ?? .custom,
                summary: profile?.summary,
                suggestedMix: profile?.suggestedMix,
                metadata: metadataCache[url]
            )
        }

        let uncached = urls.filter { metadataCache[$0] == nil }
        if !uncached.isEmpty {
            loadMetadataInBackground(for: uncached)
        }

        refreshDiagnostics()
    }

    private func loadMetadataInBackground(for urls: [URL]) {
        metadataQueue.async { [weak self] in
            var loaded: [URL: IRFileMetadata] = [:]
            for url in urls {
                if let meta = IRFile.inspectMetadata(url: url) {
                    loaded[url] = meta
                }
            }
            guard !loaded.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for (url, meta) in loaded {
                    self.metadataCache[url] = meta
                }
                self.items = self.items.map { item in
                    var updated = item
                    if let meta = self.metadataCache[item.url] {
                        updated.metadata = meta
                    }
                    return updated
                }
            }
        }
    }

    func refreshLibrary() {
        refreshList()
        selectFallbackIfNeeded()
    }

    private func selectFallbackIfNeeded() {
        if let selected = selectedURL,
           items.contains(where: { $0.url == selected }) {
            if engine.impulseResponseURL != selected {
                engine.impulseResponseURL = selected
            } else if activeEnvelope == nil {
                engine.reloadImpulseResponse()
            }
            return
        }
        let preferred = items.first { $0.name == "Large Hall" } ?? items.first
        selectedURL = preferred?.url
        engine.impulseResponseURL = preferred?.url
    }

    // MARK: - Selection navigation & Mix helpers

    func selectPreviousIR() {
        guard !items.isEmpty else { return }
        guard let selectedURL, let index = items.firstIndex(where: { $0.url == selectedURL }) else {
            self.selectedURL = items.first?.url
            return
        }
        let prev = (index - 1 + items.count) % items.count
        self.selectedURL = items[prev].url
    }

    func selectNextIR() {
        guard !items.isEmpty else { return }
        guard let selectedURL, let index = items.firstIndex(where: { $0.url == selectedURL }) else {
            self.selectedURL = items.first?.url
            return
        }
        let next = (index + 1) % items.count
        self.selectedURL = items[next].url
    }

    func resetGain() {
        gainDB = 0
    }

    func applySuggestedMix() {
        guard let suggested = selectedItem?.suggestedMix else { return }
        wet = suggested
    }

    // MARK: - File Import & Removal

    func addImpulseResponseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Add Impulse Responses"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowsOtherFileTypes = true
        panel.allowedContentTypes = Self.allowedAudioTypes
        panel.message = "Choose .irs, WAV, AIFF, CAF, FLAC, or M4A files. "
            + "They will be copied into Konvolusi's library."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importImpulseResponseFiles(from: panel.urls)
    }

    @discardableResult
    func importImpulseResponseFiles(from urls: [URL]) -> Bool {
        let valid = urls.filter { IRFile.isImpulseResponse($0) }
        guard !valid.isEmpty else {
            errorMessage = "Only .irs, WAV, AIFF, CAF, FLAC, and M4A files can be imported."
            return false
        }

        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            var added: [URL] = []
            for source in valid {
                if source.deletingLastPathComponent().standardizedFileURL == folderURL.standardizedFileURL {
                    added.append(source)
                } else {
                    let destination = uniqueDestination(for: source)
                    try FileManager.default.copyItem(at: source, to: destination)
                    added.append(destination)
                }
            }
            errorMessage = nil
            refreshLibrary()
            if let first = added.first {
                selectedURL = first
                startIfNeeded()
            }
            return true
        } catch {
            errorMessage = "Could not import impulse response: \(error.localizedDescription)"
            return false
        }
    }

    func removeSelectedImpulseResponse() {
        guard let selectedItem else { return }
        removeImpulseResponse(selectedItem)
    }

    func removeImpulseResponse(_ item: ImpulseResponseItem) {
        guard canRemove(item) else { return }
        let wasSelected = (item.url == selectedURL)
        do {
            try FileManager.default.removeItem(at: item.url)
        } catch {
            errorMessage = "Could not remove \(item.name): \(error.localizedDescription)"
            return
        }
        metadataCache.removeValue(forKey: item.url)
        favoriteFilenames.remove(item.filename)
        UserDefaults.standard.set(Array(favoriteFilenames).sorted(), forKey: Keys.favorites)
        if wasSelected {
            selectedURL = nil
        }
        errorMessage = nil
        refreshLibrary()
        if wasSelected {
            selectFallbackIfNeeded()
        }
    }

    private func uniqueDestination(for source: URL) -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension.isEmpty ? "irs" : source.pathExtension
        var destination = folderURL.appendingPathComponent("\(base).\(ext)")
        var index = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            index += 1
            destination = folderURL.appendingPathComponent("\(base) \(index).\(ext)")
        }
        return destination
    }

    private static var allowedAudioTypes: [UTType] {
        var types: [UTType] = [.audio, .wav, .aiff]
        for ext in ["irs", "caf", "flac", "m4a"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    // MARK: - System actions

    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    func revealLibraryFolder() {
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folderURL])
    }

    func revealInFinder(_ item: ImpulseResponseItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func revealLogs() {
        let directory = AppLog.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([AppLog.url])
    }

    func openLog() {
        try? FileManager.default.createDirectory(at: AppLog.url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        NSWorkspace.shared.open(AppLog.url)
    }

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
    }

    var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "4"
    }

    func copyDiagnosticReport() {
        var lines = [
            "Konvolusi \(appVersion) (\(appBuild))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Engine: \(engineStateLabel)",
            "Device: \(diagnostics.deviceName)",
            "Sample rate: \(Int(diagnostics.sampleRate)) Hz",
            "Capture format: \(diagnostics.captureFormat)",
            "Library: \(folderURL.path)",
        ]
        if let selectedURL {
            lines.append("Selected IR: \(selectedURL.lastPathComponent)")
        }
        lines.append("Mix: \(Int((wet * 100).rounded()))% wet, Gain: \(String(format: "%+.1f", gainDB)) dB, "
            + "Bypass: \(bypassed ? "on" : "off"), Normalize: \(normalize ? "on" : "off")")
        lines.append(String(format: "Added latency: %.1f ms (block %d, buffer %d / target %d frames)",
                            diagnostics.latencyMs, diagnostics.blockSize,
                            diagnostics.ringFill, diagnostics.bufferTargetFrames))
        lines.append("Dropouts: \(diagnostics.missingFrames) under, \(diagnostics.droppedFrames) over, "
            + "drift trims: \(diagnostics.driftDrops)")
        if let errorMessage {
            lines.append("")
            lines.append("Error: \(errorMessage)")
        }
        if let hintMessage {
            lines.append("Hint: \(hintMessage)")
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
    }

    var engineStateLabel: String {
        switch status.engineState {
        case .running:
            return bypassed ? "Bypassed" : "Active"
        case .starting:
            return "Starting…"
        case .stopped:
            return "Stopped"
        case .failed:
            return "Attention"
        }
    }

    // MARK: - Engine control

    func startIfNeeded() {
        guard !isRunning && !status.isStarting else { return }
        engine.start()
    }

    func toggleRunning() {
        if isRunning || status.isStarting {
            engine.stop()
        } else {
            engine.start()
        }
    }

    func toggleBypass() {
        bypassed.toggle()
    }

    func quit() {
        engine.stop()
        NSApplication.shared.terminate(nil)
    }

    private func apply(_ state: AudioEngine.State) {
        status.engineState = state
        switch state {
        case .stopped:
            meters.reset()
            hintMessage = nil
        case .starting:
            errorMessage = nil
        case .running:
            errorMessage = nil
            hintMessage = nil
        case .failed(let message):
            meters.reset()
            errorMessage = message
            if engine.isWaitingForPermission {
                hintMessage = "Allow Konvolusi in System Settings › Privacy & Security › "
                    + "Screen & System Audio Recording, then press Start."
            }
        }
        refreshDiagnostics()
    }

    // MARK: - Meters and health watchdog

    func uiAppeared() {
        visibleSurfaces += 1
        guard visibleSurfaces == 1 else { return }
        refreshList()
        selectFallbackIfNeeded()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.meterTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
        healthTick()
    }

    func uiDisappeared() {
        visibleSurfaces = max(0, visibleSurfaces - 1)
        guard visibleSurfaces == 0 else { return }
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func startHealthTimer() {
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.healthTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer
    }

    private func meterTick() {
        guard isRunning else {
            meters.reset()
            return
        }
        let inL = engine.inputLevelLeft.load()
        let inR = engine.inputLevelRight.load()
        let outL = engine.outputLevelLeft.load()
        let outR = engine.outputLevelRight.load()
        let peakL = engine.outputPeakLeft.load()
        let peakR = engine.outputPeakRight.load()
        engine.outputPeakLeft.store(0)
        engine.outputPeakRight.store(0)
        meters.update(inL: inL, inR: inR, outL: outL, outR: outR, peakL: peakL, peakR: peakR)
    }

    private func healthTick() {
        checkOutputWatchdog()
        guard visibleSurfaces > 0 else { return }

        let input = engine.maxInputLevel
        if isRunning && engine.outputStarted && engine.capturedFrames.load() > 0 && input < 1e-7 {
            silentTicks += 1
            if silentTicks > 5 {
                silenceHintActive = true
                if hintMessage == nil {
                    hintMessage = "No audio signal is reaching the tap. Check System Settings › Privacy & Security › "
                        + "Screen & System Audio Recording, then restart Konvolusi."
                }
            }
        } else {
            silentTicks = 0
            if silenceHintActive {
                silenceHintActive = false
                hintMessage = nil
            }
        }
        refreshDiagnostics()
    }

    /// 1 Hz watchdog: if audio keeps arriving from the tap while output render
    /// callbacks freeze for 6 seconds, restart the engine so system audio is
    /// never left silently muted.
    private func checkOutputWatchdog() {
        guard isRunning else {
            lastCallbackCount = engine.renderCallbacks.load()
            lastCapturedFrames = engine.capturedFrames.load()
            stalledTicks = 0
            return
        }
        let callbacks = engine.renderCallbacks.load()
        let captured = engine.capturedFrames.load()
        if callbacks == lastCallbackCount && captured != lastCapturedFrames {
            stalledTicks += 1
            if stalledTicks >= 6 {
                AppLog.write("watchdog: audio arriving but no render callbacks for 6s; restarting")
                stalledTicks = 0
                engine.restart()
            }
        } else {
            stalledTicks = 0
        }
        lastCallbackCount = callbacks
        lastCapturedFrames = captured
    }

    private func refreshDiagnostics() {
        diagnostics = EngineDiagnosticsSnapshot(
            state: engine.state,
            sampleRate: engine.sampleRate,
            deviceName: engine.sourceDescription,
            captureFormat: engine.captureFormatDescription,
            impulseResponseName: engine.impulseResponseName,
            impulseResponseError: engine.impulseResponseError,
            latencyMs: engine.totalLatencyMilliseconds,
            blockSize: engine.processor.latency,
            ringFill: engine.ringFill,
            ringCapacity: engine.ringCapacity,
            bufferTargetFrames: engine.bufferTargetFrames,
            missingFrames: engine.missingFrames,
            droppedFrames: engine.droppedFrames,
            driftDrops: engine.driftDrops,
            outputStarted: engine.outputStarted,
            isWaitingForPermission: engine.isWaitingForPermission
        )
    }
}

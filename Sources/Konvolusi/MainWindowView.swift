import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Unified macOS studio window: searchable IR library sidebar on the left,
/// live acoustic impulse scope + precision mix console + stereo meters on the
/// right, unified toolbar, drag-and-drop import, and live engine status bar.
struct MainWindowView: View {
    @Bindable var model: AppModel
    var meters: MeterStore
    var status: StatusStore
    var suppressWelcome = false

    @AppStorage(PreferenceKey.hasCompletedOnboarding) private var hasCompletedOnboarding = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var searchText = ""
    @State private var activeFilter: LibraryFilter = .all
    @State private var showWelcome = false
    @State private var isSurfaceVisible = false
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            LibrarySidebarView(
                model: model,
                searchText: $searchText,
                activeFilter: $activeFilter
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        alertBanner

                        ImpulseScopeView(
                            item: model.selectedItem,
                            envelope: model.activeEnvelope,
                            wet: model.wet,
                            isRunning: status.isRunning,
                            isBypassed: status.isBypassed,
                            isFavorite: model.selectedItem.map { model.isFavorite($0) } ?? false,
                            latencyMs: model.diagnostics.latencyMs,
                            onToggleFavorite: {
                                if let item = model.selectedItem {
                                    model.toggleFavorite(item)
                                }
                            },
                            onApplySuggestedMix: model.applySuggestedMix
                        )

                        studioDeck
                    }
                    .padding(20)
                    .frame(maxWidth: 920)
                    .frame(maxWidth: .infinity)
                }

                Divider()

                bottomStatusBar
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .navigationSplitViewStyle(.balanced)
        .searchable(text: $searchText, placement: .sidebar, prompt: "Filter impulse responses")
        .toolbar {
            toolbarContent
        }
        .frame(minWidth: 820, minHeight: 560)
        .overlay {
            if isDropTargeted {
                dropOverlay
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
        .onAppear {
            if !isSurfaceVisible {
                isSurfaceVisible = true
                DockVisibility.showForWindow()
                model.uiAppeared()
            }
            NSApp.activate(ignoringOtherApps: true)
            if !suppressWelcome && !hasCompletedOnboarding {
                showWelcome = true
            }
        }
        .onChange(of: hasCompletedOnboarding) { _, completed in
            if completed {
                focusMainWindow()
            } else if !suppressWelcome {
                showWelcome = true
            }
        }
        .onChange(of: showWelcome) { _, showing in
            if !showing { focusMainWindow() }
        }
        .onDisappear {
            markSurfaceHidden()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            guard isSurfaceVisible,
                  let window = notification.object as? NSWindow,
                  window.identifier?.rawValue.contains("main") == true || window.title == "Konvolusi" else {
                return
            }
            markSurfaceHidden()
        }
        .sheet(isPresented: $showWelcome) {
            OnboardingView(model: model)
        }
        .sheet(isPresented: $model.isDiagnosticsPresented) {
            DiagnosticsSheetView(model: model)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.toggleBypass()
            } label: {
                Label(status.isBypassed ? "Bypassed" : "Bypass", systemImage: "arrow.uturn.forward")
            }
            .tint(status.isBypassed ? .orange : nil)
            .help("Toggle instant A/B bypass without unloading the impulse response (⌘B)")

            Button {
                model.toggleRunning()
            } label: {
                Label(
                    status.isRunning ? "Stop" : (status.isStarting ? "Starting…" : "Start"),
                    systemImage: status.isRunning ? "stop.fill" : "play.fill"
                )
            }
            .tint(status.isRunning ? .red : .accentColor)
            .help(status.isRunning
                ? "Stop audio processing and restore normal system output (⌘↩)"
                : "Start real-time system audio convolution (⌘↩)")

            Button(action: model.addImpulseResponseFiles) {
                Label("Add IR", systemImage: "plus")
            }
            .help("Import .irs, WAV, AIFF, CAF, FLAC, or M4A files into your library (⌘I)")
        }
    }

    private var studioDeck: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                MixConsoleView(model: model)
                    .studioPanel(padding: 16)
                    .frame(maxWidth: .infinity)

                VStack(spacing: 14) {
                    StereoMeterView(meters: meters)
                        .studioPanel(padding: 16)

                    processingOptionsCard
                }
                .frame(width: 288)
            }

            VStack(spacing: 14) {
                MixConsoleView(model: model)
                    .studioPanel(padding: 16)
                StereoMeterView(meters: meters)
                    .studioPanel(padding: 16)
                processingOptionsCard
            }
        }
    }

    private var processingOptionsCard: some View {
        Toggle(isOn: $model.normalize) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Normalize loudness")
                    .font(.subheadline.weight(.medium))
                Text("Match level across responses")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioPanel(padding: 14)
        .help("Scales each impulse response by its total energy so switching spaces does not jump in volume.")
    }

    @ViewBuilder
    private var alertBanner: some View {
        if let error = model.errorMessage ?? model.hintMessage {
            let isError = model.errorMessage != nil
            let tint: Color = isError ? .red : .orange
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: isError ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(isError ? "Audio Engine Needs Attention" : "Check System Audio Permission")
                        .font(.subheadline.weight(.semibold))
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button("Privacy Settings…", action: model.openPrivacySettings)
                    .controlSize(.small)
                if !status.isRunning {
                    Button("Retry", action: model.toggleRunning)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
            .padding(14)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tint.opacity(0.25), lineWidth: 1)
            )
        }
    }

    private var bottomStatusBar: some View {
        let snap = model.diagnostics
        return HStack(spacing: 10) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)

            Text(statusSummaryText(snap))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 12)

            if status.isRunning && !snap.isHealthy {
                Label("Dropouts detected", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
            }

            Button {
                model.isDiagnosticsPresented = true
            } label: {
                Label("Diagnostics", systemImage: "waveform.path.ecg")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Inspect live buffer health, latency, and logs (⌘D)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.bar)
    }

    private var statusDotColor: Color {
        switch status.engineState {
        case .running:
            return status.isBypassed ? .orange : KonvolusiTheme.meterLow
        case .starting:
            return .yellow
        case .stopped:
            return .secondary
        case .failed:
            return .red
        }
    }

    private func statusSummaryText(_ snap: EngineDiagnosticsSnapshot) -> String {
        switch status.engineState {
        case .running:
            let rate = AudioFormatting.formattedSampleRate(snap.sampleRate)
            let latency = String(format: "≈ %.0f ms", snap.latencyMs)
            let statePrefix = status.isBypassed ? "Bypassed" : "Active"
            return "\(statePrefix) · \(rate) · \(snap.deviceName) · \(latency)"
        case .starting:
            return "Starting audio tap…"
        case .stopped:
            return "Engine stopped — press Start or ⌘↩ to process system audio"
        case .failed:
            return snap.isWaitingForPermission
                ? "Waiting for System Audio Recording permission"
                : "Audio engine stopped with error"
        }
    }

    private var dropOverlay: some View {
        ZStack {
            Color.accentColor.opacity(0.12)
            VStack(spacing: 10) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(.tint)
                Text("Drop to Import Impulse Responses")
                    .font(.headline)
                Text(".irs, WAV, AIFF, CAF, FLAC, or M4A")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            )
        }
        .ignoresSafeArea()
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.withLock { urls.append(url) }
                } else if let url = item as? URL {
                    lock.withLock { urls.append(url) }
                }
            }
        }

        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            model.importImpulseResponseFiles(from: urls)
        }
        return !providers.isEmpty
    }

    private func markSurfaceHidden() {
        guard isSurfaceVisible else { return }
        isSurfaceVisible = false
        DockVisibility.hideAfterWindow()
        model.uiDisappeared()
    }

    private func focusMainWindow() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first {
                $0.identifier?.rawValue.contains("main") == true || $0.title == "Konvolusi"
            }?.makeKeyAndOrderFront(nil)
        }
    }
}

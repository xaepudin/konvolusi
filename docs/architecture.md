# Architecture

Konvolusi captures system audio from every other macOS process, runs it through a real-time partitioned FFT convolver, and plays the wet/dry result through the default output device.

```
┌────────────────────┐     ┌──────────────┐     ┌──────────────────┐     ┌──────────────┐
│ other applications │────▶│ process tap  │────▶│ lock-free ring   │────▶│ IRSProcessor │
│ (system audio)     │     │ (Core Audio) │     │ (SPSC stereo)    │     │ (FFT conv.)  │
└────────────────────┘     └──────────────┘     └──────────────────┘     └──────┬───────┘
                                                                                │
                                                       default output unit ◀────┘
                                                       (AUHAL)
```

The Core Audio process tap is configured with `CATapMuteBehavior.mutedWhenTapped`. While Konvolusi reads the tap, macOS mutes the original hardware path so listeners hear only the convolved signal. Stopping the engine or quitting destroys the tap and immediately restores normal system audio.

## Module Layout

### `Sources/IRSKit/` (Platform-independent DSP & File I/O)
| File | Responsibility |
| --- | --- |
| `ImpulseResponse.swift` | Planar float audio buffer, L2 energy normalization, RBJ biquad filters, deterministic PRNG, `ImpulseEnvelope` peak extraction, `IRFileMetadata` |
| `IRFile.swift` | Fast header metadata inspection, AVFoundation audio decoding (`.irs`/WAV/AIFF/CAF/FLAC/M4A), `AVAudioConverter` resampling, WAV/IRS writing |
| `IRSynthesis.swift` | Deterministic generators for the 15 built-in impulse responses |
| `PartitionedConvolver.swift` | Uniform-partitioned overlap-save FFT convolver using `Accelerate/vDSP` with a digital-silence fast path |
| `IRSProcessor.swift` | Stereo `ConvolverPair` management, lock-free atomic hot-swap with safe retirement, audio-thread reset sync, smoothed Wet/Dry mix, output gain, and latency-free bypass |
| `RingBuffer.swift` | Lock-free SPSC stereo ring buffer (`memcpy`-backed), `AtomicLevel`, and 64-bit `AtomicCounter` |

### `Sources/Konvolusi/` (macOS App & Core Audio Host)
| File | Responsibility |
| --- | --- |
| `SystemAudioTap.swift` | Global stereo process tap excluding Konvolusi's own PID, wrapped in a private Core Audio aggregate device |
| `TapCapture.swift` | Real-time IOProc converting tap buffers to planar float32, pushing to `AudioRingBuffer`, and measuring stereo L/R input RMS |
| `OutputUnit.swift` | AUHAL default output unit matching the tap's sample rate |
| `AudioEngine.swift` | Startup/teardown sequencing, device-change debouncing, ring drift control, stereo output RMS/peak metering, background IR decoding |
| `AppModel.swift` | `@MainActor @Observable` coordinator for library state, Favorites, drag-and-drop/panel import, `UserDefaults` persistence, 20 Hz UI metering, and 1 Hz stall watchdog |
| `Stores.swift` | Isolated `@MainActor @Observable` `MeterStore` (stereo L/R RMS, peak-hold, clip flag) and `StatusStore` (engine state, bypass) |
| `IRCatalog.swift` | Categories (`Spaces`, `Tone`, `EQ`, `Custom`), built-in profiles/descriptions/suggested mix values, and `EngineDiagnosticsSnapshot` |
| `MainWindowView.swift` | Unified `NavigationSplitView` studio workspace, unified toolbar, drag-and-drop import, bottom status strip |
| `LibrarySidebarView.swift` | Searchable, categorized IR sidebar with filter chips, Favorites pinning, hover star toggle, and context menus |
| `ImpulseScopeView.swift` | Hero `Canvas` acoustic decay visualizer for the active impulse response |
| `MixConsoleView.swift` | Wet/Dry mix presets, Output Gain slider with `0 dB` reset |
| `StereoMeterView.swift` | Dual-channel L/R RMS + peak-hold meters with dBFS ticks and clip indicator |
| `PanelView.swift` | Compact 326 pt `MenuBarExtra` popover for fast day-to-day adjustments |
| `DiagnosticsSheetView.swift` | Live engine health inspector (`⌘D`) with ring occupancy gauge, logs, and support report copy |
| `SettingsView.swift` | Native macOS `Settings` scene (`⌘,`) with Launch at Login, library controls, permissions, and About links |
| `OnboardingView.swift` | Permission-first welcome sheet over the main window |
| `LaunchAtLogin.swift` | `SMAppService.mainApp` wrapper with graceful fallback when unbundled |
| `AppLog.swift` | Serial-queue file logger (`~/Library/Logs/Konvolusi/app.log`) with 2 MB rotation |
| `Diagnostics.swift` | `--diagnose [seconds]` live end-to-end verification command |

## Threading & Real-Time Rules

| Thread / Queue | Runs | Real-time? |
| --- | --- | --- |
| Main actor | SwiftUI views, `AppModel`, `MeterStore`, `StatusStore`, timers | No |
| Core Audio IO thread | `TapCapture.receive` | **Yes** |
| Core Audio render thread | `AudioEngine.renderOutput` → `IRSProcessor.process` | **Yes** |
| `com.xaepudin.konvolusi.engine-setup.*` | Tap/aggregate/output creation (may block on macOS permission prompt) | No |
| `com.xaepudin.konvolusi.ir-loader` | IR decode, resample, envelope extraction, FFT precomputation, atomic swap | No |
| `com.xaepudin.konvolusi.metadata` | Fast header inspection (`IRFile.inspectMetadata`) for sidebar durations | No |
| `com.xaepudin.konvolusi.log` | Serialized log writes & rotation | No |

Hard invariants enforced on the two real-time callbacks:
- **Zero allocations, zero locks, zero logging, zero AppKit/SwiftUI calls.**
- New `ConvolverPair` objects are built completely off-thread and published via `Atomic<UInt>.exchange`. Retired pairs are transferred with `takeRetainedValue()` and kept alive for at least 5 seconds so any in-flight callback finishes safely without leaking memory.
- Pending resets and block-size changes are detected and applied safely on the audio thread.
- High-rate 20 Hz meter values live exclusively in `MeterStore`, and the meter timer runs only while at least one window or popover is visible.

## Window, Dock & Lifecycle

- `AppDelegate.applicationShouldTerminateAfterLastWindowClosed` returns `false` so closing the main window leaves Konvolusi running in the menu bar.
- `DockVisibility` toggles `NSApp.setActivationPolicy` between `.regular` (while the main window or Settings is open) and `.accessory` (menu bar only).
- `LSMultipleInstancesProhibited` in `Info.plist` plus `applicationShouldHandleReopen` ensures launching Konvolusi from Spotlight/Finder reopens the existing window instead of spawning a competing process tap.
- On first launch (`HasCompletedOnboarding == false`), the audio engine waits until the user clicks **Start Konvolusi** in the welcome sheet so the macOS permission dialog never covers the explanation.

## Buffering, Clock Drift & Watchdog

- Target ring fill adapts to actual callback sizes delivered by Core Audio (`maxTapFrames + maxRenderFrames`).
- If occupancy stays above `1.5 × target` for 5 consecutive render callbacks, `applyDriftControl` drops one frame and increments `driftDrops`.
- A 1 Hz watchdog monitors 64-bit `capturedFrames` and `renderCallbacks`. If audio continues arriving from the tap while render callbacks stall for **6 seconds**, the engine restarts automatically so the hardware mute can never leave the Mac silent.
- Default output device changes are debounced by 0.5 s and rebuild the tap/output graph cleanly at the new device's sample rate.

## Persisted State

| Data | Storage |
| --- | --- |
| Built-in & imported IR files | `~/Library/Application Support/Konvolusi/Impulse Responses/` |
| Selected IR, Wet, GainDB, Bypassed, Normalize, Favorites, Onboarding | `UserDefaults` (`SelectedIR`, `Wet`, `GainDB`, `Bypassed`, `Normalize`, `FavoriteIRs`, `HasCompletedOnboarding`) |
| App & diagnostic logs | `~/Library/Logs/Konvolusi/app.log` (rotated at 2 MB), `diagnostic.log` |

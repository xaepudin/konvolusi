# Changelog

All notable user-visible changes are recorded here. This project follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](https://semver.org/).

## [1.2.0] — 2026-12-07

### Added

- **Unified macOS studio workspace.** Replaced the fragmented 5-tab sidebar with a
  native `NavigationSplitView` combining a searchable, categorized impulse response
  library (`Spaces`, `Tone`, `EQ`, `Custom`) directly beside live acoustic controls.
- **Hero Acoustic Impulse Scope.** Visualizes the real stereo decay envelope of the
  loaded `.irs` file, responds to Wet/Dry mix and Bypass state, displays duration,
  channel layout, sample rate, and latency, and offers a one-click suggested mix
  shortcut for built-in spaces.
- **Favorites & Drag-and-Drop import.** Star impulse responses to pin them at the
  top of both the sidebar and menu bar picker; drag and drop `.irs`, WAV, AIFF, CAF,
  FLAC, or M4A files directly onto the window to import.
- **Stereo L/R level meters with peak hold & clip indicator.** Real-time dual-channel
  RMS + peak-hold meters with dBFS scale ticks and a clickable `CLIP` alert.
- **Precision Mix Console.** Added Wet/Dry preset chips (`25%`, `50%`, `75%`, `100%`)
  and one-click / double-click `0 dB` Output Gain reset.
- **Native macOS Settings (`⌘,`) with Launch at Login.** Uses `SMAppService.mainApp`
  for Launch at Login, library folder management, and restoring missing built-in IRs.
- **Live Engine Diagnostics sheet (`⌘D`).** Accessible from the new bottom status bar
  with a live ring-buffer occupancy gauge, structured dropout/drift metrics, log
  shortcuts, and `Copy Report` confirmation.
- **Full keyboard shortcuts & menu bar commands.** `⌘↩` Start/Stop, `⌘B` Bypass,
  `⌘[` / `⌘]` Previous/Next IR, `⌘I` Add IRs, `⌘0` Reset Gain, `⌘⇧N` Normalize,
  `⌘D` Diagnostics, `⌘⇧L` Show Library, `⌘R` Refresh, and `⌫` Remove imported IR.

### Changed

- **Streamlined Menu Bar Quick Panel.** Redesigned as a compact 326 pt controller
  with power toggle, A/B Bypass pill, prev/next IR steppers, Favorites-first picker,
  compact stereo meters, and a single-line status readout.
- **Removed cluttered `ⓘ` buttons and low-usage tabs.** Removed the 5 inline info
  popovers and eliminated separate Library, Diagnostics, Settings, and About sidebar
  tabs in favor of native macOS surfaces.
- **Modernized state management to `@Observable`.** Migrated `AppModel`, `MeterStore`,
  and `StatusStore` to Swift Observation while keeping 20 Hz meter updates isolated
  from the menu bar label and sidebar.

### Fixed

- **Memory leak when switching impulse responses.** `IRSProcessor` now transfers
  ownership of retired `ConvolverPair` instances via `takeRetainedValue()` instead of
  leaking FFT buffers on every IR switch.
- **Audio-thread safety & click-free mixing.** Synchronized convolver swaps/resets
  onto the render thread, added per-sample smoothing for live Wet/Dry and Gain
  changes, and eliminated potential `NaN` propagation at 0% wet.
- **Real-time audio-thread logging removed.** Removed `AppLog.write` calls from
  Core Audio's render callback and serialized `AppLog` with 2 MB log rotation.
- **Watchdog timeout and 6-minute counter saturation.** Replaced Float32 frame/callback
  counters with 64-bit `AtomicCounter` (`Atomic<Int64>`) and fixed the 1 Hz stall
  watchdog threshold from 121 seconds back to 6 seconds.
- **Missing settings persistence.** Wet/Dry mix, Output Gain, Bypass, and Normalize
  now persist reliably across app restarts.
- **Right-channel metering.** Both left and right channels are now metered for input
  and output RMS/peak instead of left-channel only.

## [1.1.1] — 2026-11-01

### Changed

- The menu bar and in-app status mark now share the app icon’s off-center ring motif
  at 16 pt. Running uses a solid center; stopped uses a hollow center and dimmed rings.

### Fixed

- The menu bar panel shrink-wraps its content without extra top/bottom gaps.
- The status pill stays readable across light and dark appearances.

## [1.1.0] — 2026-10-30

### Added

- Main window alongside the menu bar panel, first-run welcome sheet, `--show-main`
  launch flag, and VoiceOver/Full Keyboard Access labels.

### Changed

- Rebranded from IRSVerb to **Konvolusi** and switched source licence to GPL-3.0-only
  (generated impulse responses remain CC0 1.0).
- New concentric ripple app icon and isolated `MeterStore` to lower idle CPU.
- Replaced folder picking with a self-contained Application Support library.

### Fixed

- Closing the last window no longer terminates the menu bar agent; reopening the app
  brings back the main window without spawning a duplicate instance.

## [1.0.0] — 2026-10-29

First public release: system-wide Core Audio process-tap convolution for macOS 15+,
15 synthesized impulse responses, `irsconv` CLI, `--diagnose`, adaptive partition
sizing, silence fast path, and universal Apple silicon + Intel builds.

[1.0.0]: https://github.com/xaepudin/konvolusi/releases/tag/v1.0.0
[1.1.0]: https://github.com/xaepudin/konvolusi/releases/tag/v1.1.0
[1.1.1]: https://github.com/xaepudin/konvolusi/releases/tag/v1.1.1
[1.2.0]: https://github.com/xaepudin/konvolusi/releases/tag/v1.2.0

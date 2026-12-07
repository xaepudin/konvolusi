# Konvolusi

**Rediscover the songs you love.**

Konvolusi is a native macOS system-wide impulse response convolver. Drop a concert hall, studio room, cassette deck, vintage radio, or your own `.irs` acoustic measurement directly into your Mac's audio path — with no virtual audio driver, no plugin host, no account, and zero network traffic.

```
every app's audio ──▶ Konvolusi (Core Audio Tap + FFT Convolution) ──▶ speakers / headphones
```

![Konvolusi main studio window](docs/assets/screenshot-main.png)

## Highlights

- **System-wide, driver-free audio processing.** Uses macOS Core Audio process taps (`macOS 15+`) to convolve audio from every app simultaneously with no kernel extensions or virtual audio devices.
- **Unified studio workspace & menu bar quick panel.** Audition spaces from a searchable, categorized sidebar while watching the live acoustic impulse envelope, stereo L/R RMS & peak-hold meters, and Wet/Dry mix controls in real time. Close the window anytime to keep Konvolusi running quietly in the menu bar.
- **15 built-in impulse responses** synthesized locally on first launch — rooms, halls, a cathedral, a plate, a stairwell, a car cabin, cassette tape, vintage radio, telephone, speech clarity, and night-listening curves.
- **Drag-and-drop your own IRs.** Drop or import `.irs`, WAV, AIFF, CAF, FLAC, or M4A files (mono or stereo, any sample rate, up to 10 seconds). Pin your favorites for instant recall from the sidebar and menu bar.
- **Click-free real-time DSP.** Partitioned FFT convolution with adaptive block sizing, smoothed Wet/Dry mix & ±24 dB output gain, instant A/B bypass, loudness normalization, and a digital-silence fast path.
- **100% local and private.** Audio stays strictly in memory on your Mac. No network code, no telemetry, no accounts.

<p align="center">
  <img src="docs/assets/screenshot-menubar.png" alt="Konvolusi menu bar quick panel" width="340" />
</p>

## Requirements

- **macOS 15 Sequoia** or later (Apple silicon or Intel)
- **System Audio Recording** permission (requested by macOS on first launch)

## Install

1. Download `Konvolusi-<version>-macos.zip` (or `.dmg`) from the [latest release](https://github.com/xaepudin/konvolusi/releases/latest).
2. Unzip and move **Konvolusi.app** into `/Applications`.
3. Because release builds are ad-hoc signed rather than notarized with a paid Apple Developer ID, approve the first launch once:
   - Right-click (Control-click) **Konvolusi.app** → **Open** → **Open**; or
   - Clear the quarantine flag in Terminal:
     ```sh
     xattr -dr com.apple.quarantine /Applications/Konvolusi.app
     ```
4. Launch Konvolusi, click **Start Konvolusi** in the welcome guide, and allow **System Audio Recording** when macOS prompts.
5. Play any track and pick **Large Hall** or **Warm Desk** to hear the difference immediately.

## Using Konvolusi

### Main Window & Menu Bar
- **Main Window** opens at launch (or from **Open Window** in the menu bar panel / relaunching Konvolusi from Spotlight). It stays in the Dock while open; closing it returns Konvolusi to menu-bar-only background operation while audio processing continues uninterrupted.
- **Menu Bar Quick Panel** gives one-click access to engine power, A/B Bypass, previous/next IR stepping, Favorites, Mix & Output Gain, and live stereo meters.
- **Settings (`⌘,`)** lets you enable **Launch at Login**, manage normalization defaults, open the library folder in Finder, or restore missing built-in spaces.
- **Engine Diagnostics (`⌘D`)** (or clicking **Diagnostics** in the bottom status bar) inspects live sample rate, active output device, latency, ring buffer occupancy, dropout/drift counters, and logs, with one-click **Copy Report**.

### Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Start / Stop Engine | `⌘↩` |
| Toggle A/B Bypass | `⌘B` |
| Previous / Next Impulse Response | `⌘[` / `⌘]` |
| Filter Impulse Responses | `⌘F` |
| Add Impulse Responses… | `⌘I` |
| Reset Output Gain to 0 dB | `⌘0` |
| Normalize Loudness | `⌘⇧N` |
| Engine Diagnostics… | `⌘D` |
| Show Library in Finder | `⌘⇧L` |
| Refresh Library | `⌘R` |
| Settings | `⌘,` |
| Remove Selected Imported IR | `⌫` |

### Built-in Impulse Responses

Generated locally into `~/Library/Application Support/Konvolusi/Impulse Responses/` on first launch:

| Category | Response | Length | Character | Suggested Mix |
| --- | --- | --- | --- | --- |
| **Spaces** | Warm Desk | 0.24 s | Near-field ambience that opens up headphones | 25% |
| **Spaces** | Studio Room | 0.42 s | Tight, controlled tracking room | 35% |
| **Spaces** | Small Room | 0.70 s | Natural everyday room | 30% |
| **Spaces** | Plate | 1.35 s | Dense, bright studio plate reverb | 40% |
| **Spaces** | Stairwell | 1.70 s | Parallel walls with metallic flutter echo | 35% |
| **Spaces** | Large Hall | 2.60 s | Expansive concert hall with warm high-end decay | 45% |
| **Spaces** | Cathedral | 4.40 s | Huge, slow stone reverberation | 30% |
| **Tone** | Cassette Tape | 0.12 s | Bass head bump and gently rolled-off highs | 85% |
| **Tone** | Telephone | 0.12 s | 300 Hz – 3.4 kHz narrowband phone line | 100% |
| **Tone** | Old Radio Speaker | 0.18 s | Band-limited 1930s tabletop speaker | 100% |
| **Tone** | Car Cabin | 0.22 s | Glass comb reflections and warm low-end boom | 55% |
| **Tone** | Tin Can | 0.30 s | Modal metal shell with inharmonic resonances | 70% |
| **EQ** | Speech Lift | 0.16 s | Cuts low rumble and boosts vocal clarity | 100% |
| **EQ** | Night Mode | 0.16 s | Equal-loudness bass and treble contour for quiet listening | 100% |
| **EQ** | Identity (control) | 1 tap | Transparent reference impulse for A/B testing | 100% |

### Adding Your Own `.irs` Files

Drag and drop `.irs`, `.wav`, `.wave`, `.aif`, `.aiff`, `.caf`, `.flac`, or `.m4a` files anywhere onto the Konvolusi window — or press `⌘I` (**Add IR**). Files are copied into Konvolusi's library folder, resampled automatically to match your output device, and can be deleted anytime without touching the originals.

> Only commit or share impulse responses with a clear redistribution licence. See [docs/impulse-responses.md](docs/impulse-responses.md#licensing-and-provenance).

## Troubleshooting

- **macOS blocks first launch:** Control-click `Konvolusi.app` → **Open**, or run `xattr -dr com.apple.quarantine /Applications/Konvolusi.app`.
- **No audio is being processed:** Open **System Settings › Privacy & Security › Screen & System Audio Recording**, enable **Konvolusi**, and press **Start** (`⌘↩`). Note that rebuilding an ad-hoc signed binary changes its signature and may require re-enabling the permission.
- **System audio went silent:** Konvolusi's 6-second watchdog automatically restarts stalled output callbacks. Pressing **Stop** or quitting Konvolusi always destroys the process tap and immediately restores normal system audio.
- **Crackles or dropouts:** Open **Diagnostics (`⌘D`)** to inspect underruns and buffer fill. Shorter impulse responses use less CPU and lower latency; switching the output device once rebuilds the Core Audio graph.

## Build from Source

```sh
git clone https://github.com/xaepudin/konvolusi.git
cd konvolusi
swift test
./build.sh
open dist/Konvolusi.app
```

No third-party dependencies — builds directly with Swift 6 / Xcode on macOS 15+.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/architecture.md](docs/architecture.md) | Audio pipeline, threading, `@Observable` UI architecture, lifecycle, watchdog |
| [docs/dsp.md](docs/dsp.md) | Partitioned FFT convolution, latency, parameter smoothing, normalization, performance |
| [docs/impulse-responses.md](docs/impulse-responses.md) | `.irs` format, synthesis generators, licensing and provenance |
| [docs/building.md](docs/building.md) | Build targets, `irsconv` CLI, `--diagnose`, packaging, signing, versioning |

## License

- **Source code:** [GPL-3.0-only](LICENSE)
- **Generated impulse responses:** [CC0 1.0](LICENSE-IRS) (public domain — free to use anywhere without attribution)

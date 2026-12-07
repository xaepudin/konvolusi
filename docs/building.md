# Building, Testing, CLI & Packaging

## Requirements

- **macOS 15 Sequoia** or later
- **Xcode 16+ / Swift 6.0+ toolchain**
- Zero third-party dependencies (Apple system frameworks only)

## Build Targets (`Package.swift`)

| Product | Path | Purpose |
| --- | --- | --- |
| `IRSKit` | `Sources/IRSKit` | Platform-independent DSP library |
| `irsconv` | `Sources/irsconv` | Offline CLI renderer, inspector, benchmark, self-test |
| `Konvolusi` | `Sources/Konvolusi` | macOS menu bar & studio desktop app |

## Building & Testing

```sh
# Run all 38 unit tests (no audio hardware or permissions needed)
swift test

# Build native release app bundle + CLI into dist/
./build.sh

# Build debug bundle for faster local iteration
./build.sh debug

# Build universal (arm64 + x86_64) release bundle
./build.sh universal

# Launch the built app (use --show-main to skip the first-run welcome sheet)
open dist/Konvolusi.app
open dist/Konvolusi.app --args --show-main
```

`build.sh` compiles `Konvolusi` and `irsconv`, assembles `dist/Konvolusi.app`, ad-hoc signs both executables, and regenerates the 15 built-in `.irs` files.

## `irsconv` Command-Line Tool

`irsconv` exercises the exact same `IRSKit` engine offline:

```sh
# DSP self-test suite (CI-friendly exit status)
dist/irsconv selftest

# Offline convolution render
dist/irsconv render song.wav --irs "Impulse Responses/Large Hall.irs" --wet 0.45 --gain-db 0 --bits 24 --out out/

# Inspect IR file properties
dist/irsconv info "Impulse Responses"/*.irs

# Measure real-time FFT throughput (continuous noise vs. digital silence)
dist/irsconv benchmark --irs "Impulse Responses/Large Hall.irs" --seconds 10

# Regenerate the 15 built-in responses
dist/irsconv make-ir --out "Impulse Responses" --rate 44100
```

## Live Diagnostics (`--diagnose`) & Logs

To verify the real Core Audio process tap end-to-end, quit any running Konvolusi instance and run:

```sh
open dist/Konvolusi.app --args --diagnose 6
```

This creates a live system audio tap, plays a built-in macOS system sound, measures captured/output levels, ring occupancy, dropouts, and latency, and writes a pass/fail summary to stdout and `~/Library/Logs/Konvolusi/diagnostic.log`.

Exit codes: `0` pass, `2` tap creation failed (usually permission), `3` tap delivered silence, `4` captured audio produced no output, `5` Core Audio setup timed out after 15 s.

Runtime logs live at `~/Library/Logs/Konvolusi/app.log` (automatically rotated at 2 MB). Logs contain lifecycle state, device names, and file paths — never audio.

## Packaging, Signing & Releases

```sh
scripts/package-release.sh
```

Produces universal release artifacts in `dist/` using `CFBundleShortVersionString` from `Resources/Info.plist`:
- `Konvolusi-<version>-macos.zip` + `.sha256`
- `Konvolusi-<version>.dmg` + `.sha256`

### Signing & Notarization
Default builds are ad-hoc signed (`codesign --force --sign -`), which requires users to Control-click → **Open** (or clear quarantine via `xattr -dr com.apple.quarantine`) on first launch. To sign with a Developer ID certificate instead:

```sh
codesign --force --deep --options runtime \
  --sign "Developer ID Application: Your Name (TEAMID)" dist/Konvolusi.app
```

### CI & Automated GitHub Releases
- `.github/workflows/ci.yml` runs `swift build -c release`, `swift test`, `irsconv selftest`, and `./build.sh release` on every push to `main` and every pull request.
- `.github/workflows/release.yml` triggers automatically on `v*` tags, runs `swift test`, builds universal zip/DMG + checksums via `scripts/package-release.sh`, and publishes a GitHub Release using `docs/release-notes/<version>.md` if present.
- When cutting a release, bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`, update `CHANGELOG.md`, and add `docs/release-notes/<version>.md`.

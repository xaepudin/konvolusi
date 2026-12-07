# DSP Pipeline

This document explains how `IRSKit` processes audio between the system tap and the output device.

## Signal Flow

```
planar float32 stereo (at tap sample rate)
        │
        ▼
  IRSProcessor
   ├─ bypassed? ───────────────────────────────▶ smoothed gain pass-through (0 added latency)
   ├─ dry branch: delay by active blockSize ───┐
   └─ wet branch: L & R PartitionedConvolver ──┤
                                               ▼
                             smoothed(wet) * wetOut + (1 - wet) * dryDelayed
                                               │
                                               ▼
                                      smoothed output gain (±24 dB)
                                               │
                                               ▼
                                        planar float32 stereo
```

Mono impulse responses run identically on both channels; stereo impulse responses preserve independent left/right reflections. The output unit runs at the tap's native sample rate so Core Audio handles any hardware sample-rate conversion cleanly.

## Partitioned Overlap-Save Convolution

`PartitionedConvolver` implements uniform-partitioned overlap-save FFT convolution using Apple's `Accelerate` (`vDSP`):

- Impulse responses of length `L` are split into `ceil(L / B)` partitions of block size `B` and pre-transformed into split-complex spectra off the audio thread (`FFT size = 2B`).
- Incoming audio is accumulated in `B`-sample hops, transformed with `vDSP_fft_zrip`, and accumulated against the spectrum delay line via `vDSP_zvma`.
- Packed bin 0 (`DC`, `Nyquist`) is multiplied component-wise; inverse round-trip scaling is `1 / (4 × fftSize)`.
- Output lags input by **exactly `B` samples** regardless of the host callback buffer size, keeping dry/wet mixing phase-aligned and offline rendering sample-accurate.

## Adaptive Partition Sizing & Latency

Longer impulse responses use larger FFT partitions to trade a few milliseconds of latency for substantially lower CPU cost:

| Response Duration | Partition Size (`B`) | Convolver Latency (48 kHz) |
| --- | --- | --- |
| ≤ 0.55 s | 256 samples | 5.3 ms |
| 0.55 – 1.7 s | 512 samples | 10.7 ms |
| > 1.7 s | 1024 samples | 21.3 ms |

Total end-to-end added latency reported in the UI is `convolver latency + current ring occupancy` (typically ~16 ms for short coloration IRs and ~32–38 ms for long cathedrals).

## Silence Fast Path

Before running the forward FFT on a hop, `PartitionedConvolver` checks the two-hop sliding window (`vDSP_maxmgv`). If the entire window is digitally zero, the forward FFT is skipped and the history slot is cleared. Once `partitionCount + 1` consecutive silent hops have drained the tail, accumulation and the inverse FFT are bypassed completely — cutting idle DSP CPU to near zero without altering a single sample.

## Click-Free Parameter Smoothing & Hot-Swapping

- **Wet/Dry & Gain smoothing:** Live changes to `wet` and `gain` use a per-sample one-pole ramp (`coeff = 0.005`, ~4 ms time constant at 48 kHz) to eliminate zipper noise while dragging sliders. On the very first block after initialization or `reset()`, smoothed values snap directly to target so unit tests and offline `irsconv render` runs remain sample-exact.
- **Dry delay alignment:** The dry branch uses a pre-allocated delay line sized to `maxBlockSize` (1024). When switching between IRs with different block sizes (e.g., 1024 → 256), the audio thread detects the atomic swap, flushes the delay line, and clamps `dryIndex` without ever allocating.
- **0% wet safety:** When `wet == 0`, convolution is bypassed cleanly and output copies `dryDelayed * gain` directly without reading uninitialized wet scratch buffers.

## Loudness Normalization & Resampling

- **Energy normalization** (`ImpulseResponse.normalizeEnergy()`): Scales each impulse response by `1 / sqrt(sum(x²))` across channels so switching between a 1-tap control and a 4.4 s cathedral stays roughly matched in loudness. Enabled by default and toggleable in the workspace, Settings, or via `irsconv --no-normalize`.
- **Resampling:** `IRFile.load(url:targetSampleRate:)` resamples any supported file to the running tap rate with `AVAudioConverter` before building FFT partitions. Responses longer than **10 seconds** or completely silent files are rejected.
- **Envelope extraction:** `ImpulseResponse.amplitudeEnvelope(bins:)` computes normalized L/R peak envelopes for the main window's acoustic scope off the audio thread.

## Stereo Metering

Both `TapCapture` (input) and `AudioEngine.renderOutput` (output) compute per-channel `vDSP_rmsqv` RMS levels for Left and Right channels, plus per-channel `vDSP_maxmgv` peaks on output to drive peak-hold ticks and 0 dBFS clip detection.

## Verification

`Tests/IRSKitTests/IRSKitTests.swift` runs **38 XCTest cases** with no audio hardware required, covering:
- FFT convolution accuracy against naive direct convolution across multiple block sizes, non-multiple IR lengths, and irregular chunk patterns
- Silence fast-path sample exactness
- Adaptive block-size selection & dry/wet time alignment
- Mid-stream parameter smoothing, `wet == 0` safety, and multi-block-size hot-swapping
- 64-bit `AtomicCounter` precision and `AudioRingBuffer` wrap-around/underrun/overrun accounting
- Fast file metadata inspection, amplitude envelope extraction, resampling, and spectral verification of all 15 built-in responses

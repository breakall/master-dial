# Master Dial — Lean Technical Implementation Specification

## 1. Decision

Build a native macOS menu-bar utility using the Core Audio process-tap API
introduced in macOS 14.2. The utility creates one private aggregate device that
contains both the global system-audio tap and the physical AudioBox output.
One IOProc callback copies the tapped input directly to the output while
applying attenuation.

This supersedes the earlier capture → ring buffer → AUHAL design. The MVP does
not need a virtual audio driver, BlackHole, a ring buffer, AUHAL, AVAudioEngine,
format conversion, per-application routing, or an extensible DSP graph.

The native macOS Output Volume slider remains disabled because the AudioBox
does not expose a settable hardware volume property. Master Dial supplies
its own slider and consumes the standard volume media keys while active.

## 2. Audio path

```text
macOS system mix
        │
        ▼
global CATapDescription (this process excluded, .mutedWhenTapped)
        │
        ▼
private aggregate device (tap + AudioBox USB 96)
        │
        ▼
single AudioDevice IOProc: validate → copy → gain ramp
        │
        ▼
AudioBox USB 96
```

The physical AudioBox is the clock and main subdevice. Tap drift compensation
is enabled; physical-output drift compensation is disabled.

## 3. MVP components

### Application/UI

- AppKit menu-bar agent with no Dock icon.
- Volume slider, percentage, mute, bypass, status, retry and quit.
- Persist normalized volume and mute with `UserDefaults`.
- Conservative 35% first-run volume.

### VolumeModel

- Sole logical owner of volume and mute.
- Normalized range `0...1`; no boost.
- Perceptual MVP curve: `gain = volume²`.
- Standard step: `1/16`.
- Sends target gain/mute to callback state and publishes UI changes.

### GlobalTapController

- Find AudioBox by Core Audio UID, falling back to its reported name only for
  first discovery.
- Create a private stereo global tap excluding this utility's process.
- Set mute behavior to `.mutedWhenTapped`.
- Read and validate `kAudioTapPropertyFormat`; do not assume sample rate or
  interleaving.
- Create one private, nonstacked aggregate with the AudioBox and tap.
- Enable input and output streams for the IOProc.
- Copy and attenuate Float32 PCM directly in the aggregate IOProc.
- Ramp gain over approximately 15 ms.
- Maintain callback-shared controls and heartbeat with C11 atomics.
- Never allocate, lock, log, update UI or hop to an actor in the callback.

### MediaKeyController

- Observe `NX_KEYTYPE_SOUND_UP`, `NX_KEYTYPE_SOUND_DOWN`, and
  `NX_KEYTYPE_MUTE` through one session event tap.
- Consume only recognized media keys and only while processing is active.
- Pass events through while bypassed or inactive.
- This single input path covers the Keychron and any helper that emits standard
  macOS media keys.

### PowerMate integration

For the MVP, use PowerMate Agent as a separate optional helper that emits the
same media keys. Do not copy its source because the inspected repository has no
explicit license.

Direct HID support is a later feature. It must either receive an explicit
license from the existing author or be implemented cleanly from public/device
protocol behavior. LED support remains outside the MVP.

## 4. Transactional startup

1. Load the persisted volume and show the menu bar.
2. Resolve the AudioBox UID and verify it has a usable output.
3. Create the global tap with `.mutedWhenTapped`.
4. Read and validate the actual tap format and UID.
5. Create the private aggregate device.
6. Create the IOProc and configure input/output stream usage.
7. Start the aggregate device.
8. Only after successful start, mark processing active and consume media keys.

On failure, destroy every successfully created resource in reverse order and
leave media keys unconsumed.

## 5. Fail-open teardown

Shutdown order is safety-critical:

1. Stop consuming media keys.
2. Change the tap description to `.unmuted` while the renderer is still alive.
3. Stop the IOProc.
4. Drain its serial callback queue.
5. Destroy the IOProc, aggregate device and process tap, in that order.

Object IDs are forgotten only after their matching destroy succeeds because
Core Audio may recycle IDs. A hardened release must retain and retry failed
cleanup rather than destroying an already released ID twice.

The tap is process-owned, but crash behavior must still be tested explicitly to
confirm macOS restores ordinary output after forced termination.

## 6. Formats and real-time behavior

The first proof of concept accepts packed Float32 linear PCM, interleaved or
noninterleaved, with matching input/output buffer geometry. Any mismatch
produces silence for that callback and signals recovery outside the callback.

Before a production release:

- Validate byte counts, channel counts, buffer counts and non-null pointers.
- Coalesce geometry mismatch into one atomic recovery signal.
- Poll an atomic render heartbeat outside the callback.
- Rebuild after sample-rate, stream-format, device, sleep/wake or Core Audio
  service changes.
- Measure round-trip added latency and callback deadline misses.

## 7. Permissions and distribution

- `NSAudioCaptureUsageDescription` is required.
- System Audio Recording permission is triggered by actual tap creation; no
  private TCC APIs are used.
- A media-key CGEvent tap may require Accessibility permission.
- App Sandbox remains disabled for the prototype.
- Use a stable bundle identifier before permission testing.
- Production builds must be Developer ID signed and notarized.
- Launch at login will use `SMAppService.mainApp` after the audio path is proven.

## 8. Recovery intentionally deferred from the proof of concept

The initial runnable spike provides manual Retry and Bypass. Automatic recovery
for AudioBox hotplug, default-device changes, sleep/wake, sample-rate changes,
render heartbeat failure and `coreaudiod` restart is required before daily-use
release, but it should be added only after direct audio routing is validated on
the actual AudioBox.

## 9. Verification gates

### Proof-of-concept gate

- Browser/Music playback reaches the AudioBox exactly once.
- Slider attenuates smoothly from unity to silence.
- Keychron media keys control the same value.
- PowerMate Agent-generated media keys follow the same path.
- Bypass and Quit immediately restore ordinary AudioBox playback.
- No boost, clipping, channel swap or persistent mute after forced termination.

### Daily-use gate

- AudioBox unplug/reconnect and sleep/wake recover automatically.
- 44.1 and 48 kHz format changes rebuild safely.
- Callback contains no allocation, locking or logging.
- Render watchdog fails open.
- CPU and latency remain negligible in normal use.
- App is signed, notarized and launches reliably at login.

## 10. Open-source provenance

The direct same-aggregate IOProc architecture, atomic callback-state pattern,
format validation and fail-open teardown were selected after reviewing:

- Waves (MIT): https://github.com/JonathanRReed/Waves
- CoreAudioTapKit (MIT): https://github.com/CJStanfield/CoreAudioTapKit
- AudioCap (BSD-2-Clause): https://github.com/insidegui/AudioCap
- Apple Core Audio process-tap documentation

Waves is the primary implementation reference. CoreAudioTapKit is useful as a
concept spike but its ring-buffer/AUHAL split and deliberate prefill are not
used. Third-party notices and required license text must ship with the app.

# Master Dial

Master Dial is a small native macOS menu-bar app that adds a software master
volume control in front of a USB audio interface whose output volume cannot be
changed by macOS.

It was built for the **PreSonus AudioBox USB 96**. The interface exposes a
physical Main knob but no settable Core Audio master-volume property, so the
normal macOS volume overlay moves without changing the actual playback level.
Master Dial solves that by attenuating system audio before it reaches the
interface.

## Features

- System-wide software volume from 0–100%, with no gain above unity
- Menu-bar slider, mute, bypass, route status, and fail-open shutdown
- Physical knob support through programmable F13/F14/F15 shortcuts
- Keychron/VIA knob support without Accessibility permission
- Griffin PowerMate support through
  [PowerMate Agent](https://github.com/jameslockman/Griffin-PowerMate-Driver)
- Controls continue working while the menu is open
- Native macOS launch-at-login registration
- No virtual audio driver or kernel/system extension

## How it works

Master Dial uses the Core Audio process-tap API introduced in macOS 14.2. It
creates a private global process tap and a private aggregate device containing
that tap and the AudioBox. A real-time callback copies the tapped stereo signal
to the interface while applying a smoothed gain value.

```text
macOS applications
       |
       v
global process tap
       |
       v
smoothed master gain
       |
       v
AudioBox USB 96
```

The tap is configured to mute the original stream only while Master Dial owns
and renders it. Bypass and shutdown release that mute before tearing down the
route, so failures should restore normal unprocessed playback rather than
silence it.

## Requirements

- macOS 14.2 or newer
- PreSonus AudioBox USB 96 connected over USB
- Swift 6 toolchain to build from source
- System Audio Recording permission
- Accessibility permission only for synthetic programmable keys, including
  PowerMate Agent; the direct Keychron shortcut path does not require it

## Build and install

```sh
git clone https://github.com/breakall/master-dial.git
cd master-dial
./scripts/build-app.sh
open ".build/Master Dial.app"
```

The build script creates an ad-hoc-signed app at
`.build/Master Dial.app`. For normal use, move that exact build to
`/Applications` and launch it there. Master Dial registers the installed main
app with macOS as a native Login Item on first launch; the setting can also be
changed from its menu.

On first run:

1. Allow **System Audio Recording** when macOS asks.
2. If using PowerMate Agent, enable **Master Dial** in **System Settings →
   Privacy & Security → Accessibility**.
3. Choose **Retry Media Keys** after granting Accessibility access.

Ad-hoc signatures change whenever the executable is rebuilt. macOS may require
the System Audio Recording or Accessibility permission to be refreshed after a
new local build. A Developer ID-signed release would avoid that development
workflow limitation.

## Configure a physical knob

Master Dial registers these global shortcuts:

| Action | Key |
| --- | --- |
| Volume down | F13 |
| Volume up | F14 |
| Mute/unmute | F15 |

### Keychron with VIA

Assign the encoder as follows:

- Counterclockwise: `KC_F13`
- Clockwise: `KC_F14`
- Press: `KC_F15`

### Griffin PowerMate

In PowerMate Agent, enable **Keypress mode** and assign:

- Left turn: F13
- Right turn: F14
- Click → Custom Keypress: F15

PowerMate Agent emits synthetic key events, so Master Dial needs Accessibility
permission to receive them.

## Development

Run the Swift Testing suite with:

```sh
swift test
```

The tests cover volume clamping, gain mapping, mute behavior, persistence,
preference migration, and programmable-key mappings. The real-time gain state
is implemented in C with atomics so the audio callback performs no allocation,
locking, logging, or UI work.

The implementation and product requirements are documented in:

- [Business requirements](BUSINESS_REQUIREMENTS.md)
- [Technical implementation specification](TECHNICAL_IMPLEMENTATION_SPEC.md)
- [Third-party attribution](THIRD_PARTY.md)

## Current limitations

- Device discovery currently targets the AudioBox USB 96 by its Core Audio
  name. General output-device selection is a natural future improvement.
- Direct-monitored microphone and instrument inputs do not pass through macOS,
  so Master Dial does not affect them.
- The AudioBox physical Main/Phones control remains the final output ceiling
  and safety control.
- PowerMate support depends on PowerMate Agent and its ability to open the USB
  device before another HID utility claims it exclusively.

## Attribution

The process-tap/aggregate-device architecture and fail-open teardown strategy
were adapted from Jonathan Reed's MIT-licensed
[Waves](https://github.com/JonathanRReed/Waves) project. See
[THIRD_PARTY.md](THIRD_PARTY.md) for details.

## License

[MIT](LICENSE) © 2026 Scott Breakall

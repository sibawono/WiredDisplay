<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="iPadOSClient/WiredDisplayClient/Assets.xcassets/AppIconArt.imageset/AppIconArt-Dark.png">
    <source media="(prefers-color-scheme: light)" srcset="iPadOSClient/WiredDisplayClient/Assets.xcassets/AppIconArt.imageset/AppIconArt.png">
    <img src="iPadOSClient/WiredDisplayClient/Assets.xcassets/AppIconArt.imageset/AppIconArt.png" width="240" alt="WiredDisplay icon">
  </picture>
</p>

<h1 align="center">WiredDisplay</h1>

<p align="center">
  Turn an iPad into a low-latency USB‑C (or encrypted Wi‑Fi) Retina display for your Mac — with 2-way audio, touch, Apple Pencil, Magic Keyboard, webcam, and Touch ID / Face ID unlock.<br>
  Works on any iPad (iPadOS 17+) and can serve as the <strong>only screen of a headless Mac mini</strong>.
</p>

<p align="center">
  <a href="https://github.com/sibawono/WiredDisplay/releases/latest"><img src="https://img.shields.io/github/v/release/sibawono/WiredDisplay?label=Release&color=007AFF" alt="Latest release"></a>
  <a href="https://github.com/sibawono/WiredDisplay/releases"><img src="https://img.shields.io/github/downloads/sibawono/WiredDisplay/total?label=Downloads&color=34C759" alt="Total downloads"></a>
  <a href="https://github.com/sibawono/WiredDisplay/actions/workflows/tests.yml"><img src="https://github.com/sibawono/WiredDisplay/actions/workflows/tests.yml/badge.svg" alt="Tests"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/iPadOS-17%2B-black?logo=apple" alt="iPadOS 17+">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/sibawono/WiredDisplay?color=gray" alt="GPL-3.0 License"></a>
</p>

<p align="center">
  <a href="https://github.com/sibawono/WiredDisplay/releases/latest"><strong>⬇ Download Latest Release (DMG + IPA)</strong></a>
  &nbsp;·&nbsp;
  <a href="#install">Install Guide</a>
  &nbsp;·&nbsp;
  <a href="docs/share/PANDUAN-INSTALASI.txt">Panduan Instalasi (ID)</a>
  &nbsp;·&nbsp;
  <a href="SECURITY.md">Security</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/sibawono/WiredDisplay/discussions">Discussions</a>
</p>

---

<p align="center">
  <img src="docs/images/demo.webp" width="760" alt="WiredDisplay live connect and disconnect demo on iPad">
</p>

WiredDisplay is a native Swift/Metal macOS menu-bar host plus an iPadOS client. The Mac creates a real virtual display, streams it over USB‑C (`usbmuxd`) by default — or encrypted local Wi‑Fi for paired iPads — and takes touch, Apple Pencil, keyboard, trackpad, audio, and biometric approvals back from the iPad.

## How WiredDisplay Compares

| Capability | WiredDisplay | Apple Sidecar | Luna Display | Duet Display |
|---|---|---|---|---|
| **Price & License** | **Free, Open Source (GPL-3.0)** | Free (built-in) | \$80–\$129 hardware dongle | Subscription |
| **Headless Mac mini / Lock Screen** | **Yes** (only display) | No | Yes | Limited |
| **Different Apple IDs** | **Yes** (6-digit pairing) | No (same Apple ID) | Yes | Yes |
| **Color & Text Clarity** | **HEVC 4:4:4 10-bit**, Display P3, 1:1 Retina | 4:2:0 compressed | High quality | Compressed |
| **Refresh Rate** | Up to **120 Hz ProMotion** | 60 Hz | 60 Hz | Up to 60–120 Hz (Pro) |
| **2-Way Audio & Both Speakers** | **Yes** (Mac + iPad synced) | No | No | Output only |
| **iPad Touch ID / Face ID for Mac** | **Yes** (Lock Screen, `sudo`, SSH) | No | No | No |
| **Hardware Dongle Needed** | **None** (USB‑C or local Wi‑Fi) | None | Required | None |

## Screenshots

**Mac — Menu Bar Popover & Full Native Settings Window** (automatically adapts to Light and Dark Mode):

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/host-popover-dark.png">
    <img src="docs/images/host-popover.png" width="230" alt="Menu bar popover: Display Space (Larger, Default, More, Most), Quality preset, brightness, input, audio, camera, connection mode, and Settings">
  </picture>
  &nbsp;&nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-display-dark.png">
    <img src="docs/images/settings-display.png" width="540" alt="WiredDisplay Settings window (Display): visual Display Space picker, Picture Quality & Color presets, searchable sidebar">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-overview-dark.png">
    <img src="docs/images/settings-overview.png" width="680" alt="WiredDisplay Settings window (Overview): live session status, telemetry, and quick controls">
  </picture>
</p>

**iPad:** the app while it waits for the Mac. Once connected, the whole
screen is the Mac display.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/ipad-waiting-dark.png">
    <img src="docs/images/ipad-waiting.png" width="640" alt="iPad app waiting for the Mac, with the three setup steps">
  </picture>
</p>

## Features

- **Guided setup on the Mac.** On first launch a Setup Assistant, in the
  same design as the iPad app's welcome screen, walks through:
  - the connection: **USB‑C** (recommended), **Auto** or **Wi‑Fi**;
  - the permissions: Screen Recording, Accessibility and Microphone, each
    with its live status;
  - the optional extras: the audio driver, Touch ID / Face ID, and OBS for
    the iPad camera.

  Each extra can be skipped and installed later from **Settings…**.
  Reopen the assistant anytime from the **Settings** toolbar (**Setup Assistant**) or **Settings › General**.
- **USB‑C first, Wi‑Fi if you choose it.** The default is **USB‑C**: video,
  audio and input travel through `usbmuxd` over the cable, and the app does
  not switch to Wi‑Fi. Switch between **USB‑C**, **Auto**, and **Wi‑Fi** directly
  in the menu bar popover (or **Settings › General**) to use encrypted local
  Wi‑Fi. A new iPad must pair over the cable once first.
- **A real display.** A virtual display at the iPad's native resolution with
  HiDPI "looks like" sizes: **Larger**, **Default**, **More** and **Most**,
  chosen from the menu bar popover or **Settings › Display** and remembered for
  each iPad. `More`/`Most` render at the full HiDPI framebuffer and downscale on
  the GPU with an area filter; `Larger` encodes and scans out 1:1 native pixels
  with zero double scaling. Supports **Display P3** wide color and works as the
  main display of a headless Mac.
- **Picture quality presets.** HEVC with low-latency and full-detail lanes:
  - **Balanced:** low-latency 4:2:0
  - **Pro:** 4:2:0, 10-bit
  - **Ultra:** 4:4:4, 10-bit (razor-sharp text and chroma)

  You can switch presets live from the menu bar popover or **Settings › Display**.
  If an iPad can't decode a format, or can't decode it fast enough, the Mac
  steps down for that iPad automatically.
- **Follows the Mac's sleep and lock.**
  - Display sleep keeps the session: the iPad goes black and the picture
    comes back when the displays wake.
  - System sleep closes the session cleanly, and it reconnects after wake.
  - While the Mac is locked or in a screensaver, the iPad shows the lock
    screen, never the desktop. A tap or key on the iPad wakes the displays,
    but nothing is clicked or typed into the lock screen.
  - **Keep the display on** and **Keep the Mac awake** choose whether the
    displays, or the Mac itself, may sleep on their own while an iPad is
    connected.
- **Audio both ways.** Mac sound plays on the iPad speakers, and the iPad
  microphone can be used on the Mac. Both are optional and use an included
  audio driver, managed from **Settings › Audio** with a 3-step **Quick Audio
  Setup** checklist (driver install/update with automatic quarantine removal,
  Microphone permission check, and 1-click **Switch to iPad Speaker**). When
  the driver is installed or updated, audio reconnects automatically.
  **Both Speakers** plays on the Mac and the iPad together, in sync.
- **iPad camera as a Mac webcam.** The front camera, with Center Stage where
  the iPad supports it, appears in video-call apps as **OBS Virtual Camera**.
  It needs OBS Studio installed and its virtual camera started once; OBS does
  not have to stay open. Tested in FaceTime, Zoom, Microsoft Teams, WhatsApp,
  and Google Meet. It is off until you turn it on.
- **Touch ID / Face ID on the iPad (optional).** Approve `sudo`, the Lock
  Screen, Finder's admin operations, admin dialogs, and `ssh` / `git commit -S`
  (via opt-in `ssh-agent`) on the iPad. The Secure Enclave on the iPad signs
  each approval, and your Mac password keeps working: cancel an admin or Finder
  request on the iPad, and the Mac falls back to the password prompt immediately.
- **2-way Shared Clipboard & File Transfer.** Copy/paste seamlessly between Mac
  and iPad (automatically skips password managers) and send files directly over
  the encrypted session.
- **Apple Pencil.** Direct click and drag, palm rejection, pressure, and
  double-tap or squeeze actions.
- **Sidecar-style touch.**
  - Tap: click.
  - Drag: scroll, with momentum.
  - Hold, then drag: select or move.
  - Two-finger tap: right click.
  - Pinch: zoom.
  - Two-finger rotate: rotate.
  - Three-finger pinch, spread and swipe: copy, paste, undo and redo.
- **Magic Keyboard and trackpad.**
  - Full keyboard with key repeat.
  - Two-finger scrolling with trackpad phases and momentum.
  - Real macOS **pinch-to-zoom** and **rotate** gestures.
  - Secondary click.
- **Mac shortcuts iPadOS would keep.** These are sent to the Mac with Command:

  | On the iPad keyboard | The Mac receives |
  |---|---|
  | `⌃ Tab`, `⌃ ⇧ Tab` | `⌘ Tab`, `⌘ ⇧ Tab`. Hold `⌃` to keep cycling. |
  | `` ⌃ ` `` | `` ⌘ ` `` |
  | `⌃ Space` | `⌘ Space` (Spotlight) |
  | `⌃ ⇧ 3 / 4 / 5` | `⌘ ⇧ 3 / 4 / 5` (screenshots) |

  `⌃ ↑` and `⌃ ← / →` reach Mission Control and Spaces as they are.
- **Secure by default.**
  - Every session uses an Ed25519 / X25519 handshake and AES‑256‑GCM
    encryption.
  - You pair once with a 6-digit code shown on both screens.
  - Input from the iPad is off until you allow it in the menu.
- **Adapts to each iPad.** The iPad reports its panel size, pixel density,
  refresh rate and hardware HEVC support, and the Mac builds the display to
  match. The iPad's Controls panel shows the same details under **This iPad**,
  including the model identifier.
- **Automatic headphone switching.** When AirPods, Bluetooth headphones or
  USB-C earphones connect, sound and the microphone move to them. When they
  disconnect, everything goes back to the iPad. An "output only" option
  keeps the iPad microphone, so AirPods keep full sound quality.
- **Real iPad brightness.** The Mac's brightness keys and the slider in the menu
  bar popover (or **Settings › Display**) set the iPad's actual backlight
  instead of dimming the picture. This works with Apple keyboards and
  third-party keyboards.
- **Menu bar popover & native Settings window.**
  - Quick Liquid Glass **menu bar popover** for everyday controls: Display Space (`Larger`, `Default`, `More`, `Most`), Quality preset (`Balanced`, `Pro`, `Ultra`), iPad brightness, Input, Audio, Camera, and Connection mode (`USB‑C`, `Auto`, `Wi‑Fi`).
  - Dedicated **Settings…** window (`NavigationSplitView` with searchable sidebar and Back/Forward navigation) covering **Overview**, **General**, **Display**, **Audio** (with 3-step Quick Audio Setup), **Input**, **Camera**, **Biometrics & Security**, and **Files**.
- **Local cursor.** The pointer is drawn on the iPad from a separate position
  stream, about 1 ms behind the Mac, instead of travelling inside the video.
- **Metal renderer.** The iPad decodes and shows each frame the moment it is
  ready. It never lets more than about 100 ms of frames wait for the decoder,
  so a slower iPad skips ahead instead of falling behind. The system video
  layer is available as an option.
- **Portrait.** Rotate the iPad, and the Mac display becomes a vertical
  monitor.
- **ProMotion.** Up to 120 Hz on iPad Pro, or a fixed 60 Hz.
- **Several iPads at once.** Each iPad is its own display (not yet tested
  with two iPads). Audio goes to the first iPad that turns it on.
- **Works next to Sidecar and DisplayLink.** Another iPad on Sidecar, an
  iPhone on the cable, or a DisplayLink monitor does not get in the way.
- **Opens at login**, so the Mac's screen appears on the iPad after a restart.

## Requirements

- A Mac running macOS 14 Sonoma or later. Apple Silicon is recommended.
- An iPad running iPadOS 17 or later, with a USB‑C **data** cable.
- Xcode 16 or later to build. The iPad app can be signed with a free Apple ID,
  but a build signed that way expires after 7 days.

## Install

### Install via Homebrew (Mac host + SignRelay)

```bash
brew install --cask --no-quarantine sibawono/tap/wireddisplay
```

Then install `WiredDisplay-<version>.ipa` from [Releases](https://github.com/sibawono/WiredDisplay/releases/latest) onto your iPad using the bundled **SignRelay.app** (installed in `/Applications`), AltStore, or SideStore.

### Download from GitHub Releases (easiest, includes SignRelay)

Download the latest release assets from [Releases](https://github.com/sibawono/WiredDisplay/releases):
- **`WiredDisplay-<version>.dmg`**: contains `WiredDisplayHost.app` (Mac host) and **`SignRelay.app`** (bundled iPad sideloader). The app carries the optional audio driver and Touch ID / Face ID modules, and installs them from **Settings…**.
- **`WiredDisplay-<version>.ipa`**: the iPad app.

#### 1. Install on Mac
1. Open `WiredDisplay-<version>.dmg` and drag **`WiredDisplayHost.app`** and **`SignRelay.app`** into `/Applications`.
2. Open **`WiredDisplayHost.app`** from Applications (if macOS blocks it on first launch because it is ad-hoc signed, right-click → **Open** or allow it in **System Settings › Privacy & Security**). It runs in the menu bar.
3. The **Setup Assistant** opens on first launch. In it, choose the connection (USB‑C is recommended) and allow the permissions. It can also install the optional audio driver and Touch ID / Face ID, and help with OBS for the camera. Skipped items stay in **Settings…**: **Settings › Audio** (**Install Audio Driver**) and **Settings › Biometrics & Security** (**Install Touch ID**).

#### 2. Install on iPad using the bundled SignRelay.app

<p align="center">
  <img src="docs/images/signrelay.png" width="720" alt="SignRelay.app: sign and install WiredDisplay .ipa onto your iPad with a free Apple ID">
</p>

1. Connect your iPad to your Mac with a USB‑C data cable and tap **Trust** on the iPad if prompted.
2. Open **`SignRelay.app`** on your Mac (on first launch, right-click → **Open** or allow in **System Settings › Privacy & Security**).
3. Select your connected iPad in SignRelay, choose **`WiredDisplay-<version>.ipa`**, and sign in with your own Apple ID (free Apple ID works) to sign and install WiredDisplay directly onto the iPad.
4. On the iPad, trust your developer certificate in **Settings › General › VPN & Device Management**, and enable **Developer Mode** in **Settings › Privacy & Security › Developer Mode** (requires one iPad restart).
5. **7-day renewal (free Apple ID):** apps signed with a free Apple ID expire after 7 days. Re-open **SignRelay** and re-install / refresh the IPA before 7 days pass (your app settings and pairing data stay intact).

*Alternatives:* you can also sideload `WiredDisplay-<version>.ipa` with [AltStore](https://altstore.io) or SideStore if you prefer automatic background renewal, or add the repository source directly in SideStore/AltStore:
```text
https://raw.githubusercontent.com/sibawono/WiredDisplay/source/source.json
```

[docs/share/PANDUAN-INSTALASI.txt](docs/share/PANDUAN-INSTALASI.txt) is the full step-by-step guide in Indonesian.

### Build the ready-made package yourself

```bash
scripts/build-ipa.sh
SIGN_IDENTITY=- SIGN_RELAY_APP=/Applications/SignRelay.app scripts/build-dmg.sh
```

Omit `SIGN_RELAY_APP` if you want to build the DMG without bundling SignRelay.

### From source

```bash
# Mac host: builds, signs and installs ~/Applications/WiredDisplayHost.app
scripts/build-host-app.sh
open ~/Applications/WiredDisplayHost.app
```

```bash
# iPad app: builds, signs with your team and installs on the iPad on USB
scripts/install-ipad-app.sh
```

The iPad script finds your team from the "Apple Development" certificate in
the keychain and uses the first iPad connected over USB. Set `TEAM_ID`,
`DEVICE` and `BUNDLE_PREFIX` to override these.

### Sharpest picture

- For **Default** / **More** / **Most Space**, setting iPadOS **Display Zoom to
  Default** (Settings › Display & Brightness) gives a 1:1 native stream with
  lowest encode latency.
- If you keep iPadOS **Display Zoom on More Space**, selecting **Larger** in
  WiredDisplay streams and scans out at exact 1:1 physical Retina pixels with
  no double scaling.

### First run

1. Open WiredDisplay on the Mac. It lives in the menu bar, and the Setup
   Assistant opens.
2. In the assistant, choose the connection and allow **Screen Recording**.
   Allow **Accessibility** too if you want input from the iPad.
3. Connect the iPad and open the WiredDisplay app on it.
4. Check that the 6-digit code is the same on both screens, then accept it on
   both.
5. Optional: in the menu bar popover, turn on **Touch, Pencil & Keyboard** (or configure shortcuts in **Settings › Input**).
6. Optional: choose a **Display Space** (`Larger`, `Default`, `More`, `Most`) and **Quality** preset (`Balanced`, `Pro`, `Ultra`).

Audio and Touch ID / Face ID install from **Settings…**. Each button opens
Terminal and asks for your admin password once.

- **Audio:** **Settings › Audio › Install Audio Driver** (follows the 3-step
  Quick Audio Setup checklist, automatically strips quarantine, and lets you
  switch output to **iPad Speaker** in one click).
- **Touch ID / Face ID:** first tap **Controls › More › Enroll** on the
  connected iPad, then **Settings › Biometrics & Security › Install Touch ID**.

Each section also has **Uninstall**, which removes its part and, for Touch ID,
restores the macOS rules. Uninstall both before you delete the app.

## How it works

```
Mac (WiredDisplayHost)                              iPad (WiredDisplay)
CGVirtualDisplay ─► ScreenCaptureKit ─► VideoToolbox HEVC ─┐
CoreAudio loopback ───────────────────────────────────────┤  usbmuxd over USB‑C,
CGEvent injection ◄── touch · keys · trackpad · gestures ──┤  or local Wi‑Fi;
OBS Virtual Camera ◄── iPad camera (H.264) ────────────────┤  encrypted, framed
                                                           └─► VideoToolbox decode ─► Metal
```

| Path | What's there |
|---|---|
| `macOSHost/Host` | Menu-bar popover, native Settings window, display, capture, encoder, input injection, audio bridge, Touch ID / SSH-agent bridge, clipboard & file sync |
| `macOSHost/Display/CVirtualDisplay` | Objective-C shim for the private `CGVirtualDisplay` API. It is resolved at runtime and fails closed. |
| `iPadOSClient/WiredDisplayClient` | iPad app (SwiftUI and UIKit) |
| `Shared/` | Swift packages for the protocol, session crypto, usbmux, transport, video, geometry and audio |
| `MacVirtualDevices/` | The audio driver (AudioServerPlugIn), and the Touch ID / Face ID PAM module and authorization plug-in |
| `Tests/Unit` | Unit tests. Run them with `swift test` or `scripts/verify.sh`. |
| `docs/` | Decisions, change log, bug log, risks and the capability matrix |

## Limitations

- **Private and undocumented APIs.** `CGVirtualDisplay` and the trackpad
  gesture event layout are not public. A future macOS release may break
  them. The app is not sandboxed and not notarized (ad-hoc signed).
- **Three- and four-finger trackpad swipes** stay with iPadOS and never reach
  the app.
- **After a Mac reboot**, the iPad sometimes does not show up on USB until the
  cable is unplugged for about 10 seconds and plugged back in. This is
  platform behaviour (BUG‑037).
- **Free Apple ID signing** expires after 7 days. Re-sign with the bundled
  SignRelay app (or AltStore / SideStore for automatic renewal).
- **Older iPads** may not decode 4:4:4 or 10-bit video, or not fast enough.
  If an iPad keeps failing or falling behind, the Mac drops to 4:2:0 and
  then to 8-bit for that iPad automatically, and shows the limit in
  **Settings › Display**. Only an iPad Air 13″ (M2) has been tested.
- **The iPad cannot wake a sleeping Mac.** During system sleep the Mac app
  and the USB connection are frozen, so wake it with its own keyboard or
  mouse. Turn on **Keep the Mac awake** to keep it from sleeping on its own
  while an iPad is connected. Display sleep and the screensaver can be
  woken from the iPad.

## License

WiredDisplay is free software, released under the
[GNU General Public License v3.0](LICENSE). You may use, study, share and
modify it. If you distribute a modified version, it must also be under the
GPL-3.0, with its source available.

## Status

This is a personal project, tested on one Mac mini with an iPad Air 13″ (M2).
Design notes are in [docs/DECISIONS.md](docs/DECISIONS.md), and the history of
changes is in [docs/CHANGELOG.md](docs/CHANGELOG.md). Raw hardware test logs
are kept out of this repository.

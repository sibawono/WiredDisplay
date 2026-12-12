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
  <a href="https://github.com/sibawono/WiredDisplay/releases/latest"><strong>⬇ Download Mac App (DMG)</strong></a>
  &nbsp;·&nbsp;
  <a href="#install">Install Guide</a>
  &nbsp;·&nbsp;
  <a href="docs/share/PANDUAN-INSTALASI.txt">Install Guide (EN / ID)</a>
  &nbsp;·&nbsp;
  <a href="SECURITY.md">Security</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/sibawono/WiredDisplay/discussions">Discussions</a>
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/Jv2ZT4GU">
    <img src="docs/images/testflight-badge.png" width="180" alt="Download WiredDisplay for iPad on TestFlight">
  </a>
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
  - the optional extras: the audio driver, Touch ID / Face ID, and the native
    **WiredDisplay Camera** extension.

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
  audio driver, installed via a signed macOS `.pkg` (**Installer.app**) from
  **Settings › Audio** with a 3-step **Quick Audio Setup** checklist (driver
  install, Microphone permission check, and 1-click **Switch to iPad Speaker**).
  When the driver is installed or updated, audio reconnects automatically.
  **Both Speakers** plays on the Mac and the iPad together, in sync.
- **iPad camera as a Mac webcam.** The front camera, with Center Stage where
  the iPad supports it, appears natively in video-call apps as **WiredDisplay
  Camera** via the built-in macOS Camera System Extension (`CMIOExtension`) —
  no third-party software required. Tested in FaceTime, Zoom, Microsoft Teams,
  WhatsApp, and Google Meet. It is off until you turn it on.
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
  - Four-finger tap anywhere: open or close the iPad Controls panel (works even
    when the floating Controls button is hidden).
- **Clean Display Mode.** Hide the floating Controls button on the iPad from
  Mac **Settings › Display** for a completely unobstructed screen. Tap with
  **4 fingers** anywhere on the iPad to summon Controls anytime, and the button
  reappears automatically when disconnected.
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
  - Every session — over both **USB‑C** and **Wi‑Fi** — uses an Ed25519 / X25519
    handshake and AES‑256‑GCM encryption.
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
- Xcode 16 or later (only if building from source).

## Install

### Install via Homebrew (Mac host)

```bash
brew install --cask sibawono/tap/wireddisplay
```

Then install the WiredDisplay iPad app via [TestFlight](https://testflight.apple.com/join/Jv2ZT4GU).

### Download from GitHub Releases

Download the latest release from [Releases](https://github.com/sibawono/WiredDisplay/releases):
- **`WiredDisplay-<version>.dmg`**: contains `WiredDisplayHost.app` (signed with an Apple Developer ID and notarized by Apple). The app bundles the optional signed Audio Driver `.pkg`, the native **WiredDisplay Camera** System Extension, and Touch ID / Face ID modules — all managed from **Settings…**.

#### 1. Install on Mac
1. Open `WiredDisplay-<version>.dmg` and drag **`WiredDisplayHost.app`** into `/Applications` (must be in `/Applications` so macOS allows the built-in **WiredDisplay Camera** System Extension).
2. Open **`WiredDisplayHost.app`** from Applications. Release builds are signed and notarized by Apple — no Gatekeeper workarounds needed. It runs in the menu bar.
3. The **Setup Assistant** opens on first launch. Choose your connection mode (USB‑C is recommended) and allow **Screen Recording** (plus **Accessibility** if you want touch, Apple Pencil, or keyboard input). Optional extras — Audio Driver, **WiredDisplay Camera**, and Touch ID / Face ID — can be installed immediately or skipped and configured later in **Settings…**.

#### 2. Install on iPad (TestFlight)

<p>
  <a href="https://testflight.apple.com/join/Jv2ZT4GU">
    <img src="docs/images/testflight-badge.png" width="170" alt="Download WiredDisplay for iPad on TestFlight">
  </a>
</p>

1. Install Apple's **TestFlight** app from the App Store on your iPad.
2. Open [https://testflight.apple.com/join/Jv2ZT4GU](https://testflight.apple.com/join/Jv2ZT4GU) on your iPad and tap **Install**.

[docs/share/PANDUAN-INSTALASI.txt](docs/share/PANDUAN-INSTALASI.txt) is the full bilingual step-by-step guide (English & Bahasa Indonesia).

### From source

```bash
# Mac host: builds, signs and installs /Applications/WiredDisplayHost.app
scripts/build-host-app.sh
open /Applications/WiredDisplayHost.app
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

Optional extras install directly from **Settings…**:

- **Audio:** **Settings › Audio › Install Audio Driver…** launches the signed
  macOS Installer (`.pkg`) via **Installer.app** and guides you through the
  3-step Quick Audio Setup checklist.
- **Camera:** **Settings › Camera › Install Camera Extension** installs the
  native **WiredDisplay Camera** System Extension (`CMIOExtension`) and prompts
  you to enable it in **System Settings › General › Login Items & Extensions ›
  Camera Extensions**.
- **Touch ID / Face ID:** first tap **Controls › More › Enroll** on the
  connected iPad, then **Settings › Biometrics & Security › Install…** (opens
  Terminal once for your admin password).

Each section also has **Uninstall**, which removes its part and, for Touch ID,
restores the macOS rules. Uninstall them before you delete the app.

## How it works

```
Mac (WiredDisplayHost)                              iPad (WiredDisplay)
CGVirtualDisplay ─► ScreenCaptureKit ─► VideoToolbox HEVC ─┐
CoreAudio loopback ───────────────────────────────────────┤  usbmuxd over USB‑C,
CGEvent injection ◄── touch · keys · trackpad · gestures ──┤  or local Wi‑Fi;
WiredDisplay Camera ◄── iPad camera (H.264) ────────────────┤  encrypted, framed
                                                           └─► VideoToolbox decode ─► Metal
```

| Path | What's there |
|---|---|
| `macOSHost/Host` | Menu-bar popover, native Settings window, display, capture, encoder, input injection, audio bridge, Touch ID / SSH-agent bridge, clipboard & file sync |
| `macOSHost/Display/CVirtualDisplay` | Objective-C shim for the private `CGVirtualDisplay` API. It is resolved at runtime and fails closed. |
| `iPadOSClient/WiredDisplayClient` | iPad app (SwiftUI and UIKit) |
| `Shared/` | Swift packages for the protocol, session crypto, usbmux, transport, video, geometry and audio |
| `MacVirtualDevices/` | The audio driver (`AudioServerPlugIn`), native **WiredDisplay Camera** (`CMIOExtension`), and the Touch ID / Face ID PAM module and authorization plug-in |
| `Tests/Unit` | Unit tests. Run them with `swift test` or `scripts/verify.sh`. |
| `docs/` | Decisions, change log, bug log, risks and the capability matrix |

## Limitations

- **Private and undocumented APIs.** `CGVirtualDisplay` and the trackpad
  gesture event layout are not public. A future macOS release may break
  them. The Mac host is signed with an Apple Developer ID, hardened-runtime
  enabled, and notarized by Apple, but is **not App Sandboxed** (required for
  `usbmuxd`, `CGVirtualDisplay`, input injection, and the audio/biometric
  bridges).
- **Three- and four-finger trackpad swipes** stay with iPadOS and never reach
  the app.
- **After a Mac reboot**, the iPad sometimes does not show up on USB until the
  cable is unplugged for about 10 seconds and plugged back in. This is
  platform behaviour (BUG‑037).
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

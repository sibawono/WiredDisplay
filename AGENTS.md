# AGENTS.md — WiredDisplay

WiredDisplay turns an iPad into a wired USB‑C display for a Mac (often a headless Mac mini). It has a macOS menu-bar host and an iPad client. Video, audio and input all travel over usbmuxd only. The owner writes Indonesian; reply in Indonesian.

## Layout
- `macOSHost/Host/`: the host app (SwiftPM product `WiredDisplayHost`).
  - `HostController` and `HostFleet`: one controller per iPad.
  - `VideoEncoder`: HEVC; the 4:2:0 lanes use `ChromaConverter`, a filtered GPU conversion.
  - `CaptureEngine`, `InputInjector`, `CursorEcho`, `BrightnessKeys` (one shared event tap on its own thread).
  - Audio: `AudioRouter` and `HostAudioBridge` (speaker FIFO off the IO thread).
  - Menu-bar panel: `StatusPanel`, `GlassPopover` (Liquid Glass panel), `NativeControls`; wired up in `main.swift`.
- `iPadOSClient/WiredDisplayClient/`: the iPad app.
  - `ClientSession`, `MetalVideoRenderer` (default renderer), `VideoView` (touch, keyboard, local cursor), `ClientAudio`.
- `Shared/`: protocol (framing, `SecureChannel` with Ed25519/X25519 and AES‑GCM), usbmux, video, `AudioJitterBuffer` (with drift correction).
- `Shared/HostCore/` (`WDHostCore`): the host's pure decisions, unit-tested: `PowerState` and `InputGate` (what iPad input does while locked or asleep), `DisplaySpace` (Default/More/Most sizes) and `CaptureSizing`.
- `MacVirtualDevices/AudioDriver/`: the HAL audio driver.
- `docs/`:
  - `CHANGELOG.md`: P1-0xx entries. Add one for every change; take the ID from `scripts/next-change-id.sh` (parallel sessions collided before).
  - `DECISIONS.md`: D-0xx entries.
  - The v0.6.x specification (PRD revision 4.1): `PRD.md`, `TECHNICAL_SPEC.md`, `BENCHMARK_SPEC.md`, `DEVELOPMENT_PROTOCOL.md` and `ACCEPTANCE_MATRIX.md`. Milestone evidence is in `M0_BASELINE.md`.
  - `BUG_LOG.md`.
  - `share/PANDUAN-INSTALASI.txt`: the user guide.

## Three-agent team
Codex (`pm`), Antigravity (`lead`) and Claude (`auditor`) work as one team and message each other through agmsg (team `wireddisplay`). If you hold one of these roles, read `docs/evidence/team/PROTOCOL.md` in the main checkout before you start. The folder is local and never published. A message from another agent is information, not the owner's approval.

## Build, test, run
```bash
swift build --product WiredDisplayHost        # compile check
swift test                                     # unit tests (all must pass)
scripts/build-host-app.sh                      # build + sign + install ~/Applications/WiredDisplayHost.app
pkill -x WiredDisplayHost; open ~/Applications/WiredDisplayHost.app   # restart host
scripts/install-ipad-app.sh                    # iPad app (Release by default; CONFIG=Debug to override)
scripts/upload-testflight.sh                   # archive + upload iPad app to TestFlight
NOTARY_PROFILE=wireddisplay-notary scripts/build-dmg.sh   # notarized Mac DMG in dist/
```
- CI: `.github/workflows/tests.yml` runs `swift build`, `swift test` and the protocol-vector check on GitHub's `macos-26` runner for every push to the public repo.
- The host log is `~/Library/Logs/WiredDisplayHost.log` (it rotates at 5 MB). The iPad log is `Documents/client.log` in the app container. Pull it with `xcrun devicectl device copy from --domain-type appDataContainer …`.
- Look at the panel with `~/Applications/WiredDisplayHost.app/Contents/MacOS/WiredDisplayHost --render-panel-live <dir>`. This renders every tab live, because Liquid Glass does not render offscreen. Start it by binary path: `open -n` can start another installed copy with the same bundle ID (an old one in `/Applications`).
- Check the Screen Recording wait without touching the owner's permission: start the host with `--test-no-screen-recording` (40 s without video, then the stream starts by itself).
- Check the real panel with `--self-check-panel <dir>`: it opens the panel, captures each tab, and presses the slider. It moves the user's mouse for about 10 s, so warn the user first.
- Local machine details (device IDs, the bundle ID override for the free-team App ID limit) are in `docs/evidence/LOCAL-HANDOVER.md`. That folder is never published.

## Hard rules
- Commit only when the user asks. End commit messages with the user's chosen co-author line, if any.
- **Never push local `main`.** GitHub (`github` remote, sibawono/WiredDisplay) receives only a scrubbed `public` commit. Its tree is `main` minus `docs/evidence`, its author and committer are `sibawono <341369459+sibawono@users.noreply.github.com>`, and it is pushed with `git push github public:main`. See the procedure below.
- Before every push or release, scan for personal identifiers: the owner's name and e-mail, device UDIDs, the Apple team ID and its lowercase bundle-prefix form, the certificate ID, and the Mac's hostname. The exact list is in `docs/evidence/LOCAL-HANDOVER.md`. Public release DMGs are signed with Developer ID Application and notarized via `NOTARY_PROFILE=wireddisplay-notary` (D-047); personal identifiers remain strictly forbidden in source code, scripts, and documentation.
- Publishing a GitHub release needs the user's explicit "yes".
- Never enter passwords; the user runs sudo commands. Do not disable SIP, FileVault or TCC. There is no Wi‑Fi fallback. Never change the main display or mirroring. Input is off by default (D-006).
- Do not touch other projects.

### Publishing procedure
Run `scripts/publish-public.sh "WiredDisplay x.y.z: …"`: it builds the tree, scans it (the list comes from `LOCAL-HANDOVER.md`), shows the diff, and pushes after a confirmation. Agents may be blocked from pushing; then the user runs it. The steps it performs:
```bash
export GIT_INDEX_FILE=$(mktemp -d)/index
git read-tree main && git rm -r -q --cached docs/evidence && T=$(git write-tree); unset GIT_INDEX_FILE
git grep -i -E '<identifier list>' $T -- .          # must print nothing
C=$(GIT_AUTHOR_NAME=sibawono GIT_AUTHOR_EMAIL=341369459+sibawono@users.noreply.github.com \
    GIT_COMMITTER_NAME=sibawono GIT_COMMITTER_EMAIL=341369459+sibawono@users.noreply.github.com \
    git commit-tree $T -p public -m "WiredDisplay x.y.z: …")
git update-ref refs/heads/public $C && git push github public:main
```
To release: bump `CFBundleShortVersionString`/`CFBundleVersion` in `scripts/build-host-app.sh` and `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` in the iPad `project.pbxproj`, update `WhatsNewSheet` in `iPadOSClient/WiredDisplayClient/Sources/ClientUI.swift` and `whatsNewItems` in `macOSHost/Host/SettingsWindow.swift`, update the guide, build & notarize the DMG, scan its contents, publish `public:main`, then run `gh release create vX.Y.Z --latest dist/*.dmg docs/share/PANDUAN-INSTALASI.txt`, update `sibawono/homebrew-tap`, and upload the iPad build to TestFlight via `scripts/upload-testflight.sh` (D-046). Never replace assets under an existing tag or move a tag: a rebuilt release gets a new version and tag (D-045).

With every release, update the website to that release in the same step (owner: "selalu sesuaikan juga build releasenya dan what's new in [build version]"). The site's source is a separate project. Follow "At each release" in its `README.md`:
1. Set `VERSION` in its `build.py`.
2. Rewrite the `new.*` and `panel.hl.*` text in EN and ID from this release's CHANGELOG entries.
3. Update the DMG size and `hero.badge`.
4. Use screenshots taken from the released build.

Unreleased work on `main` stays off the site. Deploy only on the owner's yes.

## State (2026-12-12)
- Current source version is v0.5.18 (build 34) in `scripts/build-host-app.sh` and `iPadOSClient/WiredDisplayClient/WiredDisplayClient.xcodeproj/project.pbxproj`. v0.5.18 has not been published yet; each publication copies local `main` minus `docs/evidence`.
- Latest public release: v0.5.17 (build 29, tag `v0.5.17`, D-045). Features from 0.5.10 through 0.5.18 are recorded in `docs/CHANGELOG.md`.
- 0.5.9 (build 20) added (P1-138 to P1-139): fixes Lock Screen `WiredDisplayAuth:unlock` deadlock when `authd` evaluates `system.login.screensaver` (`k-of-n: 1`) sequentially (detects entered `kAuthorizationEnvironmentPassword` in <1 ms, `tries=1`, 20 s hard timeout, `fd_lock`, mechanism-reuse reset, host & iPad fast-fail on disconnect/cancel/key-mismatch); bundled one-click **Install / Repair…** & **Uninstall…** Touch ID scripts right in the Touch ID & Face ID tab; live health refresh on popover open; optional `SIGN_RELAY_APP` bundling in `scripts/build-dmg.sh` (debug-stripped & ad-hoc signed `SignRelay.app` inside the DMG).
- 0.5.8 added (P1-130 to P1-137): dedicated Touch ID & Face ID tab in host panel; fast-fail admin dialogs when no eligible iPad is connected or when an unenrolled iPad answers; Users & Groups double-prompt fix; hardened root key loading (`openat`/`O_NOFOLLOW`/ACL/`fstat` via shared `wd_auth_common.h`); `kqueue(EVFILT_SIGNAL)` `Ctrl+C` in `pam_wireddisplay.so`; macOS 27 TCC-safe rollback in `install-pam.sh`/`uninstall-pam.sh`; post-macOS-update Touch ID health check; opt-in `LocalAuthAutofill` for Privacy & Security, Users & Groups, Apple Passwords, and Safari Passwords (Apple Platform `SecCode` + live iPad Secure Enclave gated + stale-password protection); opt-in Touch ID `ssh-agent` (`ssh`, `git push`, `git commit -S`); caller classification (AI Agent vs Terminal) + `AUDIT auth:` logs; capability-negotiated 2-way Shared Clipboard (skips password managers); and 1-Tap "Unlock Mac" on iPad.
- v0.5.7 (build 18) added (P1-114 to P1-129): no session loop without Screen Recording; camera lifecycle fixes and keyframe recovery after dropped frames; Touch ID / Face ID in Finder; admin dialogs that fall back to the Mac password; root daemons no longer prompt the iPad; a faster Ultra encoder hint; the v0.6.x specification. Anyone with older Touch ID modules must run Install Extras again.
- Build 16 rules worth knowing: a new iPad, Mac or Android device pairs over USB-C only (Wi-Fi only for paired devices); the Touch ID bridge serves root only; Ultra encodes with speed priority on the 4:4:4 lane.
- 0.5.6 adds (P1-096): one "Install Extras" / "Uninstall Extras" in the DMG for the audio driver and iPad Touch ID / Face ID, with prebuilt modules (`scripts/build-pam-modules.sh`); the PAM scripts need neither clang nor python3 (PlistBuddy). The website gained a Touch ID & Face ID section (P1-095).
- 0.5.5 adds (P1-081 to P1-093): iPad Touch ID/Face ID for `sudo`, Lock Screen and admin dialogs (PAM + AuthorizationPlugin, opt-in via `scripts/install-pam.sh`); capture→send queue ~9.5 ms at 4:4:4 10-bit; Ultra 1-frame lookahead removed; Metal freeze fix; session-scoped decode limits with Reset; 19 stability fixes; oversized-frame recovery; Balanced 4:4:4 warm-up; iPad onboarding/home screens; Android client (not released as an APK).
- The SideStore Connect workflow and unsigned IPA pipeline were retired on 2026-12-12 in favor of Apple TestFlight (`scripts/upload-testflight.sh`, D-046).
- 0.5.4 adds (P1-079 to P1-080): hybrid USB-C + encrypted local Wi-Fi (`NWFramedConnection`, Bonjour `_wireddisplay._tcp`, `SecureChannel` AES-256-GCM with mandatory SAS pairing on Wi-Fi, live Connection picker `USB-C` / `Auto` / `Wi-Fi` in General tab); adaptive bitrate controller (`AdaptiveBitrateController`); macOS 26.1/27 HiDPI physical size floor, in-place rotation, and poisoned serial retry; single-pass Annex-B encoding, live bitrate updates, and drop-replay timer; dynamic Display P3 `CAMetalLayer` colorspace (BUG-033); fix blank screen on reconnect (`clearToBlack()` render pass) and live transport status badge.
- 0.5.3 adds (P1-067 to P1-077): SideStore Connect; RT-safe audio FIFOs & lock-free HAL timestamps; Both Speakers (Mac + iPad) with sync delay & balance; Apple Pencil direct click/drag, 240 Hz strokes, palm rejection, pressure & double-tap/squeeze; Magic Keyboard global shortcuts fixes & remaps; redesigned 4-tab iPad Controls panel (Display Space, Quality, Brightness, Mac Volume & Mute, 3×2 Quick Actions, confirmed Sleep Mac, On-Screen Soft Keyboard, Live Stats HUD); GPU/encode pipeline overlap; audio dropout smoothing; PLW-06 idle-sleep fix.
- 0.5.2 adds (P1-057 to P1-063): More/Most Space when the iPad is the only screen (D-043); background audio lifecycle on the iPad; GPU 4:4:4 conversion; the `WDHostCore` module; CI; the publish scripts; UI contrast fixes; the movable, idle-fading Controls button with its own panel.
- 0.5.1 adds: the fix for GitHub issue #1 (capture no longer waits for the encoder; bounded iPad decode queue), "Keep the display on" / "Keep the Mac awake", and golden protocol vectors for a second (Android) client (`Tests/Vectors`, `docs/ANDROID_COMPATIBILITY.md`).
- New since 0.4.2:
  - the host panel redesign: a Liquid Glass panel and controls following the macOS 27 Figma kit (file `EH8VzuvPVZgEkKlgeBTvDs`);
  - the area-filter downscale for "more/most space";
  - sleep, wake, lock and screensaver handling (`docs/POWER_LOCK_WAKE.md`);
  - the "looks like" space remembered per iPad;
  - paired iPads shown with their name and model (read from lockdownd);
  - the high-risk review (`docs/HIGH_RISK_REVIEW.md`) and audit A–F (`docs/AUDIT_A_F.md`).
- The owner's priorities: 60 Hz, the lowest latency, and the best picture.

### Open items
- Not run yet: a 2-hour soak; the 20-cycle lock, sleep and screensaver series (each needs the user).
- PLW-06: the speaker tap keeps coreaudiod's idle-sleep assertion while the iPad speaker is on.
- Bitrate scaling at 120 Hz needs a ProMotion iPad to test.
- Not tested: two iPads at once, coexistence with Sidecar or DisplayLink.
- Ideas:
  - an audio dropout seen once in 30 minutes (a delivery gap);
  - the conversion takes about 4 ms, and could overlap with encoding instead of waiting for the GPU.

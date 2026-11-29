# WiredDisplay v0.6.x: Technical Specification

Revision 4.1, 2026-11-29. Document 2 of 5 (see `PRD.md`). This file is the authoritative definition of the ARCH, TECH, CAM, AUD, LIFE, SEC, RES, UX, DEV and RND requirements. Measurement boundaries (D0–D14, C0–C10) are defined in `BENCHMARK_SPEC.md`.

## 1. Architectural approach

Keep the existing architecture unless measured evidence justifies a change. The paths below describe responsibilities, not mandatory new layers.

**Display path:**
1. Virtual display (`VirtualDisplayController`, `CVirtualDisplay` shim), WindowServer.
2. ScreenCaptureKit (`CaptureEngine`).
3. GPU processing (`ChromaConverter`).
4. VideoToolbox encoder (`VideoEncoder`).
5. Media scheduling (`SendScheduler`), over USB-C (usbmuxd) or authenticated Wi-Fi.
6. Client receiver (`ClientSession`).
7. VideoToolbox decoder.
8. Metal renderer (`MetalVideoRenderer`) with presentation scheduling.
9. Physical panel.

**Reverse camera path:**
1. iPad camera via AVFoundation (`ClientCamera`), encoded with VideoToolbox H.264.
2. Reverse media transport (stream `.camera`).
3. Mac decoder (`CameraBridge`), producing IOSurface-backed pixel buffers.
4. Pixel transfer only when needed.
5. Direct OBS CoreMediaIO sink, in OBS's signed Camera Extension.
6. A macOS camera consumer.

**Audio paths:**
- Mac output → `AudioRouter`/`HostAudioBridge` or the "iPad Speaker" HAL device → transport → iPad playback (`ClientAudio`).
- iPad microphone → reverse transport → the "iPad Microphone" HAL device on the Mac.

**Input path:** physical input → client event processing (`VideoView`) → prioritized transport → host injection (`InputInjector`) → the macOS app responds.

**Shared orchestration** (`HostController`, `HostFleet`, `WDHostCore`):
- sessions and capability negotiation;
- transport scheduling;
- device identity and authorization;
- lifecycle, resource coordination and diagnostics.

## 2. System invariants

| ID | Invariant |
|---|---|
| ARCH-001 | Every media and control operation belongs to a valid session. |
| ARCH-002 | Obsolete callbacks cannot reactivate stopped subsystems. |
| ARCH-003 | Queues, retained resources and retry mechanisms stay bounded. |
| ARCH-004 | Frame disposal preserves codec integrity, or deliberately restores it. |
| ARCH-005 | Media traffic cannot starve input and control traffic indefinitely. |
| ARCH-006 | The camera and microphone start only with appropriate authorization. |
| ARCH-007 | Resource cleanup is deterministic across supported lifecycle transitions. |
| ARCH-008 | Unsupported capabilities degrade gracefully. |
| ARCH-009 | Protocol compatibility is preserved unless an approved migration needs otherwise. |
| ARCH-010 | Platform security stays intact. |
| ARCH-011 | Concurrent peripheral operation is measured. |
| ARCH-012 | Internal submission is not physical presentation. |
| ARCH-013 | Material optimizations need reproducible evidence. |
| ARCH-014 | Working functionality does not regress without approval. |

## 3. Display performance engine

| ID | Requirement |
|---|---|
| TECH-001 Virtual display correctness | <ul><li>Audit:<ul><li>display creation and removal, and persistent identity;</li><li>main-display assignment;</li><li>logical vs backing resolution, refresh rate, color space and orientation;</li><li>placement and headless behavior;</li><li>multiple displays and WindowServer resource lifetime.</li></ul></li><li>Identify public, private and unsupported APIs. For the existing private `CGVirtualDisplay` use, document the compatibility risk and keep a graceful failure path. Do not expand private-API use without demonstrated necessity.</li></ul> |
| TECH-002 Capture | <ul><li>Audit the real ScreenCaptureKit implementation:<ul><li>delivery cadence and callback latency;</li><li>frame completeness, status and timestamps;</li><li>pixel format and color metadata;</li><li>queue depth;</li><li>idle, configuration-change and restart behavior.</li></ul></li><li>Keep three things apart: the framework queue depth, the app's pending frames, and GPU or encoder in-flight work. Verify the SDK's supported queue limits.</li><li>Do not blindly cut the queue depth. `minimumFrameInterval` is not a guaranteed delivery rate.</li><li>Preserve the asynchronous capture work.</li></ul> |
| TECH-003 Bounded frame scheduling | <ul><li>Measure queue occupancy, frame age, and encoder, transport, decoder and presentation backlog, plus disposals.</li><li>Use latest-frame-wins only where safe, and never discard encoded reference frames arbitrarily.</li><li>Provide dependency-aware disposal, resynchronization and rate-limited recovery-frame requests. Prevent unbounded latency growth.</li></ul> |
| TECH-004 GPU and memory | <ul><li>Audit:<ul><li>IOSurface, CVPixelBuffer and pools, CVMetalTextureCache and Metal textures;</li><li>GPU scaling and color conversion;</li><li>buffer ownership and command-buffer lifetime;</li><li>CPU readback, synchronization and intermediate allocations.</li></ul></li><li>Remove copies and conversions where measured, and avoid synchronous GPU waits.</li><li>Zero-copy is a goal, not an assumed property; IOSurface sharing on one device is not zero-copy across devices. Trace the actual ownership.</li></ul> |
| TECH-005 Hardware encoding | <ul><li>Verify:<ul><li>actual hardware acceleration;</li><li>codec, profile, level, chroma format and bit depth;</li><li>the real-time setting, reordering and lookahead;</li><li>rate control, keyframes and buffering;</li><li>failure recovery.</li></ul></li><li>Check the VideoToolbox return statuses, and investigate the supported low-latency configurations.</li><li>Do not assume identical support across H.264/HEVC, 4:2:0/4:4:4 and 8/10-bit. Preserve the presets that work.</li></ul> |
| TECH-006 Pipeline overlap | <ul><li>Audit the existing concurrency across capture, GPU, encoder and transport.</li><li>Measure GPU and encoder time, in-flight work, utilization, frame age and contention.</li><li>Preserve the overlap gains, and avoid concurrency that adds latency or memory pressure.</li></ul> |
| TECH-007 Decoder | <ul><li>Verify:<ul><li>hardware decode;</li><li>parameter sets and the format-description lifecycle;</li><li>rebuilds and callback order;</li><li>output format, retention and queue bounds;</li><li>recovery frames, resolution and orientation changes;</li><li>cancellation.</li></ul></li><li>No obsolete frame may cross a session generation. Avoid needless decoder rebuilds.</li></ul> |
| TECH-008 Metal rendering | <ul><li>Audit:<ul><li>CAMetalLayer, and drawable acquisition and lifetime;</li><li>the texture cache and GPU scheduling;</li><li>chroma sampling, scaling filters and color space;</li><li>local cursor composition and presentation feedback.</li></ul></li><li>Neither Metal nor AVSampleBufferDisplayLayer is assumed better. Compare them under matched conditions only when a deficiency is shown.</li></ul> |
| TECH-009 Frame pacing | <ul><li>Frame pacing is a primary requirement. Measure:<ul><li>unique presented FPS and the presentation-interval distribution;</li><li>missed opportunities and repeated frames;</li><li>frame age and drawable starvation;</li><li>jitter and sustained latency growth.</li></ul></li><li>Investigate CAMetalDisplayLink and MTLDrawable presentation feedback, checking OS availability (D-042 records an earlier attempt).</li><li>Keep GPU completion, drawable presentation, panel scanout and pixel response apart.</li><li>Optimize real scrolling and window movement, not average FPS.</li></ul> |
| TECH-010 Refresh rate | <ul><li>First priority is steady 60 Hz on the reference iPad Air. Higher rates only where the whole pipeline and the panel support them.</li><li>Validate unique presented frames. A virtual display advertising 120 Hz is not 120 FPS.</li><li>Never force a higher rate at the cost of reliability or thermal stability.</li></ul> |

## 4. Retina, HiDPI and visual fidelity

| ID | Requirement |
|---|---|
| TECH-011 Retina pipeline | <ul><li>Keep seven resolutions apart: logical, WindowServer backing, capture, encoder input, encoded stream, decoder output and physical panel. Verify the real value of each.</li><li>Reference iPad: 1366 × 1024 points at 2× is 2732 × 2048 backing pixels.</li><li>A preset label proves nothing about HiDPI.</li></ul> |
| TECH-012 Supersampling | <ul><li>Preserve and improve HiDPI across Larger Text, Default, More Space, Most Space and supported custom sizes.</li><li>Investigate BetterDisplay-style supersampling. Illustrative 2× backings: 1200×900→2400×1800, 1366×1024→2732×2048, 1600×1200→3200×2400, 1920×1440→3840×2880. These are examples, not preset definitions; `DisplaySpace` holds the real ones.</li><li>Evaluate GPU downsampling to the panel size: measure text sharpness, fine lines, GPU cost, memory, latency and thermals.</li><li>Do not send oversized frames when validated host-side scaling gives equal quality.</li></ul> |
| TECH-013 Chroma fidelity | <ul><li>Verify 4:4:4 and 4:2:0 end to end: source, conversion, encoder input, encoded chroma, decoder output, renderer sampling and final presentation.</li><li>A preset label does not prove end-to-end 4:4:4. Test with colored text and fine chroma patterns.</li><li>Adaptive chroma transitions are allowed only if decoder integrity and visual stability hold.</li></ul> |
| TECH-014 Bit depth and color | <ul><li>Audit:<ul><li>8/10-bit processing;</li><li>sRGB and Display P3;</li><li>primaries, transfer and matrix;</li><li>full vs video range;</li><li>Metal texture formats, the CAMetalLayer color space and metadata.</li></ul></li><li>Keep internal, encoded, decoded and panel bit depth apart. 10-bit is not HDR.</li><li>Use controlled patterns and calibrated equipment where available.</li></ul> |
| TECH-015 Visual quality | <ul><li>Evaluate:<ul><li>text, fine lines, gradients, chroma edges and photos;</li><li>motion;</li><li>compression and scaling artifacts, color shifts and banding.</li></ul></li><li>Use PSNR, SSIM and color-difference metrics together with controlled visual comparisons. No single metric proves equivalence.</li></ul> |

## 5. Transport and session engine

| ID | Requirement |
|---|---|
| TECH-016 USB-C | <ul><li>Audit:<ul><li>discovery, connection and pairing;</li><li>the actual transport, effective throughput and framing;</li><li>outstanding writes, buffering and fragmentation;</li><li>head-of-line blocking and recovery.</li></ul></li><li>Nominal link speed is not app throughput. Attribute each limit to the cable, controller, OS, protocol, serialization or scheduling.</li><li>Keep plug-and-play after the initial setup.</li></ul> |
| TECH-017 Wireless | <ul><li>Keep Wi-Fi authenticated and encrypted. Audit:<ul><li>discovery, peer identity and key establishment;</li><li>encryption, message authentication and session binding;</li><li>congestion, latency, jitter and throughput;</li><li>network changes and recovery.</li></ul></li><li>Verify the security properties actually hold. Test under controlled conditions and document the limits under congestion.</li></ul> |
| TECH-018 Adaptive bitrate | <ul><li>Audit congestion detection, frame age, queue occupancy, encoder reconfiguration, quality transitions and recovery (`AdaptiveBitrateController`).</li><li>Use stable adaptation with hysteresis, and avoid oscillation. Measure the gain before adopting a change.</li></ul> |
| TECH-019 Unified media scheduling | <ul><li>Coordinate:<ul><li>display and camera video;</li><li>microphone and speakers;</li><li>keyboard, trackpad, mouse, touch and Pencil;</li><li>authentication and session control.</li></ul></li><li>Prioritize latency-sensitive input and control, keep audio continuous, and prevent starvation and unbounded growth.</li><li>Logical stream separation does not remove transport-level head-of-line blocking; measure real contention.</li></ul> |
| TECH-020 Transport transitions | <ul><li>Investigate switching between USB-C and Wi-Fi: preserve session and display state, and minimize visible interruption.</li><li>No "seamless switching" claim without physical validation.</li><li>No unauthorized camera or microphone reactivation during a transition.</li></ul> |
| TECH-021 Capability negotiation | <ul><li>Negotiate the actual:<ul><li>protocol version;</li><li>resolution and refresh rate;</li><li>codec, chroma format and bit depth;</li><li>input, camera, audio, authentication and transport capabilities.</li></ul></li><li>Keep supported backward compatibility and degrade gracefully. Never repurpose existing protocol fields incompatibly (golden vectors in `Tests/Vectors`).</li></ul> |

## 6. Native interaction engine

| ID | Requirement |
|---|---|
| TECH-022 Input responsiveness | <ul><li>Measure the whole path: physical input → client event → transport → host injection → app render → capture → encode → transport → decode → presentation.</li><li>Local-cursor responsiveness is not app responsiveness. Measure the real input-to-visible-response latency.</li></ul> |
| TECH-023 Local cursor | <ul><li>Validate:<ul><li>position, shape, visibility and hotspot;</li><li>coordinate conversion, Retina scale and orientation;</li><li>dragging and host reconciliation.</li></ul></li><li>Prevent duplicate cursors, drift, wrong hotspots and visible reconciliation jumps.</li></ul> |
| TECH-024 Touch and gestures | <ul><li>Validate tap, double tap, long press, drag, scroll, pinch, rotation, multi-touch, and momentum where supported.</li><li>Claim no native macOS touchscreen behavior beyond the implemented translation.</li></ul> |
| TECH-025 Keyboard and trackpad | <ul><li>Validate:<ul><li>Magic Keyboard and external keyboards;</li><li>trackpad and mouse;</li><li>modifiers, layouts, function keys, shortcuts and repeat;</li><li>click-drag and focus transitions.</li></ul></li><li>No stuck keys or modifiers after disconnect, sleep, backgrounding or session replacement.</li><li>Document the shortcuts that the OS reserves.</li></ul> |
| TECH-026 Apple Pencil | <ul><li>Validate direct positioning, click and drag, coalesced input, coordinate accuracy, palm rejection, orientation and Retina scale.</li><li>Pressure and tilt need end-to-end verification. iPadOS exposing the data is not support.</li></ul> |

## 7. Camera engine (build 17 amendment)

| ID | Requirement |
|---|---|
| CAM-001 Preserve the implementation | <ul><li>Build 17 already ships the iPad webcam: `ClientCamera.swift`, `CameraBridge.swift`, `FrameHeader.swift`, `Messages.swift`, plus the related session and UI files. Inspect the latest versions.</li><li>Preserve:<ul><li>AVFoundation capture and front-camera discovery;</li><li>Center Stage;</li><li>H.264 encode, reverse transport and VideoToolbox decode;</li><li>direct OBS CMIO publication.</li></ul></li><li>Never reimplement it from scratch.</li></ul> |
| CAM-002 Production backend | <ul><li>Keep the direct OBS CoreMediaIO sink as the preferred backend. It publishes through OBS's installed, signed Camera Extension without OBS Studio running.</li><li>Do not add OBS WebSocket, scenes, window capture or extra encode stages as default dependencies.</li><li>Public CMIO APIs give no stable contract for OBS's internal sink. Verify the provider identity, device UID, sink direction, formats, stream ownership, extension version, activation state and queue contract.</li><li>`7626645E-4425-469E-9D8B-97E0FA59AC75` is the OBS device UID, not the sink stream UUID. Verify identifiers against the installed extension and upstream source.</li></ul> |
| CAM-003 Lifecycle and authorization | <ul><li>Keep nine things apart: user intent, OS permission, pairing trust, camera-sharing authorization, session identity, and capture, encoder, decoder and publication state.</li><li>Pairing alone never grants camera access.</li><li>Investigate permission completion after a disable, disconnect, backgrounding or session replacement. Use generation-aware cancellation, so no stale callback or trailing frame reactivates capture or publication.</li><li>The user explicitly controls authorization and revocation.</li></ul> |
| CAM-004 Capture and Center Stage | <ul><li>Verify:<ul><li>the actual camera, format, resolution and frame rate;</li><li>the actual Center Stage state;</li><li>orientation, mirroring and color metadata;</li><li>interruptions, media-services reset and runtime-error recovery.</li></ul></li><li>Reference configuration: 1080p preferred with 720p fallback, 30 FPS, H.264, 6 Mbps, NV12 where supported.</li><li>A preference does not prove Center Stage is active. Do not assume TrueDepth exists on the iPad Air.</li></ul> |
| CAM-005 Pipeline performance | <ul><li>Audit:<ul><li>encoder return statuses and hardware acceleration;</li><li>in-flight work and reference-frame integrity;</li><li>reverse-transport congestion and decoder recovery;</li><li>IOSurface ownership, pixel transfer and pool behavior;</li><li>CMIO queue handling and publication timing.</li></ul></li><li>Preserve the verified direct forwarding, buffer reuse and transfer bypass.</li><li>Avoid NV12→BGRA only if the receiving backend accepts the alternative. Keep 6 Mbps until evidence supports a change.</li></ul> |
| CAM-006 OBS compatibility | <ul><li>Test:<ul><li>a fresh OBS install and extension approval;</li><li>OBS Studio closed and running;</li><li>extension restart, OBS update and extension upgrade;</li><li>a Mac restart and OBS uninstall;</li><li>several camera producers, existing OBS Virtual Camera ownership, and several WiredDisplay clients.</li></ul></li><li>Never silently take over another producer's session. Fail safely when the backend cannot be identified. Document the supported OBS versions.</li></ul> |
| CAM-007 App compatibility | <ul><li>Primary: FaceTime, Google Meet in Chrome and Safari, Zoom, WhatsApp desktop calls, and a minimal AVFoundation capture app.</li><li>Secondary: Microsoft Teams, Photo Booth, QuickTime, Firefox WebRTC, Slack Huddles, Discord.</li><li>Verify live video, not enumeration, and test FaceTime early. Meet working does not prove FaceTime or universal compatibility.</li><li>Record app, OS and provider versions with the results. An unsupported primary app needs documented limits and explicit scope approval.</li></ul> |
| CAM-008 Privacy and shutdown | <ul><li>Stop or securely suspend capture when sharing is disabled, authorization or permission is revoked, the session ends, an unsupported lifecycle state occurs, or a blocking backend failure occurs.</li><li>Keep the system privacy indicators. Investigate whether the third-party extension keeps the last frame.</li><li>Never record camera frames by default, and claim no control over downstream retention.</li></ul> |

### Mandatory camera audit register

These are source-derived investigation targets, not confirmed defects. The current classification is in `M0_BASELINE.md` §5.

| ID | Investigation |
|---|---|
| CAM-AUDIT-001 | VideoToolbox callback concurrency and mutable `CameraBridge` state |
| CAM-AUDIT-002 | Queue reentrancy, `stop()`, `queue.sync`, `deinit`, possible self-deadlock |
| CAM-AUDIT-003 | OBS provider identity, device selection, sink contract |
| CAM-AUDIT-004 | H.264 reference integrity under sender and receiver frame disposal |
| CAM-AUDIT-005 | Pending-frame accounting across dispatch, the decoder and retained buffers |
| CAM-AUDIT-006 | Capture timestamps, clock domains, publication timing, A/V sync |
| CAM-AUDIT-007 | Actual pixel-buffer allocation bounds (a pool's minimum count is not a ceiling) |
| CAM-AUDIT-008 | Fixed sample duration versus actual camera cadence |

Also investigate:
- permission completion after cancellation;
- encoder property return statuses;
- actual hardware codec selection;
- camera authorization independent of pairing;
- third-party provider ownership conflicts;
- mixed host/client protocol versions;
- the camera's effect on display latency and thermals.

## 8. Audio engine

| ID | Requirement |
|---|---|
| AUD-001 Existing architecture | <ul><li>Preserve the speaker and microphone features.</li><li>Audit:<ul><li>CoreAudio, the virtual devices and the HAL lifecycle;</li><li>capture and playback;</li><li>sample rate, channels and buffer duration;</li><li>FIFO ownership and clock domains;</li><li>routing and recovery.</li></ul></li></ul> |
| AUD-002 Real-time safety | <ul><li>No allocation, blocking locks, synchronous dispatch, network or file work, or logging in real-time callbacks. Preserve the RT-safe FIFOs.</li><li>Measure underruns, overruns, callback duration, latency and drift.</li></ul> |
| AUD-003 Routing and lifecycle | <ul><li>Validate:<ul><li>the iPad speakers and microphone;</li><li>Mac device switching, headphone and Bluetooth changes;</li><li>per-app routing;</li><li>sleep/wake and reconnection;</li><li>install and removal.</li></ul></li><li>Never permanently overwrite the user's audio preferences.</li></ul> |
| AUD-004 Audio quality | <ul><li>Measure latency, jitter, dropouts, drift, sample-rate conversion and quality.</li><li>Investigate echo cancellation and voice processing, and avoid processing twice. Validate real conferencing.</li></ul> |
| AUD-005 Camera and mic sync | <ul><li>Audit the camera and microphone timestamps and the host publication clocks.</li><li>Keep four kinds of sync apart: internal, device-boundary, app-observed and remote-conference.</li><li>Measure A/V skew with reproducible flash or clap tests. Avoid needless sync buffering.</li></ul> |

## 9. Headless operation and lifecycle

| ID | Requirement |
|---|---|
| LIFE-001 Headless | <ul><li>The iPad is the only monitor through the supported lifecycle. Audit:<ul><li>host startup, the LaunchAgent and login;</li><li>virtual display creation and discovery;</li><li>auto-reconnect and display restoration;</li><li>crash recovery.</li></ul></li><li>Ordinary use must not need a physical monitor. An HDMI dummy may be evaluated as an optional mechanism, never made mandatory without evidence.</li></ul> |
| LIFE-002 Startup boundaries | <ul><li>Keep apart: firmware, FileVault preboot, the login window, the authenticated session, screen lock, logout and restart.</li><li>User-space software cannot provide a display in preboot.</li><li>Never disable FileVault or require passwordless login. Document the supported boundaries (`POWER_LOCK_WAKE.md`).</li></ul> |
| LIFE-003 Sleep, wake, lock | <ul><li>Validate Mac and iPad sleep and wake, locking, display power, brightness and session restoration.</li><li>Prevent:<ul><li>black or frozen screens;</li><li>stale sessions and duplicate virtual displays;</li><li>stuck input;</li><li>unauthorized peripheral reactivation.</li></ul></li><li>Preserve the user's power settings.</li></ul> |
| LIFE-004 Failure isolation | <ul><li>Recover the smallest affected subsystem. A camera failure does not end the display; an audio failure does not destroy the virtual display.</li><li>Use bounded retries and deterministic cleanup, with no uncontrolled restart loops.</li></ul> |

## 10. Security and authentication

| ID | Requirement |
|---|---|
| SEC-001 Authentication audit | <ul><li>Audit:<ul><li>pairing and session identity;</li><li>the Touch ID workflows, the PAM module and the AuthorizationPlugin;</li><li>privileged communication and the password fallback;</li><li>install and removal.</li></ul></li><li>These are high-risk components.</li></ul> |
| SEC-002 Biometric authorization | <ul><li>Verify:<ul><li>LocalAuthentication result handling;</li><li>request freshness, session binding and replay prevention;</li><li>console-user validation;</li><li>cancellation, timeouts and prompt suppression;</li><li>the password fallback, lock screen and admin authorization.</li></ul></li><li>Never send biometric templates, and never present remote iPad authentication as native Mac Touch ID.</li><li>Never weaken legitimate authorization. Disable insecure paths until fixed.</li></ul> |
| SEC-003 Privileged components | <ul><li>Audit file ownership, permissions, executable integrity, installer authorization, privileged communication, upgrade, rollback and removal.</li><li>Never silently modify the authentication configuration. Privileged installs need appropriate authorization.</li></ul> |
| SEC-004 Transport security | <ul><li>Verify:<ul><li>device identity and pairing;</li><li>key establishment, encryption and message authentication;</li><li>nonce management and replay protection;</li><li>session separation and revocation.</li></ul></li><li>Use established cryptography, and claim no property without verification.</li></ul> |
| SEC-005 Protocol robustness | <ul><li>Validate:<ul><li>frame headers and payload bounds;</li><li>integer arithmetic;</li><li>stream IDs, control tags and session IDs;</li><li>message order and malformed media;</li><li>allocation and retry limits.</li></ul></li><li>Use deterministic malformed-input tests and fuzzing.</li></ul> |
| SEC-006 Privacy-preserving diagnostics | <ul><li>Never record screen contents, camera frames, microphone audio, keystrokes, credentials or secrets by default.</li><li>Use aggregate counters, timing metadata, non-sensitive errors and session-scoped IDs.</li><li>Recorded evidence uses synthetic or explicitly authorized content.</li></ul> |

## 11. Resource efficiency

| ID | Requirement |
|---|---|
| RES-001 Concurrent operation | <ul><li>Measure all of these running at once:<ul><li>display capture, GPU work and display encode/decode;</li><li>Metal rendering;</li><li>camera capture, encode, decode and CMIO publication;</li><li>microphone and speakers;</li><li>input and control.</li></ul></li><li>Investigate media-engine contention; hardware acceleration does not make concurrency free. Protect the primary display and input experience.</li></ul> |
| RES-002 CPU, GPU, memory | <ul><li>Measure:<ul><li>CPU, GPU and process memory;</li><li>IOSurface and pixel-buffer allocations, and retained textures;</li><li>in-flight media work;</li><li>threads, wakeups and main-thread blocking.</li></ul></li><li>No unbounded growth.</li></ul> |
| RES-003 Thermal and power | <ul><li>Measure:<ul><li>Mac thermals and the iPad's thermal state;</li><li>sustained performance;</li><li>charging, battery trend and USB power conditions;</li><li>the cost of brightness, Wi-Fi and the camera.</li></ul></li><li>Under thermal pressure, shed optional work before display and input. No guarantee of positive charging on every cable and port.</li></ul> |
| RES-004 Idle efficiency | <ul><li>Do less work while the display is static.</li><li>Verify the camera and microphone shut down when disabled, and avoid needless timers and polling.</li><li>Stay instantly responsive when activity resumes.</li></ul> |

## 12. User experience and compatibility

| ID | Requirement |
|---|---|
| UX-001 Existing interface | <ul><li>Keep the current design unless a usability problem is demonstrated.</li><li>Prioritize:<ul><li>simple connection and a clear connection state;</li><li>accurate display configuration and quality presets;</li><li>camera, audio, brightness and input controls;</li><li>recovery and actionable errors.</li></ul></li><li>Do not expose implementation settings.</li></ul> |
| UX-002 Capability-aware UI | <ul><li>Keep six states apart: supported, requested, active, unavailable, degraded and failed.</li><li>Never show requested configuration as confirmed runtime state.</li><li>Explain the permission, hardware, OS and dependency requirements.</li></ul> |
| UX-003 Diagnostics | <ul><li>Extend the Stats HUD with:<ul><li>transport, resolution, refresh and unique FPS;</li><li>codec, bitrate, chroma and bit depth;</li><li>timing boundaries, dropped frames and queue occupancy;</li><li>camera and audio state;</li><li>thermal state where available.</li></ul></li><li>Label estimates apart from measurements.</li></ul> |
| DEV-001 Multiple clients | <ul><li>Validate the independent display, session, input ownership, camera ownership, audio routing and resource allocation of each client.</li><li>One client may not control another's session. Define explicit policies for the shared Mac camera and audio.</li></ul> |
| DEV-002 Android | <ul><li>Audit the Android client and use platform-appropriate APIs. Keep a platform feature matrix (`ANDROID_COMPATIBILITY.md`).</li><li>Android never blocks the P0 macOS and iPadOS objectives.</li></ul> |

## 13. Comparative engineering and research

| ID | Requirement |
|---|---|
| RND-001 Reference investigation | <ul><li>Investigate public docs, licensed source and legitimately observable behavior from these references:<ul><li>Sidecar: integration, latency, transport, Retina, pacing;</li><li>Target Display Mode;</li><li>SideScreen: pipeline, responsiveness;</li><li>OpenDisplay: virtual display, encode, transport;</li><li>BetterDisplay: HiDPI, supersampling;</li><li>DeskPad: virtual displays;</li><li>Sunshine: capture, low-latency encode;</li><li>Moonlight: decode, render, presentation;</li><li>DisplayLink: software display;</li><li>OBS Studio: Camera Extension, CMIO;</li><li>TetherCam: camera interop.</li></ul></li><li>Sources: sidescreen.dev; github.com/peetzweg/opendisplay; github.com/obsproject/obs-studio; github.com/Kanevry/tethercam; Apple's ScreenCaptureKit, VideoToolbox, Metal, AVFoundation, CoreMediaIO, CoreAudio and SystemExtensions documentation.</li><li>Verify each reference's availability, relevance, licensing and current state. The list does not prove each one has a suitable implementation. Earlier work is in `research/v3/` (SideScreen `6ec6e317`, MIT; OpenDisplay `7f61aeb6`, GPL-3.0).</li></ul> |
| RND-002 Deliverables | <ul><li>For each relevant reference:<ol><li>state the question;</li><li>inspect the source or docs and record the exact version or commit;</li><li>identify the mechanism, compare it with WiredDisplay, and find the real gap;</li><li>form a testable hypothesis;</li><li>prototype in isolation where justified, and benchmark against the optimized production path;</li><li>recommend adopt, reject or investigate further.</li></ol></li><li>The comparative matrix has one row per reference with: mechanism, WiredDisplay equivalent, demonstrated gap, expected benefit, feasibility, platform limits, licensing, experiment, measured result and recommendation.</li><li>Do not merely summarize documentation.</li></ul> |
| RND-003 Sidecar and native limits | <ul><li>Sidecar is the competitive benchmark; a physical monitor is the native reference.</li><li>Assume no Apple-private entitlements or services, and no native DisplayPort input on the iPad's USB-C port.</li><li>Do not imitate unsupported hardware in app software. Use legitimate interoperability research only: no bypassing protections, no proprietary code.</li></ul> |
| RND-004 Raw pixel transport | <ul><li>Research only, and only when measurements show a codec or compression bottleneck.</li><li>Ideal payload at 2732 × 2048 and 60 FPS (excluding stride, padding, protocol, framing and sync):<ul><li>8-bit YUV 4:2:0: 4.03 Gbps;</li><li>packed 10-bit 4:2:0: 5.04 Gbps;</li><li>RGB24: 8.06 Gbps;</li><li>packed RGB30: 10.07 Gbps;</li><li>BGRA32: 10.74 Gbps.</li></ul></li><li>Measure app throughput instead of assuming nominal USB bandwidth; the measured usbmuxd figure was up to 1,386 Mbit/s per direction (R-05).</li></ul> |
| RND-005 Differential framebuffer | <ul><li>Investigate lossless or near-lossless changed-region transmission for static desktops, text and sparse updates.</li><li>Measure change detection, compression, reconstruction, sync, recovery, memory and motion-heavy behavior. Do not assume it beats hardware encoding.</li></ul> |
| RND-006 Hybrid media | <ul><li>Investigate combinations of hardware encoding, lossless or high-fidelity updates, region-specific quality and adaptive chroma.</li><li>Evaluate transition complexity, decoder integrity, cost and artifacts. Adopt only on reproducible advantage.</li></ul> |
| RND-007 Standalone camera backend | <ul><li>Research legitimate alternatives to OBS: no paid membership for the intended workflow, normal macOS security, legitimate signing, valid entitlements, user-approved activation and broad app compatibility.</li><li>Cover CMIO Camera Extensions, Personal Team limits, System Extension signing, App Groups, and signed third-party providers.</li><li>A third party's signed extension does not mean WiredDisplay can sign or redistribute an equivalent. Keep the OBS backend unless a demonstrably better legitimate alternative exists.</li></ul> |

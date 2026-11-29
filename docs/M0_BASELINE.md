# Milestone 0 (v0.6.0): Baseline Certification Report

Date: 2026-11-29. Specification: PRD revision 4.1 (`PRD.md` and its four companion documents). Results use the classes in DEVELOPMENT_PROTOCOL §10. Findings are labelled confirmed, reproduced, potential, hypothesis, limitation, resolved or N/A, and verified results are kept apart from hypotheses and plans.

## 1. Baseline and provenance

| Item | Value |
|---|---|
| Selected baseline (source) | Local `main` `5a55114`, which is public `main` `c709865` (scrubbed tree; build 17 code in public `4eb4823`) |
| Candidate | Working tree on `main`, uncommitted: P1-114 to P1-119 (2026-11-29 audit fixes) and P1-120 (this milestone) |
| Host build in source | 0.5.6 (17), from `scripts/build-host-app.sh` |
| iPad build in source | `CURRENT_PROJECT_VERSION = 17` |
| Installed host (dev) | `~/Applications/WiredDisplayHost.app` 0.5.6 (17) |
| Installed host (stale) | `/Applications/WiredDisplayHost.app` 0.5.6 (15), audit 2026-11-29 #12 (owner action) |
| Other worktree | `.claude/worktrees/android-wired-display-setup-6f5475` (branch `claude/android-wired-display-setup-6f5475`, `7a65fe0`): untouched |
| Broken refs | `refs/heads/{main,public,feat/android-client} 2` and `refs/remotes/github/main 2`: duplicate-name refs (Finder/iCloud copies). Harmless to builds but make `git fetch` fail. Not touched; owner decision. |
| Release v0.5.6 assets | DMG `fc251e0c…0706` (1,357,172 B), IPA `dc169f37…ceec` (879,562 B), updated 2026-11-28 13:49 UTC. They match `dist/` byte for byte (SHA-256). |
| **Provenance gap (REL-002)** | Tag `v0.5.6` points to `261dc81` (the build 15 source), while its assets are build 17 (source `4eb4823`). **Owner decision (2026-11-29): the tag is not rewritten; the next release gets a new tag.** |
| **Claim gap (CAM-007), resolved** | The release body names Google Meet, Zoom, Teams and FaceTime. The owner has tested FaceTime, Zoom, Teams and WhatsApp desktop calls with live video, and they work. Google Meet in Chrome was reported working earlier, so the claim holds. App versions were not recorded. |

### Reproduced on this Mac (2026-11-29)

- **Host build:** `swift build --product WiredDisplayHost` is clean, with no warnings.
- **Tests:** `swift test` runs 212 tests with 0 failures: 208 existing (matching the 2026-11-29 audit) plus 4 new `ReferenceChainGateTests`.
- **iPad build:** `xcodebuild -scheme WiredDisplayClient -destination generic/platform=iOS` (Debug, unsigned) reports BUILD SUCCEEDED.
- **Hardware:** Mac mini Mac18,5 (M6) running macOS 27.2 with Xcode 27.2, and an iPad Air 13-inch M2 (iPad14,10), connected over USB-C and streaming during the run (host log active).

## 2. Requirement reconciliation

- **No Revision 3.0 PRD in the workspace.** The repository has no PRD, technical spec or acceptance matrix from revision 3.0. Its nearest predecessors are:
  - `research/v3/`: the V3 comparative engineering research, branch `v3-comparative-engineering` from `de29a51`, 0.5.3 build 12. Its stages 0–15 are DONE; its queue items Q-01 to Q-08 shipped in 0.5.4 (P1-079, P1-080). `BENCHMARKS.md` "post-optimization" was never filled in.
  - `CAPABILITY_MATRIX.md` (R-xxx IDs, updated 2026-11-16), `RISKS.md` (R-01 to R-19), `FEASIBILITY.md` (E-xx), `IMPROVEMENTS.md` (IMP-xx) and `DECISIONS.md` (D-xxx).
- **No silent removal.** Revision 4.1 removes none of the approved requirements in those files. Old IDs keep their meaning; the new IDs (TECH, CAM, AC…) are new namespaces and none is repurposed.
- **Conflicts found:**

| Old record | Conflict with the current state | Resolution |
|---|---|---|
| R-CAM-01 / R-09 "BLOCKED: paid membership" | Build 17 publishes through OBS's own signed Camera Extension sink; WiredDisplay needs no system-extension entitlement | Superseded for the OBS route (CAM-002). RND-007 keeps the standalone backend open. R-09 stays true for WiredDisplay's *own* extension. |
| R-VID-02 "AVSampleBufferDisplayLayer, no Metal yet" | `MetalVideoRenderer` is now the default | Stale row; Metal has been the default since 0.5.x |
| R-INP-03 Pencil "RESEARCH" | Pencil implemented in 0.5.3 (P1-067 to P1-077) | Stale row; now implemented, partially verified |
| `CAPABILITY_MATRIX.md` as a whole | Dated 2026-11-16 (Phase 0) | §3 below is the current inventory; refresh the old matrix only on request (no duplicate documents) |

## 3. Capability inventory (PRD §7)

Each row cites its evidence: hardware use (HW), unit tests (UT), the host log (LOG), or the developer's report only (DEV).

| Capability | Classification | Evidence |
|---|---|---|
| Virtual display creation (private `CGVirtualDisplay`) | Implemented, verified | HW daily: headless Mac with 2732×2048 panel (LOG) |
| ScreenCaptureKit capture | Implemented, verified | LOG |
| VideoToolbox encode / decode | Implemented, verified | UT `CodecRoundTripTests`; LOG |
| Metal rendering (default) | Implemented, partially verified | HW; pacing not measured |
| Retina / HiDPI, More / Most Space | Implemented, partially verified | UT `DisplaySpace`; D-043; resolution chain not traced (AC-014) |
| 4:4:4, 10-bit | Implemented, partially verified | LOG `4:4:4/10`; BENCH-M0-02; end-to-end chroma not verified |
| Display P3 | Implemented, partially verified | BUG-033 fix; sRGB is the default |
| GPU chroma conversion | Implemented, verified | IMPROVEMENTS (p50 3.6 ms), LOG convert p50 2–4 ms |
| Asynchronous capture, GPU/encoder overlap | Implemented, partially verified | P1-057/P1-073; no A/B in M0 |
| Bounded media queues | Implemented, verified (unit) | UT `SendSchedulerTests`; P1-092 |
| Adaptive bitrate | Implemented, partially verified | UT; Wi-Fi only; not measured |
| Local cursor | Implemented, partially verified | HW |
| Orientation changes | Implemented, unverified (M0) | P1-079 in-place rotation |
| ProMotion / 120 Hz | Implemented, unverified on ProMotion | D-036; forced 120 on a 60 Hz panel only |
| Multiple iPads | Implemented, unverified | Two iPads never run |
| USB-C transport | Implemented, verified | E-05 HW; daily use |
| Authenticated encrypted Wi-Fi, pairing | Implemented, partially verified | UT `SecureChannelTests`; P1-100 (new pairing over USB-C only) |
| Reconnection / session restore | Implemented, partially verified | LOG; no 100-cycle run |
| Touch, keyboard, trackpad, mouse, shortcuts | Implemented, partially verified | UT + HW; latency not measured |
| Apple Pencil (direct, pressure, double-tap) | Implemented, partially verified | DEV + HW use; pressure end to end not verified |
| Pinch / rotation gestures | Implemented, unverified | — |
| Mac audio to iPad speakers; iPad mic to Mac | Implemented, verified | R-AUD-01/02 HW |
| Virtual audio devices, RT FIFOs | Implemented, verified | HAL driver installed; P1-067 |
| Front camera, Center Stage, H.264 reverse stream | Implemented, partially verified | DEV (Google Meet); Center Stage state not verified (CAM-004) |
| OBS CMIO sink with OBS closed | Implemented, partially verified | DEV |
| Camera controls (Mac and iPad) | Implemented, partially verified | P1-115/P1-118 |
| Headless operation | Implemented, verified within the user session | HW; preboot unsupported (R-DIS-04b) |
| Sleep / wake / lock / keep-awake | Implemented, partially verified | `POWER_LOCK_WAKE.md`; 20-cycle series not run |
| Brightness | Implemented, partially verified | HW |
| PAM / AuthorizationPlugin, Touch ID | Implemented, partially verified | P1-081–P1-110, P1-117; build 16 plugin installed here (audit #6) |
| DMG / IPA, Extras install and remove | Implemented, verified | Releases 0.5.5/0.5.6; Install Extras run on this Mac |
| Android client | Experimental | Not released as an APK |
| SideStore Connect distribution | Unsupported (for now) | Workflow disabled: 404, no org access |

## 4. Architecture and instrumentation inventory

- **Host modules** (`macOSHost/Host/`):
  - `HostFleet` (one controller per iPad, shared `CameraBridge` and `AudioRouter`) and `HostController` (session, control, streams);
  - `CaptureEngine`, `ChromaConverter`, `VideoEncoder` (lanes: 4:2:0 low-latency RC; 4:4:4 standard RC with speed priority and `CompleteFrames`), `SendScheduler` (in `WDSession`);
  - `InputInjector`, `CursorEcho`, `BrightnessKeys`, `AudioRouter`, `HostAudioBridge`, `CameraBridge`;
  - `PamBridgeServer` and the `StatusPanel` UI.
- **Pure, tested decisions** live in `WDHostCore`: `PowerState`, `InputGate`, `DisplaySpace`, `CaptureSizing`, `AdaptiveBitrateController`, `AdminPromptGuard`.
- **iPad** (`iPadOSClient/WiredDisplayClient/Sources/`): `ClientSession` (the transport queue, `outstandingSends` backpressure, decode backlog, clock offset), `MetalVideoRenderer`, `VideoView`, `ClientAudio`, `ClientCamera`.
- **Instrumentation today:**
  - D1–D6 on the host: the `frame host` sampled line and the `lanes:` 5 s summary;
  - D8 and D11–D13 on the iPad: `sent->enqueued` and `metal on glass`;
  - the camera's fps after C9.
- **Instrumentation gaps:** D7, D12, D14 and C0–C8 (BENCHMARK_SPEC §2–3).
- **Camera queue ownership** (verified in source):
  - `CameraBridge.queue` owns the sink, decoder, transfer pool and fps window;
  - `stateLock` guards `cachedStatus`, `pendingFrames` and the reference gate;
  - the decode callback runs synchronously on `queue` (no async-decode flag);
  - on the iPad, `ClientCamera.queue` owns capture and encode, and `ClientSession.queue` owns sending and the camera gate.

## 5. Camera audit register (CAM-AUDIT)

| ID | Classification | Finding | Action |
|---|---|---|---|
| CAM-AUDIT-001 | Potential, mitigated | `VTDecompressionSessionDecodeFrame` runs without `EnableAsynchronousDecompression`, so the handler runs before the call returns and `pushPixelBuffer` stays on `queue` (audit 2026-11-29 #7). If anyone adds the async flag, the handler would race queue-only state. | Keep; the comment at the call site documents it |
| CAM-AUDIT-002 | Potential (no current caller), **hardened** | `stop()` used `queue.sync`. Called on `queue` (for example from a future `onStatusChange` path), it would self-deadlock. Current callers are the controller queue and the main thread. There is no `deinit`. | P1-120: `stop()` runs inline when already on `queue` (DispatchSpecificKey) |
| CAM-AUDIT-003 | Potential (works empirically) | The sink is found by device UID `7626645E-…` **or** the name "OBS Virtual Camera", then the first stream with direction 0. A different device with that name would match. The direction-0 sink is OBS-internal behavior, not a public contract. Running OBS Studio's own virtual camera alongside could make two producers feed one sink (CAM-006). | M4: compare with the OBS source (`plugins/mac-virtualcam`) and add a running-producer check |
| CAM-AUDIT-004 | **Confirmed source defect, fixed** | The **sender** drops H.264 P-frames while `outstandingSends > 16`, and the **receiver** drops them while more than 2 frames are pending. Neither waited for a keyframe or asked for one, so later P-frames decoded against missing references (smearing) until the iPad's periodic keyframe, up to 2 s / 60 frames later. | P1-120: `ReferenceChainGate` (WDVideo) on both sides. After a drop, only a keyframe passes, and a keyframe is requested. The iPad backs off from 250 ms to 2 s while no delta frame gets through; the Mac requests at most every 1 s. 4 unit tests. Live congestion test NOT RUN. |
| CAM-AUDIT-005 | Resolved (source review) | `pendingFrames` is incremented under the lock only when a frame is accepted, and decremented in a `defer` on `queue` even on early returns. If `self` is gone the counter dies with it. | None |
| CAM-AUDIT-006 | Confirmed limitation | Published PTS is the host clock at enqueue (`CMClockGetHostTimeClock`). The iPad capture timestamp is used only for decode PTS, so A/V alignment with the iPad mic is not tied to capture time. | Measure (AC-052) before changing anything |
| CAM-AUDIT-007 | **Confirmed source defect, fixed** | The transfer pool had only `MinimumBufferCount = 4` and no ceiling. A consumer holding buffers could grow it without bound. (The sink queue bounds what is queued, not what is retained.) | P1-120: `kCVPixelBufferPoolAllocationThresholdKey = 8`; over the threshold the frame is dropped (after decoding, so references are not affected). Covers only the letterbox path (portrait, 720p); 1080p output passes through in the decoder's own buffers. |
| CAM-AUDIT-008 | Potential, low | Sample duration is fixed at 1/30 s on the Mac and the iPad; with the 720p fallback or an interruption the real cadence differs. | Measure the consumer effect first; no change |

The additional investigations:

| Item | Status |
|---|---|
| Permission completion after cancellation | P1-115 covers disconnect/background. A stale `requestAccess` completion was not reviewed in depth. Potential. |
| Encoder property return statuses (iPad) | Potential: `VTSessionSetProperty` results are not checked in `ClientCamera.ensureEncoder` |
| Hardware codec selection (iPad) | Unverified: `RequireHardwareAcceleratedVideoEncoder` is not set |
| Camera authorization independent of pairing | Implemented: the camera stays off until the user turns it on; pairing does not enable it. Review only. |
| Provider ownership conflicts | See CAM-AUDIT-003 |
| Mixed host/client protocol | The camera tags are in the vectors and the Android parser (P1-119) |
| Camera effect on display latency and thermals | NOT RUN (AC-054) |

## 6. Bottleneck register

| ID | Area | Finding | Evidence | Class | Next step |
|---|---|---|---|---|---|
| BN-01 | Encode, Ultra lane | On the 4:4:4 10-bit lane, encode p50 is **~8 ms with 60 fps content but ~25 ms with 30 fps content at the same frame size** (<100 KB). Typing and cursor work, which is mostly below 60 fps, therefore get ~25–27 ms capture→sendQueue instead of ~10 ms. The 4:2:0 low-latency lane does not show this (12.7 vs 12.8 ms). | BENCH-M0-01: windows from 28–29 Nov. 60 fps: 1,973 windows, median 8.4 ms. 30 fps: 1,827 windows, median 24.8 ms. | **Reproduced (log)**, cause open | BENCH-M1-01, below |
| BN-01a | ↳ hypothesis "encoder clocks down between frames" | **Refuted in isolation.** HEVC 4:4:4 10-bit at 2732×2048 with speed priority measured p50 7.9–8.1 ms at 16.7, 33, 50 and 100 ms intervals, with and without `CompleteFrames`. | BENCH-M0-02 `scripts/bench/vtbench-444.swift` | Refuted | — |
| BN-01b | ↳ remaining hypotheses | (1) GPU conversion or IOSurface hand-off at a low GPU clock (encode would wait on the conversion's GPU work); (2) contention from other media-engine users at those times (for example a Meet call with camera decode); (3) what the `submitted` timestamp covers on this lane | — | Hypotheses | Live A/B with the convert-complete timestamp logged next to encode submit |
| BN-02 | iPad presentation | Submit→glass p50 32.6 ms, two refreshes of Core Animation composition and scanout. The largest single cost after encode. | D-042, IMPROVEMENTS IMP-05 (23 Nov) | Reproduced earlier | M2: present-timing experiment (`CAMetalDisplayLink` gave nothing before) |
| BN-03 | Ultra in motion | Ultra holds ~50 fps in motion, not 60 | P1-105 | Reproduced earlier | M1 after BN-01 |
| BN-04 | Instrumentation | No D7 (write complete), D12 or D14. Camera C0–C8 missing. Clock-offset uncertainty not reported. | BENCHMARK_SPEC §2–3 | Gap | M1: add as sampled metrics (SEC-006 compliant) |
| BN-05 | Camera reference chain | Drops without a keyframe gate (CAM-AUDIT-004) | §5 | Fixed in P1-120 | Live congestion test |

### BENCH-M1-01 (proposed, needs the owner present)

- **Run:** Ultra, USB-C, the reference iPad. 5 min each of (a) a 60 fps scroll animation and (b) the same at 30 fps, alternated 5 times.
- **Log per frame (sampled):** capture, convert submit and complete, encode submit and complete, and sendQueue.
- **Expected outcome:** it separates BN-01b (1) from (3).
- **Safety:** no setting is changed without the owner, because the quality preset is the owner's.

## 7. Security status

- Audit 2026-11-28 (SEC-01 to SEC-04, all fixed in build 16) and audit 2026-11-29 (#6 and #9) cover pairing, the Touch ID bridge, the PAM module and the AuthorizationPlugin.
- M0 found no new security defect. Two items are open:
  - **Installed plugin:** this Mac runs the build 16 AuthorizationPlugin. The owner should re-run Install Extras from the 0.5.6 DMG.
  - **Biometric review:** a full SEC-002 freshness, replay and console-user review against the current source has not been repeated since P1-102. It is the M0→M1 security item.

## 8. Comparative research (RND-001/002)

| Reference | State | Note |
|---|---|---|
| SideScreen (`6ec6e317`, MIT), OpenDisplay (`7f61aeb6`, GPL-3.0) | Done in V3 (`research/v3/THREE_WAY_COMPARISON.md`, `*_SOURCE_MAP.md`) | Adopted mechanisms are listed in `SOURCE_REUSE_REGISTRY.md` |
| Sidecar, physical monitor | BLOCKED | Needs a physical monitor and a 240 fps camera or photodiode (AC-031) |
| OBS Studio (`mac-virtualcam`) | NOT RUN | Needed for CAM-AUDIT-003: sink direction and queue contract |
| BetterDisplay, DeskPad, Sunshine, Moonlight, DisplayLink, TetherCam | NOT RUN | Scheduled per question: Moonlight/Sunshine for BN-02 pacing, BetterDisplay for TECH-012 |

## 9. Prioritized backlog (M1, then M2)

1. BN-01: BENCH-M1-01, then a fix for the Ultra low-cadence encode latency. This is the largest measured latency cost in daily typing (owner priority: lowest latency).
2. BN-04: D7 and camera C0/C5/C9 sampled timestamps; report the clock-offset uncertainty.
3. CAM-AUDIT-003: verify the OBS sink contract against upstream source; add a running-producer check.
4. iPad camera encoder: check `VTSessionSetProperty` statuses and require hardware encoding.
5. SEC-002 re-review of the biometric path.
6. BN-02: presentation timing experiment (M2).
7. Owner actions: remove `/Applications` build 15 and re-run Install Extras. Tag decision: a new tag at the next release.

## 10. Milestone 0 report

| Item | Content |
|---|---|
| Baseline commit | `5a55114` (public `c709865`), 0.5.6 build 17 |
| Candidate | Working tree (uncommitted): P1-114 to P1-119 from the 2026-11-29 audit, and P1-120 |
| Requirements addressed | Gate A items (baseline, reconciliation, inventory, tests, bottlenecks); CAM-001, CAM-AUDIT-001 to 008; ARCH-003/004 on the camera path; BENCH boundary map |
| Source changes (P1-120) | <ul><li>New `Shared/Video/ReferenceChainGate.swift` and its tests in `Tests/Unit/WDVideoTests/ReferenceChainGateTests.swift`</li><li>`macOSHost/Host/CameraBridge.swift`: keyframe gate, pool ceiling, reentrancy-safe `stop()`</li><li>`iPadOSClient/.../ClientSession.swift`: sender keyframe gate with a throttled keyframe request</li><li>New `scripts/bench/vtbench-444.swift`</li><li>The five spec documents and this report</li></ul> |
| Confirmed defects corrected | CAM-AUDIT-004 (reference chain on both sides), CAM-AUDIT-007 (unbounded pool) |
| Performance improvements | None measured in M0. The camera fix affects picture integrity under congestion, not latency. |
| Before and after measurements | BENCH-M0-01 (log baseline) and BENCH-M0-02 (isolated encoder); no candidate A/B yet |
| Tests | `swift test` 212/212 PASS; host build PASS; iPad build PASS |
| Regression | No protocol change and no change to the display path. Device run NOT RUN. |
| Security findings | No new findings; two open items in §7 |
| Remaining limitations | CAM-AUDIT-003, 006, 008; BN-01 to BN-04; the provenance and claim gaps in §1 |
| Blocked tests | AC-031 and AC-P03 (equipment); everything marked NOT RUN needs the iPad and the owner |
| Rollback | P1-120 touches no protocol field. Revert `ReferenceChainGate.swift`, its two call sites and the pool threshold. Host and iPad stay compatible in any combination. |
| Device checks for P1-120 (2026-11-29) | Camera on/off **20/20 PASS** (`--test-camera-cycles 20`). With injected Mac-side drops (`--test-camera-drop 90`), 24 recoveries: p50 34 ms, max 642 ms (just after a start, inside the Mac's 1 s throttle). iPad-side real congestion NOT RUN. |
| Recommended next actions | Backlog §9, items 1–4 |

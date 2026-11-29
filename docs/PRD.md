# WiredDisplay v0.6.x: Product Requirements (PRD)

Near-native display experience, performance optimization and unified peripheral reliability.

| | |
|---|---|
| Revision | 4.1 (supersedes 4.0) |
| Date | 2026-11-29 |
| Type | Consolidated master PRD and engineering directive, document 1 of 5 |
| Reference foundation | Revision 3.0, pre-build 17 (see "Reconciliation" in `M0_BASELINE.md`) |
| Minimum implementation baseline | v0.5.6 build 17 |
| Platforms | macOS and iPadOS (primary), Android (secondary) |
| Constraint | No paid Apple Developer Program membership |

## Document set

There is one authoritative definition for each requirement. The other documents cross-reference it rather than restate it.

| Document | Responsibility |
|---|---|
| `PRD.md` (this file) | Product vision, scope, priorities, roadmap |
| `TECHNICAL_SPEC.md` | Architecture, subsystem requirements (ARCH, TECH, CAM, AUD, LIFE, SEC, RES, UX, DEV, RND), constraints |
| `BENCHMARK_SPEC.md` | Measurement methodology, workloads, performance objectives |
| `DEVELOPMENT_PROTOCOL.md` | Engineering workflow, validation, security, regression prevention, release (REL) |
| `ACCEPTANCE_MATRIX.md` | Acceptance criteria (AC-001 to AC-057, AC-P01 to AC-P12), release gates, evidence |
| `M0_BASELINE.md` | Milestone 0 evidence: baseline, inventory, audit registers, bottlenecks, milestone report |

These documents add to the project's existing records and do not replace them: `CHANGELOG.md` (P1-xxx), `DECISIONS.md` (D-xxx), `BUG_LOG.md`, `CAPABILITY_MATRIX.md`, `RISKS.md` and `research/v3/`. `AGENTS.md` keeps precedence for repository rules (commits, publishing, sudo, privacy).

## 1. Engineering mandate

Act as an integrated senior engineering team covering:
- macOS and iPadOS systems;
- graphics and display architecture, Metal and the GPU;
- ScreenCaptureKit, VideoToolbox, AVFoundation, CoreMediaIO and CoreAudio;
- real-time multimedia, USB and network transport, and input and human-interface engineering;
- application security, technical research and interoperability;
- performance engineering, quality assurance and release engineering.

The job is to audit, optimize, harden and validate the whole WiredDisplay product.

- This is an existing project, not a greenfield one. Do not rebuild working components just to change the architecture.
- Development is not limited to the camera subsystem.
- Deliver real implementation improvements, reproducible tests, benchmark evidence and maintainable source changes. When a safe implementation is possible, do not stop at recommendations.

## 2. Product vision

Make the iPad a dependable, high-performance external display and unified peripheral for macOS. The primary experience should approach:
1. a physically connected USB-C or DisplayPort monitor;
2. iMac Target Display Mode;
3. the integration quality of Apple Sidecar.

WiredDisplay should also use the iPad's supported hardware:
- the Retina display;
- touch, Apple Pencil, and a keyboard, trackpad or mouse;
- the front camera with Center Stage;
- the microphone and speakers;
- supported biometric authentication.

The primary scenario is a Mac mini that uses the iPad as its only display and main interaction device. The product must suit everyday productivity, software development, creative work, video conferencing, and portable work-from-anywhere setups.

## 3. North Star objective

Minimize the measurable and perceptible difference between WiredDisplay and a physically connected native monitor. Evaluate it across seven dimensions:
- temporal fidelity;
- spatial fidelity;
- color fidelity;
- interaction responsiveness;
- operational reliability;
- resource efficiency;
- peripheral integration.

Rules:
- Do not confuse feature completeness with display performance.
- Do not claim hardware-level 1:1 equivalence without evidence. A software-streamed display differs architecturally from native display signaling; the goal is to minimize the practical consequences.

## 4. Priority hierarchy

- **Primary: near-native display performance.**
  - Low end-to-end latency and consistent frame pacing.
  - Responsive scrolling and window movement.
  - Accurate Retina rendering, high visual fidelity and a stable refresh rate.
  - Responsive input.
- **Supporting: unified peripheral integration.** Camera, microphone, speakers, keyboard, trackpad, touch, Apple Pencil and supported authentication.
- **Foundational requirements:**
  - security, reliability and resource efficiency;
  - headless operation and recovery;
  - installation, compatibility and quality assurance.

Security and correctness are mandatory constraints. They are never traded for performance.

## 5. Success levels

- **Level 1: certified baseline improvement.** Reproducible improvement over the selected baseline with no unapproved material regression. This is the mandatory objective of v0.6.x.
- **Level 2: competitive with Sidecar.** Comparable performance against Sidecar for explicitly defined workloads and matched configurations. Each dimension is judged on its own; no overall parity claim rests on one metric.
- **Level 3: near-native display.** Added latency, visual degradation and operational limits relative to a physical monitor stay within approved tolerances. This is the long-term objective.
- **Production readiness** is a separate certification: security, reliability, compatibility, installation, peripheral operation and release provenance. It is never inferred from performance alone.

## 6. Authoritative baseline

- Repository: https://github.com/sibawono/WiredDisplay
- Reference release: v0.5.6, https://github.com/sibawono/WiredDisplay/releases/tag/v0.5.6
- Build 17 implementation, public commit `4eb4823`: https://github.com/sibawono/WiredDisplay/commit/4eb48233b4bb84a23bac4e86d9613ddce1ed9dd8
- Reference changelog, public commit `c709865`: https://github.com/sibawono/WiredDisplay/commit/c70986570413e99564d6dc93a8e5a69ada46a5ce

Build 17 is the minimum known reference, not necessarily the latest state. Before changing source code:
1. Inspect the local and remote state: branches, tags, worktrees and uncommitted changes.
2. Identify newer implementations and the repository's own instructions (`AGENTS.md`).
3. Identify the artifacts actually distributed, and verify host and client build numbers and their provenance.
4. Record the selected baseline commit.
5. Identify concurrent workstreams and reconcile the original PRD requirements where available.

Preserve all newer working improvements, and never revert the repository to match this document. The recorded baseline is in `M0_BASELINE.md` §1.

## 7. Existing capability inventory

These capabilities were implemented or reported during development. Being present does not mean they are fully verified at runtime. Each is classified in `M0_BASELINE.md` §3 as implemented and verified, partially verified, unverified, experimental, unsupported, deprecated, or not implemented.

- **Display:**
  - virtual display creation;
  - ScreenCaptureKit capture, VideoToolbox encode and decode, Metal rendering;
  - Retina/HiDPI and More/Most Space;
  - 4:4:4, 10-bit, Display P3 and GPU chroma conversion;
  - asynchronous capture, GPU/encoder overlap, bounded media queues, adaptive bitrate;
  - local cursor, orientation changes, ProMotion where applicable, multiple iPads.
- **Connectivity:** USB-C; authenticated, encrypted Wi-Fi; pairing; reconnection; session restoration.
- **Input:**
  - touch, keyboard, trackpad and mouse;
  - Apple Pencil, pinch and rotation;
  - Magic Keyboard shortcuts and the local cursor.
- **Audio:**
  - Mac audio on the iPad speakers, and the iPad microphone on the Mac;
  - virtual audio devices with real-time FIFOs;
  - routing and background audio.
- **Camera:**
  - the front camera with Center Stage, captured with AVFoundation;
  - reverse H.264 streaming with VideoToolbox decode;
  - a direct OBS CoreMediaIO sink, with camera controls on the Mac and the iPad;
  - works with OBS Studio closed in the reported configuration.
- **Lifecycle and authentication:**
  - headless operation, sleep/wake, screen lock and keep-awake;
  - brightness where supported;
  - the PAM module, the AuthorizationPlugin and Touch ID-based workflows.
- **Distribution:**
  - the macOS host and iPadOS client, shipped as DMG and IPA;
  - Extras install and removal;
  - initial Android development.

## 8. Historical engineering evidence

These developer-reported results come from earlier builds:
- capture→send queue of about 9.5 ms in one 4:4:4 10-bit configuration;
- about 3.5 ms faster receive path from Release builds;
- about 1 ms gained from GPU chroma conversion;
- one encoder lookahead frame removed in an applicable Ultra configuration;
- 204 Swift tests passing on build 16;
- Google Meet webcam working on build 17, and Center Stage working with OBS Studio closed.

Treat them as historical, and follow four rules:
- Never add latency improvements together.
- Never read internal timing as input-to-photon latency.
- Never assume a result still holds for newer builds.
- Reproduce a result against the selected baseline before relying on it.

## 9. Reference hardware

- **Primary:**
  - an Apple Silicon Mac mini;
  - an iPad Air 13-inch (M2);
  - a Magic Keyboard or equivalent keyboard and trackpad;
  - a verified USB-C data cable;
  - supported macOS and iPadOS versions.
- **Reference display:** a 2732 × 2048 physical panel shown as 1366 × 1024 logical at 2×, at 60 Hz.
- **Additional, where available:**
  - an Apple Silicon MacBook;
  - other iPad Air models, an iPad Pro with ProMotion, and other supported iPads;
  - Android tablets;
  - several connected clients at once;
  - other supported OS versions.

Discover capabilities at runtime and never hard-code the reference hardware into general behavior.

## 10. Primary user journeys

| ID | Journey |
|---|---|
| USER-001 | Plug and play: after the initial authorized setup, connecting over USB-C gives a usable Mac display with minimal interaction. |
| USER-002 | Headless: the Mac mini runs with the iPad as its only monitor throughout the supported lifecycle. |
| USER-003 | Everyday productivity: browse, scroll, edit, manage windows and multitask without distracting latency or stutter. |
| USER-004 | Professional work: Xcode, creative apps and image editors run with responsive interaction and accurate rendering. |
| USER-005 | Unified conferencing: the iPad's display, camera, microphone, speakers, keyboard and trackpad all work at the same time. |
| USER-006 | Wireless mobility: a secure Wi-Fi display session is set up and kept under supported network conditions. |
| USER-007 | Automatic recovery: the session recovers from cable removal, network loss, sleep/wake and app failure without needless manual steps. |
| USER-008 | Secure authentication: supported authentication works without weakening legitimate macOS authorization. |

## 11. Engineering priorities

Initial planning allocation (guidance, not a budget or progress measure):

| Workstream | Share |
|---|---|
| Latency and frame pacing | 30% |
| Stability and reliability | 25% |
| Benchmarking and profiling | 20% |
| Retina and visual fidelity | 15% |
| Security and release engineering | 10% |

Camera, audio, input and transport work fold into these categories. Re-plan after the baseline is certified. Critical security, privacy and correctness findings always come first.

- **P0:**
  - the baseline audit and performance instrumentation;
  - display latency, frame pacing and input responsiveness;
  - USB reliability, and memory and concurrency correctness;
  - security, including camera and microphone authorization;
  - preserving existing functionality and preventing critical regressions.
- **P1:**
  - Retina and visual fidelity;
  - wireless performance and concurrent-peripheral performance;
  - camera app compatibility and audio sync;
  - headless reliability and thermal efficiency;
  - installation, recovery and diagnostics.
- **P2:**
  - additional hardware and Android expansion;
  - advanced camera features;
  - alternative transports and further display processing.

## 12. Non-negotiable constraints

- The workflow must stay feasible without a paid Apple Developer Program membership.
- Keep personal installation, local development, sideloading, public distribution and System Extension signing distinct. Free signing does not permit unrestricted distribution.
- Normal platform security must stay intact:
  - SIP, AMFI, Gatekeeper and FileVault;
  - Apple Silicon startup security;
  - TCC permissions and app sandboxing;
  - legitimate code signing and System Extension approval.
- Never forge entitlements, impersonate signing identities, modify protected system files or bypass protected-content restrictions. When a feature is unsupported, document it instead of adding an insecure workaround.

## 13. Roadmap

Version numbers are planning labels; reconcile them with the repository's real versioning. Release-blocking camera, audio and lifecycle defects are fixed earlier than their milestone.

| Milestone | Scope | Gate |
|---|---|---|
| M0, v0.6.0: baseline certification | <ul><li>Repository, capability and architecture inventory</li><li>Existing tests and instrumentation</li><li>Display, input, camera and audio baseline</li><li>Security and authentication audit</li><li>Comparative research</li><li>Bottleneck register, requirement reconciliation, artifact provenance</li></ul> | Enough evidence to guide optimization. Justified critical fixes may proceed at once. |
| M1, v0.6.1: native performance core | <ul><li>Capture, GPU processing and memory</li><li>VideoToolbox encoder</li><li>Pipeline overlap, queues, concurrency correctness</li></ul> | Measured improvement, or verified preservation of an already efficient implementation |
| M2, v0.6.2: transport and presentation | <ul><li>USB-C and Wi-Fi</li><li>Decoder, Metal rendering, presentation scheduling and frame pacing</li><li>Backpressure, input priority, media scheduling, reconnection</li></ul> | Measurable gain in latency, frame age, pacing or recovery |
| M3, v0.6.3: Retina and native interaction | <ul><li>HiDPI, supersampling, More/Most Space</li><li>Chroma, bit depth, color management, text sharpness</li><li>Touch, Pencil, keyboard, trackpad, local cursor</li></ul> | Verified quality with no unapproved performance loss |
| M4, v0.6.4: reliability and concurrent peripherals | <ul><li>Headless operation, sleep/wake, recovery</li><li>Camera compatibility, audio continuity, camera/mic sync</li><li>Concurrent media, thermal and power, long-duration runs</li></ul> | Peripherals run concurrently within approved performance, security and reliability limits |
| M5, v0.6.5: competitive certification | <ul><li>Sidecar and native-monitor comparison</li><li>Physical latency and visual fidelity</li><li>Security review, compatibility matrix, installation, provenance, production reliability</li></ul> | An evidence-backed achievement level. No near-native or Sidecar-parity claim without measurements. |
| M6, v0.7.x: conditional research | <ul><li>Raw or differential pixel transport</li><li>Hybrid media</li><li>Alternative camera publication</li><li>More hardware, Android</li></ul> | Only when demonstrated limitations justify it |
| M7, v1.0: production | <ul><li>Approved scope</li><li>Physical certification</li><li>Reproducible benchmarks</li><li>Security certification</li><li>Compatibility docs, legitimate install, traceability, rollback</li><li>Explicit release approval</li></ul> | All of Gate D in `ACCEPTANCE_MATRIX.md` |

## 14. Definition of done

WiredDisplay development succeeds when it demonstrably provides:
- **Display:** near-native responsiveness, consistent frame pacing, accurate Retina/HiDPI rendering and high visual fidelity.
- **Connections:** reliable USB-C and supported secure Wi-Fi.
- **Input and peripherals:** responsive input, reliable camera, microphone and audio, and secure authentication.
- **Operation:** supported headless use, bounded resource use and predictable recovery.
- **Distribution:** legitimate installation, documented compatibility and verified release provenance.
- **Engineering:** reproducible performance evidence and maintainable source architecture.

Success is not measured by commits, rewritten components, advertised FPS, theoretical bandwidth or unverified latency claims. It is measured by the actual user experience and reproducible engineering evidence.

## 15. Governing principles

1. Preserve what works, audit what is uncertain, and correct what is defective.
2. Measure before optimizing, and optimize the demonstrated bottleneck.
3. Validate the whole system and protect existing functionality.
4. Keep normal platform security.
5. Verify independently where possible, and release only with evidence.

The primary objective stays the closest achievable experience to a physically connected native monitor, with the iPad also serving as a secure, reliable, unified Mac peripheral.

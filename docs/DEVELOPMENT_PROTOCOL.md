# WiredDisplay v0.6.x: Development Protocol

Revision 4.1, 2026-11-29. Document 4 of 5 (see `PRD.md`). This is the authoritative workflow, validation and release (REL) definition. `AGENTS.md` keeps precedence for repository rules: commit only when the owner asks; never push local `main`; publish only through `scripts/publish-public.sh`; scan for identifiers; no sudo or passwords by agents; release only on the owner's explicit yes.

## 1. Mandatory initial audit

Before substantial implementation:
1. Inspect the whole repository structure, and identify the current source and artifact baseline.
2. Reconcile the original PRD requirements.
3. Inspect existing branches and worktrees, and preserve unrelated user changes.
4. Inventory the major subsystems, their source files and relevant symbols.
5. Map execution contexts and queue ownership, buffer ownership and resource lifetime.
6. Audit cancellation and error paths, and security boundaries.
7. Inspect the automated tests and existing instrumentation.
8. Reproduce the available builds and baseline measurements.
9. Audit the build 17 camera findings and the privileged authentication components.
10. Identify the actual bottlenecks, prioritize verified issues, and write a scoped implementation plan.

Classify each finding as one of:
- confirmed source defect, reproduced runtime defect, or potential defect;
- performance hypothesis, documented limitation, or unverified assumption;
- resolved, or not applicable.

Never present a theoretical risk as a confirmed runtime defect.

## 2. Development isolation

- Use scoped branches or worktrees where useful; inspect existing work first.
- Coordinate shared changes to the protocol, session lifecycle, transport, media scheduling, authentication and shared resource ownership.
- Never overwrite unrelated changes, auto-stash or discard user work, or auto-merge concurrent workstreams.
- Never publish releases or replace distributed artifacts without authorization.
- Take CHANGELOG IDs from `scripts/next-change-id.sh` right before writing an entry.

## 3. Engineering loop (every material change)

1. Inspect the existing implementation, and identify an evidenced defect or opportunity.
2. Verify API availability and platform restrictions.
3. Verify concurrency and ownership.
4. Establish the baseline behavior.
5. Define the expected improvement and acceptance criteria.
6. Implement the smallest effective change.
7. Compile the affected targets: `swift build --product WiredDisplayHost`, and the iPad build with `xcodebuild … -destination 'generic/platform=iOS'`.
8. Run the relevant automated tests (`swift test`).
9. Review the success and failure paths, memory and resource ownership, and security and privacy.
10. Run the affected integration tests and the regression tests.
11. Benchmark where applicable.
12. Do a structured second-pass review (§4), fix what it finds, and re-validate.
13. Document the evidence in CHANGELOG P1-xxx.
14. Make a scoped commit when the owner asks for one.

Never skip validation because a change looks small.

## 4. Mandatory double-check

Every material change gets a second-pass review covering:
- functional correctness, API availability and OS compatibility;
- concurrency, memory ownership, resource bounds, cancellation and error handling;
- security and privacy;
- performance and visual fidelity;
- input, camera, audio and session lifecycle;
- backward compatibility and release implications.

Use an independent reviewer or subagent when one is genuinely available; otherwise document a structured second pass. Never falsely claim independent review. Fix every release-blocking defect found, and do not keep modifying stable code without evidence of benefit.

## 5. Automated testing

- Preserve the existing tests (212 as of 2026-11-29) and add meaningful coverage for:
  - protocol serialization, frame headers and payload bounds;
  - capability negotiation, session identity, lifecycle and cancellation;
  - stale callbacks, queue accounting and codec recovery;
  - display configuration, and input, camera and audio state;
  - authentication, reconnection and backward compatibility;
  - malformed input and resource cleanup.
- Pure decisions belong in `WDHostCore` (host) or `WDVideo` / `WDSession` (shared) so they can be tested.
- Do not duplicate adequate coverage, and never disable a meaningful test to get a passing build.
- CI (`.github/workflows/tests.yml`) runs build, tests and the protocol-vector check on every public push.

## 6. Integration testing

- Test these combinations:
  - display with transport, input, camera and audio, and camera with the microphone;
  - authentication with the lifecycle;
  - multiple clients, and mixed host and client versions;
  - USB and Wi-Fi;
  - headless operation and sleep/wake.
- Mock-based tests do not establish hardware compatibility.

## 7. Concurrency and memory validation

- Use Thread Sanitizer, Address Sanitizer, Instruments (Allocations, Leaks, Time Profiler, System Trace), Metal profiling and signposts, after checking target compatibility.
- Look for:
  - races, deadlocks and priority inversion;
  - main-thread blocking;
  - retain cycles and use-after-free;
  - stale callbacks and unbounded allocations.
- No sanitizer finding is not proof of correctness.

## 8. Physical validation

- Run on real supported hardware:
  - USB-C and Wi-Fi;
  - Retina, frame pacing and physical latency;
  - camera and Center Stage, microphone and speakers;
  - keyboard, trackpad, touch and Pencil;
  - headless operation, authentication, sleep/wake and reconnection;
  - app compatibility and concurrent operation.
- If the hardware is unavailable, give exact reproducible instructions and mark the test accurately. A simulator result is never physical certification.

## 9. Stress testing

| Test | Initial duration / count |
|---|---|
| Continuous display | 24 h |
| Concurrent display, camera, audio | 8 h |
| Continuous webcam | 2 h |
| USB reconnect | 100 cycles |
| Sleep/wake | 50 cycles |
| Display mode changes | 50 cycles |
| Orientation changes | 50 cycles |
| Camera start/stop | 100 cycles |
| Wi-Fi interruptions | 30 cycles |
| Camera background/foreground | 30 cycles |
| Center Stage changes | 30 cycles |

Also test:
- audio-device changes;
- host and client restarts, and camera-backend restarts;
- slow consumers and transport stalls;
- malformed input;
- controlled CPU and GPU contention;
- mixed host and client versions.

Adjust the counts to risk and baseline evidence, and record failures, recovery times and resource trends.

## 10. Result classification

Every test result is one of: PASS, FAIL, BLOCKED, NOT RUN, NOT VERIFIED or NOT APPLICABLE.

PASS means the test was executed and met its acceptance criteria. Four results are easy to mistake for a pass:
- compiling is not runtime verification;
- camera enumeration is not live video;
- a CMIO enqueue is not consumer presentation;
- success in one app is not universal compatibility.

## 11. Distribution and release engineering

| ID | Requirement |
|---|---|
| REL-001 Free developer account | <ul><li>Verify the current legitimate options for:<ul><li>Personal Team signing;</li><li>local macOS development and local iPadOS install;</li><li>IPA signing and supported sideloading, including SideStore and SideStore Connect (see `SIDESTORE.md`);</li><li>provisioning, signing expiry (7 days on a free team, R-08), entitlements and System Extensions.</li></ul></li><li>Sideloading does not remove Apple's signing requirements. Document the install and renewal steps.</li></ul> |
| REL-002 Artifact provenance | <ul><li>Trace:<ul><li>commit, tag, version and build number;</li><li>DMG, IPA, any Android artifact, and the Extras components;</li><li>release notes, website, checksums and signing status.</li></ul></li><li>The v0.5.6 assets were replaced under the existing tag (builds 15, then 16, then 17); verify the real source-to-artifact relationship.</li><li>Never silently replace artifacts or rewrite tags.</li></ul> |
| REL-003 Installation and removal | <ul><li>Validate:<ul><li>clean install, upgrade and supported downgrade;</li><li>Extras install and removal, including audio and authentication removal;</li><li>OBS dependency detection and permissions;</li><li>rollback.</li></ul></li><li>Never leave invalid privileged configuration behind.</li></ul> |
| REL-004 Licensing | <ul><li>Audit dependencies, copied or adapted source, third-party constants, attribution and obligations. Record the repository, commit, file and license of adopted source (`research/v3/SOURCE_REUSE_REGISTRY.md`).</li><li>Interoperating with independently installed software is not incorporating it.</li><li>No incompatible code without an approved licensing strategy.</li></ul> |

## 12. Rollback

- Every substantial change needs a rollback strategy: scoped commits, reversible configuration, feature isolation and explicit compatibility negotiation.
- Experimental work stays isolated or disabled until validated, and failed experiments never destabilize the production path.

## 13. Approval boundaries

Ordinary reversible work within the approved scope proceeds without repeated approval. Ask first for:
- destructive operations, or a material architecture replacement;
- security-sensitive system changes or privileged installation;
- licensing decisions or material product tradeoffs;
- public distribution or release publication;
- work outside the approved scope.

## 14. Blocker handling

When blocked by hardware, permissions, credentials, account limits, dependencies, unsupported APIs or user authorization:
1. Name the exact blocker, the missing prerequisite and its impact.
2. Give reproducible verification instructions.
3. Continue the independent work that can proceed safely.
4. Mark the affected tests accurately, and never fabricate completion.

## 15. Engineering evidence

- Maintain, as needed:
  - the architecture inventory and capability matrix;
  - the baseline audit and bottleneck register;
  - the security risk register and comparative matrix;
  - benchmark and regression results;
  - the camera compatibility matrix, audio report and hardware test matrix;
  - known limits, research findings, release provenance and the rollback plan.
- Follow the repository's conventions and avoid duplicating documents.
- For material architecture decisions, write a D-xxx entry: problem, alternatives, evidence, chosen and rejected approaches, implications and rollback.

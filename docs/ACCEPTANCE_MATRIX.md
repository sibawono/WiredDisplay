# WiredDisplay v0.6.x: Acceptance Matrix

Revision 4.1, 2026-11-29. Document 5 of 5 (see `PRD.md`). Requirement IDs are defined in `TECHNICAL_SPEC.md`, `BENCHMARK_SPEC.md` and `DEVELOPMENT_PROTOCOL.md`. Results use the classes in DEVELOPMENT_PROTOCOL §10: PASS, FAIL, BLOCKED, NOT RUN, NOT VERIFIED, N/A.

## Governance

- **Required fields.** Every criterion links to:
  - requirement ID, workstream, priority and test ID;
  - configuration, threshold and evidence;
  - result, limitation, blocking status and commit.
  - Fields not shown in the tables below are in the evidence they cite (`M0_BASELINE.md` and the CHANGELOG).
- **Status of the core set.** AC-001 to AC-035 are the consolidated core set. No Revision 3.0 acceptance matrix exists in the repository, so there were no historical identifiers to preserve. The v3 research (`research/v3/`) and `CAPABILITY_MATRIX.md` (R-xxx IDs) are mapped in `M0_BASELINE.md` §2; no ID is repurposed.
- **What a result means.**
  - Running a compatibility test does not certify the app.
  - An unsupported mandatory target needs explicit scope approval and accurate documentation.
  - A blocked mandatory test blocks its certification.
  - Security requirements are never waived for a deadline.

Status as of Milestone 0 (2026-11-29). Baseline is local `main` `5a55114` (public `c709865`, build 17). The candidate is the working tree, with P1-114 to P1-120 uncommitted.

## Core acceptance criteria

| ID | Maps to | Criterion | Pri | Result | Evidence / note |
|---|---|---|---|---|---|
| AC-001 | Baseline | Exact source, build, artifact and configuration baseline identified | P0 | PASS | M0_BASELINE §1 |
| AC-002 | Architecture | Subsystems, dependencies, ownership and lifecycle documented | P0 | NOT VERIFIED | M0_BASELINE §3–4: inventory done; a full queue-ownership map exists only for the camera path |
| AC-003 | BENCH | Instrumentation boundaries and clock uncertainty verified | P0 | NOT VERIFIED | BENCHMARK_SPEC §2 maps D0–D14; D7, D12 and D14 are missing; clock uncertainty not quantified |
| AC-004 | TECH-001 | Virtual display create, configure, remove and restore verified | P0 | NOT RUN | Earlier HW evidence (R-DIS-03/04); no M0 run |
| AC-005 | TECH-002 | Capture cadence, completeness, latency and queue config verified | P0 | NOT RUN | |
| AC-006 | TECH-003 | Frame queues bounded; codec recovery correct | P0 | NOT VERIFIED | Display path: P1-092 and unit tests. Camera path: P1-120 + 4 unit tests; no live run |
| AC-007 | TECH-004 | GPU and buffer ownership verified; evidenced copies removed | P0 | NOT RUN | |
| AC-008 | TECH-005 | Actual encoder configuration and hardware capability verified | P0 | NOT VERIFIED | BENCH-M0-02 confirms the hardware HEVC 4:4:4 10-bit at ~8 ms p50 in isolation |
| AC-009 | TECH-006 | Pipeline overlap improves or preserves performance | P1 | NOT RUN | |
| AC-010 | TECH-007 | Decoder recovery and session-generation correctness verified | P0 | NOT RUN | |
| AC-011 | TECH-008 | Rendering correctness, drawable lifecycle and color verified | P1 | NOT RUN | |
| AC-012 | TECH-009 | Frame pacing meets workload thresholds | P0 | NOT RUN | Thresholds not yet approved |
| AC-013 | TECH-010 | Unique frame delivery verified at supported refresh rates | P0 | NOT RUN | |
| AC-014 | TECH-011 | Logical, backing, capture, stream and panel resolutions verified | P1 | NOT RUN | |
| AC-015 | TECH-012 | HiDPI verified across display modes | P1 | NOT RUN | |
| AC-016 | TECH-013 | Actual chroma fidelity verified per preset | P1 | NOT RUN | Earlier A/B in `evidence/color-chroma-ab.swift` |
| AC-017 | TECH-014 | Bit depth and color metadata verified | P1 | NOT RUN | |
| AC-018 | TECH-015 | Visual fidelity meets controlled comparison criteria | P1 | NOT RUN | |
| AC-019 | TECH-016 | USB-C throughput, latency, connection and recovery verified | P0 | NOT VERIFIED | Earlier E-05 HW: up to 1,386 Mbit/s; no M0 run |
| AC-020 | TECH-017 | Wireless security, performance and recovery verified | P1 | NOT RUN | |
| AC-021 | TECH-018–021 | ABR, scheduling, transitions and negotiation verified | P1 | NOT VERIFIED | Unit tests and protocol vectors pass |
| AC-022 | TECH-022–026 | Input responsiveness and correctness verified | P0 | NOT RUN | |
| AC-023 | AUD-001–005 | Audio routing, continuity, latency and sync verified | P1 | NOT RUN | |
| AC-024 | LIFE-001–002 | Headless operation within documented boundaries | P1 | NOT VERIFIED | This Mac runs headless daily (R-DIS-04); no structured run |
| AC-025 | LIFE-003–004 | Sleep, wake, lock, failure isolation and recovery verified | P1 | NOT RUN | 20-cycle series still open (AGENTS) |
| AC-026 | SEC-001–006 | Security and authentication audit, no blocking findings | P0 | NOT VERIFIED | AUDIT_2026-11-28 and -29 done; M0 found no new blocker |
| AC-027 | RES-001–004 | Resources bounded in sustained workloads | P1 | NOT RUN | |
| AC-028 | UX-001–003 | UI states, errors and diagnostics match runtime | P1 | NOT VERIFIED | P1-115 fixed camera "Live"; HUD lacks some fields |
| AC-029 | DEV-001–002 | Device and platform compatibility verified | P2 | NOT RUN | Two iPads never run |
| AC-030 | BENCH | Candidate compared against the baseline | P0 | NOT RUN | Needs BENCH-M1-01 |
| AC-031 | RND, BENCH | Sidecar and physical-monitor comparison | P1 | BLOCKED | Needs a physical monitor and high-speed camera |
| AC-032 | QA | Automated and integration tests completed | P0 | NOT VERIFIED | `swift test` 212/212 PASS and the iPad build succeeds; integration tests NOT RUN |
| AC-033 | QA | Physical and stress tests completed | P0 | NOT RUN | |
| AC-034 | REL-001–004 | Install, signing, licensing and provenance verified | P1 | NOT VERIFIED | Provenance: M0_BASELINE §1 |
| AC-035 | Release | No unapproved regression; limits, rollback and approval documented | P0 | NOT RUN | |

## Build 17 amendment criteria

| ID | Maps to | Criterion | Result | Evidence / note |
|---|---|---|---|---|
| AC-036 | CAM-001 | Existing camera implementation preserved and audited | PASS | M0_BASELINE §5; no rewrite |
| AC-037 | CAM-002 | Intended OBS provider and sink contract verified | NOT VERIFIED | The source matches by UID or name; the direction-0 sink is empirical |
| AC-038 | CAM-002 | Live camera with OBS Studio closed | NOT VERIFIED | Developer report (build 17, Google Meet); no M0 run |
| AC-039 | CAM-003 | No unauthorized activation in lifecycle tests | NOT RUN | |
| AC-040 | CAM-003 | Stale callbacks and events cannot reactivate the camera | NOT VERIFIED | BUG-CAM-1 guard, P1-115; no stress run |
| AC-041 | CAM-004 | Actual format, rate, orientation and Center Stage verified | NOT RUN | |
| AC-042 | CAM-005 | Encoder, decoder and buffer ownership verified | NOT VERIFIED | Source review (M0_BASELINE §5) |
| AC-043 | CAM-005 | Reference-frame integrity and bounded recovery | NOT VERIFIED | P1-120 + unit tests. On the device with injected Mac-side drops: 24 recoveries, p50 34 ms, max 642 ms. iPad-side real congestion NOT RUN. |
| AC-044 | CAM-006 | OBS install, upgrade, restart and ownership scenarios | NOT RUN | |
| AC-045 | CAM-007 | FaceTime live video | PASS | Owner test, 2026-11-28/29 (app and OS versions not recorded) |
| AC-046 | CAM-007 | Google Meet live video, Chrome and Safari | NOT VERIFIED | Chrome reported working; Safari not run. Microsoft Teams (secondary target) also works, per an owner test. |
| AC-047 | CAM-007 | Zoom live video | PASS | Owner test, 2026-11-28/29 (versions not recorded) |
| AC-048 | CAM-007 | WhatsApp desktop live video | PASS | Owner test, 2026-11-28 (versions not recorded) |
| AC-049 | CAM-007 | Minimal AVFoundation consumer gets valid live frames | NOT RUN | |
| AC-050 | CAM-008 | Shutdown, revocation and privacy behavior | NOT VERIFIED | P1-115 (disconnect and background); not run on a device |
| AC-051 | CAM-AUDIT | All eight audit findings classified; release blockers resolved | NOT VERIFIED | All 8 classified (M0_BASELINE §5). 004 and 007 fixed in code, 002 hardened; no runtime check |
| AC-052 | AUD-005 | Camera and microphone sync measured | NOT RUN | |
| AC-053 | RES-001 | Concurrent display, camera, audio and input certified | NOT RUN | |
| AC-054 | BENCH | Camera overhead and display regression measured | NOT RUN | |
| AC-055 | QA | Camera lifecycle and stress tests | NOT VERIFIED | Camera on/off 20/20 PASS on the device (2026-11-29). The 100-cycle count, background/foreground and Center Stage cycles are NOT RUN. |
| AC-056 | REL-001 | Camera install feasible within legitimate signing | PASS | Uses OBS's own signed extension; no entitlement needed by WiredDisplay |
| AC-057 | RND-007 | Alternative backend research does not destabilize production | PASS | No alternative backend code exists |

## Performance criteria

Numeric thresholds are approved after the baseline is certified. A target written in the PRD never makes a criterion PASS.

| ID | Condition | Result |
|---|---|---|
| AC-P01 | Capture-to-send (D1→D6) meets the target | NOT VERIFIED: the Ultra log shows p50 ~8 ms at 60 fps content but ~25 ms at 30 fps content (BN-01) |
| AC-P02 | Capture-to-presentation feedback P50/P95/P99 | NOT RUN |
| AC-P03 | Physical added latency vs native, valid method | BLOCKED (equipment) |
| AC-P04 | Eligible dropped-frame rate | NOT RUN |
| AC-P05 | Presentation-interval distribution | NOT RUN |
| AC-P06 | Reconnect, internal and user-observed | NOT RUN |
| AC-P07 | Camera pipeline latency (C0→C9) | NOT RUN (C0–C8 not instrumented) |
| AC-P08 | Camera startup and recovery | NOT RUN |
| AC-P09 | Device-boundary A/V sync | NOT RUN |
| AC-P10 | Concurrent peripherals cause no unapproved display degradation | NOT RUN |
| AC-P11 | Sustained performance and thermals | NOT RUN |
| AC-P12 | Reproducible improvement or justified preservation | NOT RUN |

## Release gates

### Gate A: baseline ready

- [x] Exact baseline selected
- [ ] Existing architecture audited (camera path done; display, audio and input ownership maps remain)
- [x] Original requirements reconciled where available (no Rev 3.0 PRD file; v3 research mapped)
- [x] Capability inventory completed
- [x] Existing tests reproduced (212/212, iPad build)
- [ ] Measurement boundaries verified (D7, D12, D14 missing; clock uncertainty open)
- [x] Baseline bottlenecks identified (register in M0_BASELINE §6)

### Gate B: implementation ready (for P1-120)

- [x] Scoped implementation completed
- [x] Affected targets compile
- [x] Relevant tests pass
- [x] Second-pass review completed (independent subagent review; 4 follow-up fixes applied)
- [x] Release-blocking defects corrected
- [x] Rollback available (revert P1-120; protocol unchanged)

### Gate C: performance ready

- [ ] Baseline and candidate measured
- [ ] Approved regression budgets applied
- [ ] Visual quality verified
- [ ] Frame pacing verified
- [ ] Input responsiveness verified
- [ ] Concurrent peripheral overhead measured
- [ ] No unapproved material regression

### Gate D: production certification

- [ ] Mandatory physical tests completed
- [ ] Mandatory stress tests completed
- [ ] Camera and audio compatibility verified
- [ ] Headless operation verified
- [ ] Security audit completed
- [ ] No unresolved blocking defect
- [ ] No unresolved critical or high-severity security finding in enabled functionality
- [ ] Install and removal verified
- [ ] Signing limits documented
- [ ] Artifact provenance verified
- [ ] Compatibility matrix complete
- [ ] Known limitations documented
- [ ] Release approval obtained

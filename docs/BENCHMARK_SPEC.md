# WiredDisplay v0.6.x: Benchmark Specification

Revision 4.1, 2026-11-29. Document 3 of 5 (see `PRD.md`). This is the authoritative definition of measurement boundaries, metrics, objectives and methodology. Evidence goes in `docs/evidence/bench/` (local) and is summarized in `M0_BASELINE.md`.

## 1. Measurement principles

- Measure before optimizing.
- Keep six kinds of latency apart:
  - internal software latency;
  - cross-device pipeline latency;
  - physical display latency;
  - input-to-photon latency;
  - additional latency relative to a native display;
  - app-observed peripheral latency.
- Never compare metrics with different boundaries as if they were the same. Record the uncertainty and limits of every measurement.

## 2. Display instrumentation boundaries

| ID | Event | Instrumented today (build 17) |
|---|---|---|
| D0 | Source frame observation, where available | No |
| D1 | Capture callback | Yes: SCK frame time, `sourceAgeAtSubmit` |
| D2 | GPU processing submission | Yes: `convertStart` |
| D3 | GPU processing completion | Yes: `converted` |
| D4 | Encoder submission | Yes: `submitted` |
| D5 | Encoder completion | Yes: output callback |
| D6 | Transport enqueue | Yes: `sent`, logged as `capture->sendQueue` |
| D7 | Transport write completion | No (proposed in BN-04) |
| D8 | Client reception | Yes: iPad `sent->enqueued`, with clocks aligned by pings |
| D9 | Decoder submission | Partly |
| D10 | Decoder completion | Partly |
| D11 | Render submission | Yes: `metal on glass` submit |
| D12 | GPU completion | No |
| D13 | Drawable presentation feedback | Yes: `submit→glass` (D-042) |
| D14 | Physical panel observation | No: needs a camera or photodiode (§7) |

Rules:
- **Capture-to-send** today ends at **D6** (P1-092 renamed it `capture->sendQueue`). If D7 is added it is reported separately as capture-to-wire.
- Never reinterpret historical numbers without checking their definition, and never invent a timestamp that isn't available.
- Write completion is not remote reception, and presentation feedback is not photon emission.

## 3. Camera instrumentation boundaries

| ID | Event |
|---|---|
| C0 | Camera capture callback (not sensor exposure) |
| C1 / C2 | Encoder submission / completion |
| C3 / C4 | Transport enqueue / write completion |
| C5 | Host reception |
| C6 / C7 | Decoder submission / completion |
| C8 | Pixel transfer completion, where applicable |
| C9 | CMIO enqueue completion (not consumer presentation) |
| C10 | Consumer frame observation, where measurable |

Record the capture, encoded, received, decoded, enqueued and consumer-observed frame rates separately. Today only the rate after C9 is measured (`CameraBridge` fps).

## 4. Clock synchronization

- Use monotonic clock domains.
- Audit offset, drift, round-trip timing, uncertainty, resync, sleep/wake and transport changes.
- The iPad estimates the host clock offset from pings (`clockOffset`, `offsetSamples`).
- Never report precise one-way latency when the clock uncertainty invalidates it. Correlate events by frame and session IDs.

## 5. Required metrics

- **Display:**
  - capture-to-send, and encoder, transport and decoder latency;
  - capture-to-presentation feedback;
  - physical input-to-photon, and additional latency vs native;
  - unique presented FPS, presentation intervals and frame age;
  - missed presentation opportunities, drops by stage, repeated frames and jitter.
- **Input:** client processing, input transport, host injection timing, physical interaction to visible response, cursor, scroll and Pencil responsiveness.
- **Camera:** frame rate per stage, C0→C9, consumer-observed latency where measurable, startup, recovery, frame age and A/V skew.
- **Audio:** latency, jitter, underruns, overruns, dropouts, buffer occupancy and clock drift.
- **System:**
  - CPU, GPU and memory;
  - media-engine behavior;
  - thermal state, power and charging;
  - reconnection and failure rate.

Report P50, P95 and P99 only where there are enough observations of adequate quality.

## 6. Provisional objectives

These are engineering targets, not build 17 results or release guarantees. Numeric thresholds are approved only after the baseline is certified (§12).

| Metric | Initial | Stretch |
|---|---|---|
| Reference physical output | 2732 × 2048 | Keep native panel resolution |
| Reference refresh | 60 Hz | Higher where supported |
| Capture-to-send P50 (to D6) | ≤8 ms | ≤5 ms |
| Capture-to-send P95 | ≤12 ms | Baseline-dependent |
| Capture-to-presentation feedback P50 / P95 / P99 | ≤20 / ≤33 / ≤50 ms | Baseline-dependent |
| Additional physical latency vs native P50 | ≤16.67 ms | ≤8.33 ms |
| Additional physical latency vs native P95 | ≤33.33 ms | ≤16.67 ms |
| Eligible dropped-frame rate | ≤0.1% | ≤0.01% |
| Reconnect P95 after prerequisites are ready | ≤3 s | Baseline-dependent |

- Controlled Wi-Fi: capture-to-presentation feedback P50 ≤35 ms and P95 ≤60 ms.
- Eligible drops are counted against a controlled workload with known expected new frames. Legitimate static-content suppression is not a failure.
- Report repetition and missed opportunities separately.
- For reconnects, also record the full user-observed recovery including prerequisites; never hide prerequisite delays behind the shorter internal interval.

### Camera objectives

| Metric | Initial |
|---|---|
| Reference output | 1920 × 1080 at a 30 FPS target, 6 Mbps configured |
| C0→C9 P50 / P95 | ≤80 / ≤120 ms |
| Startup to first valid frame | ≤2 s after prerequisites are ready |
| Device-boundary absolute A/V skew | ≤40 ms |
| Continuous camera | 2 h |
| Concurrent display, camera and audio | 8 h |

Validate feasibility against the baseline, and measure consumer-observed latency separately where possible.

## 7. Physical latency methodology

- Use a high-speed camera, a photodiode system or another validated method. At 240 FPS the observation interval is about 4.17 ms; account for exposure, scanout, panel response and observation uncertainty.
- Use repeatable physical input and visible-response events, the same host workload, and a matched reference configuration.
- Compute additional latency vs native from paired observations or clearly documented comparative distributions. Subtracting unrelated percentiles is not a measured distribution.
- Measure local-cursor responsiveness separately from host app response.

## 8. Procedure

- **Setup:** comparable Release builds, an exact commit, and recorded hardware and OS versions; controlled display, camera, transport, power and thermal conditions; the same instrumentation each run.
- **Initial methodology:**
  - at least 60 s of warm-up, and at least 5 min per steady-state workload;
  - at least 5 repeated comparative trials, alternating baseline and candidate where practical;
  - at least 100 physical observations for an initial P50/P95, and at least 10,000 telemetry observations for tails.
- **Statistics:** increase samples where needed and account for correlated observations, baseline variability and uncertainty. Sample counts alone do not establish validity.
- **Overhead:** measure the instrumentation's own overhead (per-frame logs are sampled since P1-106).

## 9. Workload matrix

- **Desktop:** static desktop, text editing, web browsing, fast scrolling, window dragging, Mission Control, desktop transitions.
- **Applications:** Xcode and code editing, design apps, image editing, video playback, high-motion content.
- **Display configuration:** fine text and chroma patterns, the Retina modes and quality presets.
- **Transport:** USB-C and Wi-Fi.
- **Peripherals:** camera, microphone and speaker on, active input, and all of them together.
- **Stress and lifecycle:** CPU and GPU contention, sleep/wake, reconnection.

Use synthetic and real workloads. One synthetic workload never establishes overall performance.

## 10. Concurrent performance certification

- For each representative workload, compare four runs: baseline with peripherals off and on, and candidate with peripherals off and on.
- Measure display latency, pacing, input latency, audio continuity, camera FPS, CPU, GPU, memory, thermals and charging.
- Attribute contention to the media engines, GPU, memory bandwidth, transport, scheduling or app logic.
- Never improve the camera at the cost of unapproved display degradation.

## 11. Regression budgets

Establish baseline variability before setting numeric thresholds. For each material change:
1. Name the affected metrics and the expected gain.
2. Measure the baseline and the candidate, accounting for uncertainty.
3. Evaluate functional, performance, visual, resource and security regressions.

Accept only demonstrated gains or justified tradeoffs. Never enforce arbitrary percentages without evidence, and never silently relax an objective.

## 12. Evidence format

Each benchmark produces machine-readable evidence (JSON or CSV) with:
- **Identity:** benchmark ID, commit and build.
- **Setup:** hardware, OS, transport, configuration and workload.
- **Run:** duration, sample count and raw observations.
- **Results:** summary statistics, measurement uncertainty, the baseline comparison and the result.
- **Limits:** known limitations.

Keep the reproducible scripts in `scripts/bench/`. Never fabricate a measurement when the hardware or tools are unavailable.

### Benchmark registry

| ID | What | Script / source | Status |
|---|---|---|---|
| BENCH-M0-01 | Ultra-lane encode p50 by content cadence and frame size, from the host log `lanes:` lines | `M0_BASELINE.md` §6 (awk over `~/Library/Logs/WiredDisplayHost*.log`) | Run 2026-11-29 |
| BENCH-M0-02 | Isolated HEVC 4:4:4 10-bit encode latency vs submit interval and `CompleteFrames` | `scripts/bench/vtbench-444.swift` | Run 2026-11-29 |
| BENCH-M1-01 | Live A/B of the Ultra lane at 30 vs 60 fps content, with capture, convert and encode split | To write (BN-01) | Not run |

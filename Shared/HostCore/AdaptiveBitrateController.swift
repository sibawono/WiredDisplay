import Foundation

/// Transport-aware bitrate controller for Wi-Fi. It reacts to signs that the
/// bitrate itself is too high (frames waiting to be sent, encodes skipped for
/// that reason, dropped frames, queuing delay that stays up) and ignores single
/// RTT spikes, which on Wi-Fi come from the radio (AWDL, power save, a second
/// wireless hop) and do not go away with a lower bitrate.
/// Adjusts encoder bitrate without changing the virtual display's logical resolution.
public struct AdaptiveBitrateController: Sendable {
    public struct Config: Sendable, Equatable {
        public let minMbps: Int
        public let maxMbps: Int
        public let initialMbps: Int
        /// Queuing delay (RTT above the recent minimum) that still counts as healthy.
        public let targetDelayMs: Double
        /// Queuing delay that counts as congestion when it lasts `highDelaySamples` samples.
        public let highDelayMs: Double
        public let highDelaySamples: Int
        public let decreaseCooldown: TimeInterval
        /// How long the link must stay healthy before each step up.
        public let increaseInterval: TimeInterval
        public let increaseStepMbps: Int

        public init(minMbps: Int, maxMbps: Int, initialMbps: Int,
                    targetDelayMs: Double = 10, highDelayMs: Double = 40,
                    highDelaySamples: Int = 2,
                    decreaseCooldown: TimeInterval = 1.0,
                    increaseInterval: TimeInterval = 1.0,
                    increaseStepMbps: Int = 2) {
            self.minMbps = max(2, minMbps)
            self.maxMbps = max(self.minMbps, maxMbps)
            self.initialMbps = min(max(initialMbps, self.minMbps), self.maxMbps)
            self.targetDelayMs = targetDelayMs
            self.highDelayMs = max(targetDelayMs, highDelayMs)
            self.highDelaySamples = max(1, highDelaySamples)
            self.decreaseCooldown = decreaseCooldown
            self.increaseInterval = increaseInterval
            self.increaseStepMbps = max(1, increaseStepMbps)
        }

        /// The floor keeps a 3K desktop readable: 6 Mbit/s blurred text and
        /// smeared motion (P1-154).
        public static func wifi(ceilingMbps: Int = 50) -> Config {
            let cap = max(12, min(ceilingMbps, 80))
            return Config(minMbps: 12, maxMbps: cap, initialMbps: min(30, cap))
        }

        /// Direct peer-to-peer Wi-Fi (AWDL / llw): single wireless hop with lower
        /// base RTT and higher sustained bandwidth than a 2-hop router path.
        public static func wifiDirect(ceilingMbps: Int = 60) -> Config {
            let cap = max(18, min(ceilingMbps, 80))
            return Config(minMbps: 18, maxMbps: cap, initialMbps: min(40, cap),
                          targetDelayMs: 8, highDelayMs: 35, highDelaySamples: 2,
                          decreaseCooldown: 1.0, increaseInterval: 0.75, increaseStepMbps: 3)
        }

        public static func usb(ceilingMbps: Int = 80) -> Config {
            let cap = max(30, min(ceilingMbps, 200))
            return Config(minMbps: 30, maxMbps: cap, initialMbps: cap,
                          targetDelayMs: 5, highDelayMs: 15)
        }
    }

    /// Samples kept for the RTT baseline (pings come every 0.5 s on Wi-Fi: ~10 s).
    public static let baselineWindow = 20

    public let config: Config
    public private(set) var currentMbps: Int
    /// RTT above the lowest RTT of the last few seconds, from the last sample.
    public private(set) var lastQueuingDelayMs: Double = 0
    private var lastDecreaseTime: TimeInterval = -.infinity
    private var healthySince: TimeInterval?
    private var recentRTT: [Double] = []
    private var highDelayRun = 0

    public init(config: Config) {
        self.config = config
        self.currentMbps = config.initialMbps
    }

    /// Evaluates one telemetry sample and returns the new bitrate in Mbps if it changed.
    /// - Parameters:
    ///   - rttMs: one raw RTT sample (not smoothed), or a non-finite value when unknown.
    ///   - droppedFrames: video frames the sender dropped since the last sample.
    ///   - skippedFrames: encodes skipped since the last sample because frames were waiting to be sent.
    ///   - queueDepth: video frames waiting to be sent right now.
    public mutating func observe(rttMs: Double, droppedFrames: Int, skippedFrames: Int = 0,
                                 queueDepth: Int, now: TimeInterval) -> Int? {
        var delay = 0.0
        if rttMs.isFinite, rttMs >= 0 {
            recentRTT.append(rttMs)
            if recentRTT.count > Self.baselineWindow { recentRTT.removeFirst(recentRTT.count - Self.baselineWindow) }
            delay = max(0, rttMs - (recentRTT.min() ?? rttMs))
        }
        lastQueuingDelayMs = delay
        highDelayRun = delay > config.highDelayMs ? highDelayRun + 1 : 0

        let dropped = droppedFrames > 0
        let backlog = skippedFrames > 0 || queueDepth >= 2
        let lastingDelay = highDelayRun >= config.highDelaySamples
        if dropped || backlog || lastingDelay {
            healthySince = nil
            guard now - lastDecreaseTime >= config.decreaseCooldown else { return nil }
            let factor = dropped ? 0.75 : 0.85
            let next = max(config.minMbps, Int((Double(currentMbps) * factor).rounded(.down)))
            lastDecreaseTime = now
            guard next != currentMbps else { return nil }
            currentMbps = next
            return next
        }

        // A single spike above the target is neither congestion nor health.
        guard delay <= config.targetDelayMs, queueDepth <= 1 else {
            healthySince = nil
            return nil
        }
        guard let since = healthySince else {
            healthySince = now
            return nil
        }
        guard now - since >= config.increaseInterval else { return nil }
        healthySince = now
        let step = max(config.increaseStepMbps, currentMbps / 10)
        let next = min(config.maxMbps, currentMbps + step)
        guard next != currentMbps else { return nil }
        currentMbps = next
        return next
    }

    public mutating func reset() {
        currentMbps = config.initialMbps
        lastDecreaseTime = -.infinity
        healthySince = nil
        recentRTT = []
        highDelayRun = 0
        lastQueuingDelayMs = 0
    }
}

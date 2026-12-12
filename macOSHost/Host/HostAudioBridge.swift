import AVFoundation
import Foundation
import os
import WDHostCore
import WDMacAudio
import WDSession

/// Bridges the WiredDisplayAudio loopback devices and the session (D-017):
/// - speaker: record "iPad Speaker Tap" (what Mac apps play into "iPad Speaker") via a CoreAudio IOProc
///   -> one PCM packet per ~5 ms IO cycle -> iPad
/// - microphone: iPad PCM packets -> jitter buffer -> play into "iPad Microphone Feed",
///   which apps record as "iPad Microphone" (D-032)
///
/// Each direction starts and stops alone.
/// Recording the loopback input needs the Microphone permission (TCC) for this
/// app. Methods are called from the session queue; render/tap callbacks run on
/// CoreAudio threads and only touch the jitter buffer and `send`.
final class HostAudioBridge: @unchecked Sendable {
    private var microphoneProc: AudioDeviceIOProcID?
    private var microphoneScratch: MicRenderScratch?
    private let micRunningFlag = OSAllocatedUnfairLock(initialState: false)
    // 30 ms target / 100 ms cap: the iPad now sends a packet every IO cycle.
    private let microphoneBuffer = AudioJitterBuffer(channels: Int(SessionConstants.microphoneChannels),
                                                     targetFrames: 1440, maxFrames: 4800)
    private let send: @Sendable (AudioPacket) -> Void
    /// Diagnostics: packets each way, logged periodically.
    private let counters = OSAllocatedUnfairLock(initialState: (sent: 0, received: 0, receivedFrames: 0))

    // Local Mac speaker mirror ("Both Speakers"): feeds tapped speaker packets
    // into the Mac's own speaker with a configurable delay buffer so Mac and
    // iPad stay aligned without echo, while macOS volume keys control both.
    private let macSpeakerProvider: @Sendable () -> AudioDeviceID?
    private let localMirrorBuffer = OSAllocatedUnfairLock<AudioJitterBuffer?>(initialState: nil)
    private let mirrorLock = NSLock()
    private var localMirrorEngine: AVAudioEngine?
    private var localMirrorObserver: NSObjectProtocol?
    private var localMirrorDevice: AudioDeviceID = 0
    private var localMirrorEnabled = false
    private var localMirrorDelayMs: Double = 45
    private var localMirrorGain: Float = 1.0

    // Core Audio restarts (the driver's Install / Update / Uninstall restarts
    // coreaudiod) give the driver's devices new IDs: an IOProc or engine bound
    // to the old ID goes silent and nothing reports it. The bridge watches the
    // device list on `workQueue` (the owner's audio queue) and binds again.
    private let workQueue: DispatchQueue?
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var revalidateScheduled = false
    private var serviceRestarted = false
    /// What the session asked for, kept while the device is missing so the
    /// direction starts once the driver is back. Accessed on `workQueue`.
    private var speakerWanted = false
    private var microphoneWanted = false
    private var microphoneDevice: AudioDeviceID = 0
    /// PLW-06: watch `iPad Speaker` (`kAudioDevicePropertyDeviceIsRunningSomewhere`) so the
    /// tap IOProc runs only while an app plays audio, releasing coreaudiod's idle-sleep assertion.
    private var speakerOutputDevice: AudioDeviceID = 0
    private var speakerRunningListener: AudioObjectPropertyListenerBlock?
    private var speakerIdleStopWork: DispatchWorkItem?
    private static let speakerIdleGrace: TimeInterval = 3.0

    private let localMirrorPlacement = OSAllocatedUnfairLock<SpeakerPlacement>(initialState: .standard)

    init(macSpeaker: @escaping @Sendable () -> AudioDeviceID? = { nil },
         localMirrorEnabled: Bool = false, localMirrorDelayMs: Double = 45, localMirrorGain: Float = 1.0,
         localMirrorPlacement: SpeakerPlacement = .standard,
         workQueue: DispatchQueue? = nil,
         send: @escaping @Sendable (AudioPacket) -> Void) {
        self.workQueue = workQueue
        self.macSpeakerProvider = macSpeaker
        self.localMirrorEnabled = localMirrorEnabled
        self.localMirrorDelayMs = localMirrorDelayMs
        self.localMirrorGain = min(max(localMirrorGain, 0), 1.5)
        self.localMirrorPlacement.withLock { $0 = localMirrorPlacement }
        let counters = counters
        let mirrorBuffer = localMirrorBuffer
        let placementLock = self.localMirrorPlacement
        self.send = { packet in
            if let mirror = mirrorBuffer.withLock({ $0 }) {
                mirror.push(packet)
                let placement = placementLock.withLock { $0 }
                if placement != .standard {
                    let shaped = AudioPacket(
                        channels: packet.channels,
                        samples: AcousticStageDSP.processIPadSamples(packet.samples, channels: Int(packet.channels), placement: placement)
                    )
                    send(shaped)
                } else {
                    send(packet)
                }
            } else {
                send(packet)
            }
            let sent = counters.withLock { $0.sent += 1; return $0.sent }
            if sent == 1 || sent % 5000 == 0 { Log.info("audio: speaker packets sent to iPad: \(sent)") }
        }
        if let workQueue { watchDevices(on: workQueue) }
    }

    deinit {
        unwatchSpeakerOutputActivity()
        for (address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, workQueue, block)
        }
        stopAll()
    }

    // MARK: Core Audio restarts

    private func watchDevices(on queue: DispatchQueue) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyServiceRestarted] {
            var address = AudioObjectPropertyAddress(mSelector: selector,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            let restart = selector == kAudioHardwarePropertyServiceRestarted
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self else { return }
                if restart { self.serviceRestarted = true }
                self.scheduleRevalidate()
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block) == noErr {
                listeners.append((address, block))
            }
        }
    }

    /// The list changes several times while coreaudiod comes back: wait for it to settle.
    private func scheduleRevalidate() {
        guard !revalidateScheduled, let workQueue else { return }
        revalidateScheduled = true
        workQueue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.revalidateScheduled = false
            self.revalidate()
        }
    }

    /// Binds each wanted direction to the driver's current device again when
    /// the device it runs on is gone, has a new ID, or Core Audio restarted.
    /// Called on `workQueue`.
    func revalidate() {
        let restarted = serviceRestarted
        serviceRestarted = false
        var rebound = restarted
        if speakerWanted {
            let current = try? AudioDevices.find(.speakerTap)
            let outputID = try? AudioDevices.find(.speaker)
            if restarted || outputID != speakerOutputDevice {
                unwatchSpeakerOutputActivity()
                watchSpeakerOutputActivity()
            }
            let shouldRun = workQueue == nil || (outputID.map(AudioDevices.isRunningSomewhere) ?? false)
            if !shouldRun {
                if speakerProc != nil { stopSpeakerProc() }
            } else if speakerProc == nil || current != speakerDevice || restarted {
                if speakerProc != nil {
                    Log.info("audio: speaker device \(speakerDevice) -> \(current.map { "\($0)" } ?? "missing")\(restarted ? " (Core Audio restarted)" : ""); binding again")
                }
                stopSpeakerProc()
                if current != nil {
                    rebound = true
                    do { try startSpeakerProc() } catch { Log.warn("audio: speaker could not bind again: \(error)") }
                }
            }
        }
        if microphoneWanted {
            let current = try? AudioDevices.find(.microphoneFeed)
            if microphoneProc == nil || current != microphoneDevice || restarted {
                if microphoneProc != nil {
                    Log.info("audio: microphone device \(microphoneDevice) -> \(current.map { "\($0)" } ?? "missing")\(restarted ? " (Core Audio restarted)" : ""); binding again")
                }
                stopMicrophoneProc()
                if current != nil {
                    rebound = true
                    do { try startMicrophoneProc() } catch { Log.warn("audio: microphone could not bind again: \(error)") }
                }
            }
        }
        // The Mac speaker's ID can change too, and a mirror stopped while the
        // devices were gone is started again here.
        if restarted { stopLocalMirror() }
        reconcileLocalMirror()
        if rebound { scheduleHealthCheck() }
    }

    /// Posted (any thread) when audio stays dead after Core Audio came back
    /// although the driver is there: the host then relaunches itself.
    static let audioStuckNotification = Notification.Name("dev.wireddisplay.host.audioStuck")
    private var healthCheckScheduled = false

    /// After binding again: the speaker IOProc must be cycling (it runs even in
    /// silence) and the microphone engine running, whenever the session wants
    /// them and the driver's device exists. A missing driver (uninstalled) is
    /// not a failure.
    private func scheduleHealthCheck() {
        guard !healthCheckScheduled, let workQueue else { return }
        healthCheckScheduled = true
        workQueue.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            let before = self.speakerFifo?.ioCycles
            workQueue.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                self.healthCheckScheduled = false
                var problems: [String] = []
                if self.speakerWanted, (try? AudioDevices.find(.speakerTap)) != nil {
                    let outputActive = (try? AudioDevices.find(.speaker)).map(AudioDevices.isRunningSomewhere) ?? true
                    if outputActive {
                        let after = self.speakerFifo?.ioCycles
                        let stalled = self.speakerProc == nil || after == nil
                            || (before != nil && after == before)
                            || (before == nil && after == 0)
                        if stalled {
                            problems.append("speaker IO not running (\(before.map(String.init) ?? "none") -> \(after.map(String.init) ?? "none") cycles)")
                        }
                    }
                }
                if self.microphoneWanted, (try? AudioDevices.find(.microphoneFeed)) != nil,
                   self.microphoneProc == nil {
                    problems.append("microphone IO not running")
                }
                if problems.isEmpty {
                    Log.info("audio: healthy after Core Audio changed (speaker \(self.speakerWanted ? "running" : "off"), microphone \(self.microphoneWanted ? "running" : "off"))")
                } else {
                    Log.warn("audio: still dead after Core Audio changed: \(problems.joined(separator: "; "))")
                    NotificationCenter.default.post(name: Self.audioStuckNotification, object: nil)
                }
            }
        }
    }

    var isSpeakerRunning: Bool { speakerProc != nil }
    var isSpeakerWanted: Bool { speakerWanted }
    var isMicrophoneRunning: Bool { microphoneProc != nil }

    // MARK: speaker (Mac -> iPad, optional local Mac mirror)

    /// IO buffer requested from CoreAudio for both bridges: 240 frames = 5 ms.
    /// Replaces AVAudioEngine taps, which delivered ~100 ms chunks (step 2).
    static let ioBufferFrames: UInt32 = 240

    private var speakerDevice: AudioDeviceID = 0
    private var speakerProc: AudioDeviceIOProcID?
    private var speakerFifo: SpeakerFifo?

    func startSpeaker() throws {
        speakerWanted = true
        if workQueue != nil {
            _ = try AudioDevices.find(.speakerTap) // fail fast if driver is not installed
            watchSpeakerOutputActivity()
            let outputID = try? AudioDevices.find(.speaker)
            if outputID.map(AudioDevices.isRunningSomewhere) ?? true {
                speakerIdleStopWork?.cancel()
                speakerIdleStopWork = nil
                try startSpeakerProc()
            } else {
                Log.info("audio: speaker armed on-demand (idle; tap starts when Mac plays audio)")
            }
        } else {
            try startSpeakerProc()
        }
    }

    private func watchSpeakerOutputActivity() {
        guard let workQueue, let outputID = try? AudioDevices.find(.speaker) else { return }
        if speakerOutputDevice == outputID && speakerRunningListener != nil { return }
        unwatchSpeakerOutputActivity()
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.syncSpeakerTapToPlayback()
        }
        if AudioObjectAddPropertyListenerBlock(outputID, &address, workQueue, block) == noErr {
            speakerOutputDevice = outputID
            speakerRunningListener = block
        }
    }

    private func unwatchSpeakerOutputActivity() {
        speakerIdleStopWork?.cancel()
        speakerIdleStopWork = nil
        guard speakerOutputDevice != 0, let block = speakerRunningListener else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectRemovePropertyListenerBlock(speakerOutputDevice, &address, workQueue, block)
        speakerOutputDevice = 0
        speakerRunningListener = nil
    }

    private func syncSpeakerTapToPlayback() {
        guard speakerWanted else {
            stopSpeakerProc()
            return
        }
        guard let outputID = try? AudioDevices.find(.speaker) else {
            stopSpeakerProc()
            return
        }
        if AudioDevices.isRunningSomewhere(outputID) {
            speakerIdleStopWork?.cancel()
            speakerIdleStopWork = nil
            if speakerProc == nil {
                do {
                    try startSpeakerProc()
                } catch {
                    Log.warn("audio: on-demand speaker start failed: \(error)")
                }
            }
        } else if speakerProc != nil, speakerIdleStopWork == nil, let workQueue {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.speakerIdleStopWork = nil
                guard self.speakerWanted, self.speakerProc != nil else { return }
                let stillPlaying = (try? AudioDevices.find(.speaker)).map(AudioDevices.isRunningSomewhere) ?? false
                guard !stillPlaying else { return }
                self.stopSpeakerProc()
                Log.info("audio: speaker idle for \(Int(Self.speakerIdleGrace)) s; paused tap (releases coreaudiod sleep assertion)")
            }
            speakerIdleStopWork = work
            workQueue.asyncAfter(deadline: .now() + Self.speakerIdleGrace, execute: work)
        }
    }

    private func startSpeakerProc() throws {
        guard speakerProc == nil else { return }
        let device = try AudioDevices.find(.speakerTap)
        let frames = AudioDevices.setBufferFrameSize(device, frames: Self.ioBufferFrames)
        Log.info("audio: speaker capture from device \(device), IO buffer \(frames) frames, microphone TCC " +
                 "\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) (3 = authorized)")
        // The real-time IO thread only converts into a preallocated FIFO;
        // packets are built, encrypted and queued on a normal thread (audit
        // B-7: allocating, locking and encrypting on the IO thread risks
        // dropouts when the Mac is busy).
        let fifo = SpeakerFifo(channels: Int(SessionConstants.speakerChannels))
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, device, nil, Self.makeSpeakerIOBlock(fifo: fifo))
        guard status == noErr, let procID else { throw AudioDevices.Error.coreAudio("create speaker IOProc", status) }
        fifo.startSender(send)
        let started = AudioDeviceStart(device, procID)
        guard started == noErr else {
            AudioDeviceDestroyIOProcID(device, procID)
            fifo.stopSender()
            throw AudioDevices.Error.coreAudio("start speaker IOProc", started)
        }
        speakerDevice = device
        speakerProc = procID
        speakerFifo = fifo
        Log.info("audio: speaker bridge started (iPad Speaker -> iPad, IOProc)")
        reconcileLocalMirror()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            Log.info("audio: speaker IO check after 3 s: \(fifo.ioCycles) IO cycles, \(fifo.overflows) overflows")
        }
    }

    func stopSpeaker() {
        speakerWanted = false
        unwatchSpeakerOutputActivity()
        stopSpeakerProc()
    }

    private func stopSpeakerProc() {
        stopLocalMirror()
        guard let procID = speakerProc else { return }
        AudioDeviceStop(speakerDevice, procID)
        AudioDeviceDestroyIOProcID(speakerDevice, procID)
        speakerProc = nil
        speakerFifo?.stopSender()
        speakerFifo = nil
        Log.info("audio: speaker bridge stopped")
    }

    /// Updates "Both Speakers" settings (called on `audioQueue`).
    func setLocalMirror(enabled: Bool, delayMs: Double, gain: Float, placement: SpeakerPlacement = .standard) {
        mirrorLock.lock()
        localMirrorEnabled = enabled
        localMirrorDelayMs = min(max(delayMs, 0), 120)
        localMirrorGain = min(max(gain, 0), 1.5)
        mirrorLock.unlock()
        localMirrorPlacement.withLock { $0 = placement }
        reconcileLocalMirror()
    }

    private let stereoTestQueue = DispatchQueue(label: "wireddisplay.host.audio.stereotest", qos: .userInteractive)
    private let stereoTestGeneration = OSAllocatedUnfairLock(initialState: UInt64(0))

    /// Plays a gentle 1.5 s Left -> Center -> Right stereo chime through the active
    /// speaker pipeline (both iPad + Mac mirror, shaped by current Acoustic placement & Sync delay).
    func playStereoTest() {
        let gen = stereoTestGeneration.withLock { g -> UInt64 in g &+= 1; return g }
        // Ensure the local Mac mirror is awake if Both Speakers is enabled even when no Mac app is playing.
        if localMirrorEnabled && !isSpeakerRunning && speakerWanted {
            try? startSpeaker()
        }
        let chunks = AcousticStageDSP.generateStereoTestChunks(sampleRate: Int(SessionConstants.audioSampleRate), chunkFrames: 480)
        let sendPacket = self.send
        let genLock = self.stereoTestGeneration
        stereoTestQueue.async {
            for (index, samples) in chunks.enumerated() {
                if genLock.withLock({ $0 != gen }) { return }
                let packet = AudioPacket(channels: SessionConstants.speakerChannels, samples: samples)
                sendPacket(packet)
                if index < chunks.count - 1 {
                    Thread.sleep(forTimeInterval: 0.010)
                }
            }
        }
    }

    /// Keeps the Mac speaker mirror running iff enabled, speaker is active, and
    /// the iPad microphone is off (Mac speaker output cannot be echo-cancelled
    /// by the iPad's AEC).
    private func reconcileLocalMirror() {
        mirrorLock.lock()
        defer { mirrorLock.unlock() }
        guard localMirrorEnabled, isSpeakerRunning, !isMicrophoneRunning,
              let device = macSpeakerProvider(), device != 0 else {
            stopLocalMirrorLocked()
            return
        }
        let targetFrames = max(Int((localMirrorDelayMs * SessionConstants.audioSampleRate / 1000.0).rounded()),
                               Int(Self.ioBufferFrames))
        let maxFrames = max(targetFrames + 2400, 4800)
        if let engine = localMirrorEngine, engine.isRunning, localMirrorDevice == device {
            engine.mainMixerNode.outputVolume = localMirrorGain
            // Delay slider moved: swap the jitter buffer without restarting AVAudioEngine.
            let currentTarget = localMirrorBuffer.withLock { $0?.targetFrames }
            if currentTarget != targetFrames {
                let updated = AudioJitterBuffer(channels: Int(SessionConstants.speakerChannels),
                                                targetFrames: targetFrames, maxFrames: maxFrames)
                localMirrorBuffer.withLock { $0 = updated }
            }
            return
        }
        stopLocalMirrorLocked()
        do {
            let buffer = AudioJitterBuffer(channels: Int(SessionConstants.speakerChannels),
                                           targetFrames: targetFrames, maxFrames: maxFrames)
            localMirrorBuffer.withLock { $0 = buffer }
            let engine = AVAudioEngine()
            try AudioDevices.bind(engine.outputNode, to: device)
            AudioDevices.setBufferFrameSize(device, frames: Self.ioBufferFrames)
            let speakerProfile = Self.detectSpeakerProfile(for: device)
            let source = Self.makeMirrorSource(
                bufferLock: localMirrorBuffer,
                placementLock: localMirrorPlacement,
                speakerProfile: speakerProfile
            )
            engine.attach(source)
            let sourceFormat = AVAudioFormat(standardFormatWithSampleRate: SessionConstants.audioSampleRate, channels: 2)
            engine.connect(source, to: engine.mainMixerNode, format: sourceFormat)
            // Explicitly connect mainMixerNode -> outputNode with format: nil so AVAudioEngine
            // adapts cleanly to hardware sample rates (44.1 / 48 kHz) and multi-channel MacBook Pro speakers.
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
            engine.mainMixerNode.outputVolume = localMirrorGain
            engine.prepare()
            try engine.start()
            localMirrorEngine = engine
            localMirrorDevice = device
            let deviceName = AudioDevices.all().first(where: { $0.id == device })?.name ?? "id=\(device)"
            Log.info("audio: Mac speaker mirror started on \(deviceName) (id=\(device), profile \(speakerProfile.rawValue), sync delay \(Int(localMirrorDelayMs.rounded())) ms, level \(Int((localMirrorGain * 100).rounded()))%)")
            localMirrorObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { [weak self] _ in
                let targetQueue = self?.workQueue ?? DispatchQueue.global(qos: .userInitiated)
                targetQueue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.reconcileLocalMirror()
                }
            }
        } catch {
            localMirrorBuffer.withLock { $0 = nil }
            Log.warn("audio: Mac speaker mirror could not start: \(error)")
        }
    }

    private func stopLocalMirror() {
        mirrorLock.lock()
        defer { mirrorLock.unlock() }
        stopLocalMirrorLocked()
    }

    private func stopLocalMirrorLocked() {
        localMirrorBuffer.withLock { $0 = nil }
        if let observer = localMirrorObserver {
            NotificationCenter.default.removeObserver(observer)
            localMirrorObserver = nil
        }
        guard let engine = localMirrorEngine else { return }
        engine.stop()
        localMirrorEngine = nil
        localMirrorDevice = 0
        Log.info("audio: Mac speaker mirror stopped")
    }

    /// Converts each IO cycle's input (Float32, interleaved or not) into
    /// 16-bit stereo in the FIFO. No allocation, no blocking lock.
    private nonisolated static func makeSpeakerIOBlock(fifo: SpeakerFifo) -> AudioDeviceIOBlock {
        return { _, inputData, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            guard let first = list.first, first.mData != nil else { return }
            fifo.write(list)
        }
    }

    // MARK: microphone (iPad -> Mac)

    func startMicrophone() throws {
        microphoneWanted = true
        try startMicrophoneProc()
    }

    /// Direct CoreAudio HAL IOProc pinned to the hidden `iPad Microphone Feed` device.
    /// Unlike `AVAudioEngine`, a HAL IOProc can never silently revert to the system
    /// default output (`iPad Speaker` or Mac Speaker) when call apps (Meet/Zoom)
    /// change routes or trigger audio configuration changes.
    private func startMicrophoneProc() throws {
        guard microphoneProc == nil else { return }
        let device = try AudioDevices.find(.microphoneFeed)
        let frames = AudioDevices.setBufferFrameSize(device, frames: Self.ioBufferFrames)
        microphoneBuffer.reset()
        let scratch = MicRenderScratch(capacityFrames: 4096)
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(
            &procID, device, nil,
            Self.makeMicrophoneIOBlock(buffer: microphoneBuffer, scratch: scratch)
        )
        guard status == noErr, let procID else {
            throw AudioDevices.Error.coreAudio("create microphone IOProc", status)
        }
        let started = AudioDeviceStart(device, procID)
        guard started == noErr else {
            AudioDeviceDestroyIOProcID(device, procID)
            throw AudioDevices.Error.coreAudio("start microphone IOProc", started)
        }
        microphoneProc = procID
        microphoneDevice = device
        microphoneScratch = scratch
        micRunningFlag.withLock { $0 = true }
        reconcileLocalMirror()
        Log.info("audio: microphone bridge started (iPad -> iPad Microphone, IOProc on device \(device), buffer \(frames) frames)")
    }

    func stopMicrophone() {
        microphoneWanted = false
        stopMicrophoneProc()
    }

    private func stopMicrophoneProc() {
        guard let procID = microphoneProc else { return }
        AudioDeviceStop(microphoneDevice, procID)
        AudioDeviceDestroyIOProcID(microphoneDevice, procID)
        microphoneProc = nil
        microphoneDevice = 0
        microphoneScratch = nil
        micRunningFlag.withLock { $0 = false }
        microphoneBuffer.reset()
        reconcileLocalMirror()
        Log.info("audio: microphone bridge stopped; jitter stats \(microphoneBuffer.stats)")
    }

    /// Real-time CoreAudio IO callback for `iPad Microphone Feed`. Zero allocations.
    private nonisolated static func makeMicrophoneIOBlock(
        buffer: AudioJitterBuffer,
        scratch: MicRenderScratch
    ) -> AudioDeviceIOBlock {
        return { _, _, _, outputData, _ in
            let list = UnsafeMutableAudioBufferListPointer(outputData)
            guard let first = list.first, let firstRaw = first.mData else { return }
            if list.count == 1 {
                let channels = max(Int(first.mNumberChannels), 1)
                let totalFrames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels)
                let dst = firstRaw.assumingMemoryBound(to: Float.self)
                var offset = 0
                while offset < totalFrames {
                    let chunk = min(totalFrames - offset, scratch.capacityFrames)
                    buffer.pull(scratch.left, scratch.right, frames: chunk)
                    for i in 0..<chunk {
                        let base = (offset + i) * channels
                        dst[base] = scratch.left[i]
                        if channels >= 2 {
                            dst[base + 1] = scratch.right[i]
                            for c in 2..<channels { dst[base + c] = scratch.right[i] }
                        }
                    }
                    offset += chunk
                }
            } else {
                let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                let left = firstRaw.assumingMemoryBound(to: Float.self)
                let right = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : nil
                buffer.pull(left, right, frames: frames)
            }
        }
    }

    /// From the network; cheap and thread-safe.
    func pushMicrophone(_ packet: AudioPacket) {
        microphoneBuffer.push(packet)
        let (count, frames) = counters.withLock { c -> (Int, Int) in
            c.received += 1
            c.receivedFrames += packet.frameCount
            return (c.received, c.receivedFrames)
        }
        if count == 1 || count % 2000 == 0 {
            let peak = packet.samples.map { abs(Int($0)) }.max() ?? 0
            let ioRunning = micRunningFlag.withLock { $0 }
            Log.info("audio: microphone packets from iPad: \(count) (\(frames) frames, last peak \(peak)/32767, " +
                     "IOProc \(ioRunning ? "running" : "NOT running"), jitter \(microphoneBuffer.stats))")
        }
    }

    func stopAll() {
        stopSpeaker()
        stopMicrophone()
    }

    /// Built outside any actor so the render block is not main-actor isolated.
    private nonisolated static func makeSource(buffer: AudioJitterBuffer) -> AVAudioSourceNode {
        let format = AVAudioFormat(standardFormatWithSampleRate: SessionConstants.audioSampleRate, channels: 2)!
        return AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(bufferList)
            // No array here: render callbacks must not allocate (audit C-5).
            let first = list.count > 0 ? list[0].mData?.assumingMemoryBound(to: Float.self) : nil
            let second = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : nil
            buffer.pull(first, second, frames: Int(frameCount))
            return noErr
        }
    }

    /// Auto-detects whether the active Mac mirror output is a tiny compact built-in driver
    /// (Mac mini / Mac Studio / Mac Pro), a multi-speaker MacBook/iMac array, or external speakers.
    private static func detectSpeakerProfile(for device: AudioDeviceID) -> MacSpeakerProfile {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var transportAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let hasTransport = AudioObjectGetPropertyData(device, &transportAddr, 0, nil, &size, &transport) == noErr
        var isBuiltInSpeaker = hasTransport && transport == kAudioDeviceTransportTypeBuiltIn

        if isBuiltInSpeaker {
            // 3.5 mm headphone / line-out jack shares built-in transport but uses data source 'hdpn'.
            var dataSource: UInt32 = 0
            var dsSize = UInt32(MemoryLayout<UInt32>.size)
            var dsAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDataSource,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(device, &dsAddr, 0, nil, &dsSize, &dataSource) == noErr {
                let headphoneFourCC: UInt32 = 0x6864706E // 'hdpn'
                if dataSource == headphoneFourCC {
                    isBuiltInSpeaker = false
                }
            }
        }
        return MacSpeakerProfile.classify(
            modelIdentifier: MacSpeakerProfile.currentMacModelIdentifier(),
            isBuiltInSpeaker: isBuiltInSpeaker
        )
    }

    /// Render block for the local Mac speaker mirror; reads the current buffer and acoustic
    /// placement live without restarting the engine (RT-safe: zero heap allocations).
    private nonisolated static func makeMirrorSource(
        bufferLock: OSAllocatedUnfairLock<AudioJitterBuffer?>,
        placementLock: OSAllocatedUnfairLock<SpeakerPlacement>,
        speakerProfile: MacSpeakerProfile
    ) -> AVAudioSourceNode {
        let format = AVAudioFormat(standardFormatWithSampleRate: SessionConstants.audioSampleRate, channels: 2)!
        var dsp = AcousticStageDSP(speakerProfile: speakerProfile)
        return AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(bufferList)
            let first = list.count > 0 ? list[0].mData?.assumingMemoryBound(to: Float.self) : nil
            let second = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : nil
            if let buffer = bufferLock.withLock({ $0 }) {
                buffer.pull(first, second, frames: Int(frameCount))
                let placement = placementLock.withLock { $0 }
                dsp.processMacMirror(left: first, right: second, frames: Int(frameCount), placement: placement)
            } else {
                let count = Int(frameCount)
                first?.update(repeating: 0, count: count)
                second?.update(repeating: 0, count: count)
            }
            return noErr
        }
    }
}

/// Single-producer (CoreAudio IO thread) / single-consumer (sender thread)
/// sample FIFO for the speaker bridge. The producer never allocates and only
/// try-locks: if the sender happens to hold the lock, that one IO cycle
/// (5 ms) is dropped and counted rather than blocking the IO thread.
final class SpeakerFifo: @unchecked Sendable {
    let channels: Int
    /// One second of audio: far more than the sender ever leaves behind.
    private let capacityFrames = 48_000
    private let storage: UnsafeMutablePointer<Int16>
    /// Preallocated scratch buffer for the sender thread so `drain()` never
    /// allocates while holding `lock` (avoids contending with the RT IO thread).
    private let drainScratch: UnsafeMutablePointer<Int16>
    private var readFrame = 0, writeFrame = 0, count = 0
    /// Heap-allocated: an os_unfair_lock must not move (no `&property`).
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let pointer = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        pointer.initialize(to: os_unfair_lock())
        return pointer
    }()
    private let wake = DispatchSemaphore(value: 0)
    private var signaled = false
    private var running = false
    private var cycles = 0, dropped = 0

    init(channels: Int) {
        self.channels = channels
        storage = .allocate(capacity: capacityFrames * channels)
        drainScratch = .allocate(capacity: SessionConstants.maxAudioFramesPerPacket * channels)
    }

    deinit {
        storage.deallocate()
        drainScratch.deallocate()
        lock.deallocate()
    }

    var ioCycles: Int { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return cycles }
    var overflows: Int { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return dropped }

    /// IO thread.
    func write(_ list: UnsafeMutableAudioBufferListPointer) {
        guard os_unfair_lock_trylock(lock) else { return }
        cycles += 1
        let first = list[0]
        let interleaved = list.count == 1
        let sourceChannels = interleaved ? max(Int(first.mNumberChannels), 1) : 1
        let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * sourceChannels)
        if frames > capacityFrames - count {
            dropped += 1
        } else {
            for frame in 0..<frames {
                let base = writeFrame * channels
                for channel in 0..<channels {
                    let value: Float
                    if interleaved {
                        let floats = first.mData!.assumingMemoryBound(to: Float.self)
                        value = floats[frame * sourceChannels + min(channel, sourceChannels - 1)]
                    } else {
                        let buffer = list[min(channel, list.count - 1)]
                        value = buffer.mData.map { $0.assumingMemoryBound(to: Float.self)[frame] } ?? 0
                    }
                    storage[base + channel] = Int16((max(-1, min(1, value)) * 32767).rounded())
                }
                writeFrame = (writeFrame + 1) % capacityFrames
            }
            count += frames
        }
        let shouldWake = frames > 0 && !signaled
        if shouldWake { signaled = true }
        os_unfair_lock_unlock(lock)
        if shouldWake { wake.signal() }
    }

    /// Everything buffered so far, oldest first (sender thread). Copies out
    /// under the lock into `drainScratch` and allocates the `[Int16]` outside.
    private func drain() -> [Int16] {
        os_unfair_lock_lock(lock)
        let frames = min(count, SessionConstants.maxAudioFramesPerPacket)
        guard frames > 0 else {
            signaled = false
            os_unfair_lock_unlock(lock)
            return []
        }
        let firstFrames = min(frames, capacityFrames - readFrame)
        let firstSamples = firstFrames * channels
        drainScratch.update(from: storage + readFrame * channels, count: firstSamples)
        let remainingSamples = (frames - firstFrames) * channels
        if remainingSamples > 0 {
            (drainScratch + firstSamples).update(from: storage, count: remainingSamples)
        }
        readFrame = (readFrame + frames) % capacityFrames
        count -= frames
        os_unfair_lock_unlock(lock)
        return Array(UnsafeBufferPointer(start: drainScratch, count: frames * channels))
    }

    func startSender(_ send: @escaping @Sendable (AudioPacket) -> Void) {
        os_unfair_lock_lock(lock); running = true; os_unfair_lock_unlock(lock)
        let channels = UInt8(channels)
        let thread = Thread { [self] in
            while true {
                wake.wait()
                os_unfair_lock_lock(lock); let keepGoing = running; os_unfair_lock_unlock(lock)
                guard keepGoing else { return }
                while case let samples = drain(), !samples.isEmpty {
                    send(AudioPacket(channels: channels, samples: samples))
                }
            }
        }
        thread.qualityOfService = .userInteractive
        thread.name = "wireddisplay.speaker-sender"
        thread.start()
    }

    func stopSender() {
        os_unfair_lock_lock(lock)
        running = false
        signaled = true
        os_unfair_lock_unlock(lock)
        wake.signal()
    }
}

/// Preallocated stereo Float32 scratch buffers for the real-time microphone HAL IOProc.
private final class MicRenderScratch: @unchecked Sendable {
    let capacityFrames: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>

    init(capacityFrames: Int) {
        self.capacityFrames = capacityFrames
        self.left = .allocate(capacity: capacityFrames)
        self.right = .allocate(capacity: capacityFrames)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }
}

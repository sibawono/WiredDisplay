import AVFoundation
import SwiftUI
import UIKit
import VideoToolbox
import WDSession

/// Owns the long-lived objects. Created once; the session is built on first
/// activation because the screen's size is only reliable once a scene exists.
@MainActor
final class AppModel {
    let connection = ConnectionModel()
    let videoView = VideoView(frame: .zero)
    let audio = ClientAudio()
    let camera = ClientCamera()
    private(set) var session: ClientSession?
    private var sink: SwitchableSink?

    /// Removes the last picture from the video view, after the session ended and the desktop
    /// has receded (P1-178).
    func clearVideoImage() { sink?.flush(removingImage: true) }

    /// Metal renderer (D-040, on by default), remembered.
    func setMetalRenderer(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: VideoView.metalRendererKey)
        let usable = on && videoView.metalRenderer != nil
        videoView.usesMetal = usable
        sink?.select(metal: usable)
        ClientLog.write("renderer: \(usable ? "Metal" : "system display layer")")
    }
    /// Diagnostics: the E-05 loopback echo on 127.0.0.1:9000, so cable
    /// throughput can be measured with `wd-usbmux-probe echo` without swapping
    /// apps (free teams cannot register more App IDs). Foreground only.
    private let echoLog = EventLog()
    private lazy var echo = EchoServer(events: echoLog)
    /// Off unless asked for (audit C-7): launch with `-diagnosticEcho YES`
    /// (e.g. `xcrun devicectl device process launch … -- -diagnosticEcho YES`).
    private var echoEnabled: Bool { UserDefaults.standard.bool(forKey: "diagnosticEcho") }

    private var inBackground = false
    private var reconnectWork: DispatchWorkItem?
    /// What the user turned on; a failed start clears `audio`'s state but not this.
    private var wantedAudio = (speaker: false, microphone: false)
    /// Exposed for the Speaker toggle so toggling speaker while disconnected preserves mic intent.
    var wantedMicrophone: Bool { wantedAudio.microphone }
    /// The webcam the user (or the Mac) asked for. The camera itself runs only while a Mac
    /// session is up and the app is in front (audit 2026-11-29 #3, #4).
    private var wantedCamera = false
    private var macConnected = false
    /// Generation counters invalidate in-flight async OS permission prompts if the user
    /// disables the peripheral, disconnects, or backgrounds the app before the prompt resolves (CAM-003).
    private var cameraRequestGeneration: UInt64 = 0
    private var micRequestGeneration: UInt64 = 0

    /// In the background the session lives only as long as audio does.
    private func audioInterrupted(began: Bool) {
        guard inBackground, audio.isActive else { return }
        if began {
            session?.stop(reason: "audio interrupted in the background")
        } else {
            session?.start()
        }
    }

    func activate() {
        ClientLog.write("app active")
        reconnectWork?.cancel()
        reconnectWork = nil
        inBackground = false
        videoView.metalRenderer?.setBackgrounded(false)
        resumeCameraIfWanted()
        if wantedAudio.microphone && macConnected && !audio.microphoneOn {
            audio.apply(speaker: wantedAudio.speaker, microphone: true)
        }
        videoView.isHidden = false
        if session == nil {
            let sink = SwitchableSink(standard: DisplayLayerSink(videoView.displayLayer.sampleBufferRenderer),
                                      metal: videoView.metalRenderer)
            self.sink = sink
            // Metal is the default since the user found it better (D-040).
            setMetalRenderer(UserDefaults.standard.object(forKey: VideoView.metalRendererKey) as? Bool ?? true)
            let session = ClientSession(model: connection, renderer: sink,
                                        hello: makeHello(), speakerSink: audio.speakerBuffer)
            videoView.onInput = { [weak session] event in session?.send(event) }
            videoView.onMacAction = { [weak self] action in self?.handleMacAction(action) }
            audio.onMicrophone = { [weak session] packet in session?.sendMicrophone(packet) }
            audio.onError = { [weak self] message in self?.connection.lastError = message }
            camera.onFrame = { [weak session] annexB, isKeyframe, ts in
                session?.sendCameraFrame(annexB, keyframe: isKeyframe, timestampNanos: ts)
            }
            camera.onError = { [weak self] message in self?.connection.lastError = message }
            camera.onStateChange = { [weak self, weak session] enabled, centerStage, supported in
                guard let self else { return }
                connection.cameraOn = enabled
                connection.cameraCenterStage = centerStage
                connection.cameraCenterStageSupported = supported
                session?.setCameraState(enabled: enabled, centerStage: centerStage)
            }
            session.onCameraStateRequest = { [weak self] enabled, centerStage in
                self?.setCamera(enabled: enabled, centerStage: centerStage)
            }
            session.onCameraKeyframeRequest = { [weak camera] in
                camera?.requestKeyframe()
            }
            session.onMacSession = { [weak self] connected in
                self?.macSessionChanged(connected)
            }
            audio.onStateChange = { [weak self, weak session] speaker, microphone in
                guard let self else { return }
                connection.speakerOn = speaker
                connection.microphoneOn = microphone
                session?.setAudioRoute(speaker: speaker, microphone: microphone)
                // Without audio iPadOS suspends the app; an open listener would then accept and never answer.
                if inBackground, !speaker, !microphone { session?.stop(reason: "audio stopped in the background") }
            }
            // iPadOS snapshots the app for the switcher right after this; hide the Mac desktop first.
            NotificationCenter.default.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.videoView.isHidden = true }
            }
            NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                                   queue: .main) { [weak self] note in
                let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                    == AVAudioSession.InterruptionType.began.rawValue
                MainActor.assumeIsolated { self?.audioInterrupted(began: began) }
            }
            session.onBrightness = { [weak self] value in self?.applyBrightness(value) }
            videoView.onShapeChange = { [weak self] portrait in self?.viewShapeChanged(portrait: portrait) }
            session.onCursor = { [weak self] x, y, visible in self?.videoView.setCursor(x: x, y: y, visible: visible) }
            session.onMacVolume = { [weak self] _, muted in self?.videoView.setMacMuted(muted) }
            session.onCursorImage = { [weak self] image in
                self?.videoView.setCursorImage(png: image.png, width: image.width, height: image.height,
                                               hotX: image.hotX, hotY: image.hotY)
            }
            NotificationCenter.default.addObserver(forName: UIScreen.brightnessDidChangeNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportBrightness() }
            }
            UIDevice.current.isBatteryMonitoringEnabled = true
            NotificationCenter.default.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportBattery() }
            }
            NotificationCenter.default.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportBattery() }
            }
            self.session = session
            // Mac audio on the iPad speaker is on by default; the microphone is not.
            setAudio(speaker: true, microphone: false)
        } else if !audio.isRunning, wantedAudio.speaker || wantedAudio.microphone {
            // Audio that stopped while away (interruption or another app holding the session) comes back with the app.
            setAudio(speaker: wantedAudio.speaker, microphone: wantedAudio.microphone)
        }
        session?.setVideoActive(true)
        reportBrightness()
        reportBattery()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated { self?.reportBattery() }
        }
        session?.start()
        if echoEnabled { echo.start() }
        videoView.becomeFirstResponder()
        UIApplication.shared.isIdleTimerDisabled = true
    }

    /// Leaving the foreground: with audio running, keep the session and pause
    /// video (D-018); otherwise end the session as before.
    func deactivate(reason: String) {
        ClientLog.write("app leaving foreground: \(reason) (audio active \(audio.isActive))")
        reconnectWork?.cancel()
        reconnectWork = nil
        if echoEnabled { echo.stop(reason: "app not active") }
        videoView.resetTouches()
        session?.send(.releaseAll)
        inBackground = true
        // Gate Metal GPU commits synchronously before entering background (especially when background audio keeps the process alive).
        videoView.metalRenderer?.setBackgrounded(true)
        // iPadOS suspends camera capture in the background; stop cleanly and tell the Mac.
        // `wantedCamera` stays, so the webcam comes back in the foreground.
        cameraRequestGeneration &+= 1
        camera.stop()
        if audio.isActive {
            session?.setVideoActive(false)
        } else {
            session?.stop(reason: reason)
        }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Explicit user reconnect: always tears down the session even while audio
    /// is active (unlike `deactivate`, which keeps the session for background audio).
    func reconnect() {
        ClientLog.write("user requested reconnect")
        reconnectWork?.cancel()
        if echoEnabled { echo.stop(reason: "user reconnect") }
        videoView.resetTouches()
        session?.send(.releaseAll)
        session?.stop(reason: "user reconnect")
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.inBackground else { return }
                self.reconnectWork = nil
                self.activate()
            }
        }
        reconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: brightness (D-033)

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }
    /// The last value the Mac set, so applying it is not reported back as a
    /// user change (that echo made quick key presses jump back).
    private var appliedBrightness: Float?
    /// Suppresses lagged UIScreen.brightnessDidChangeNotification feedback while
    /// our own slider drag or Mac brightness update is ramping the backlight.
    private var brightnessSetAt: TimeInterval = 0
    private var hudToken = 0

    private func applyBrightness(_ value: Float) {
        guard let screen else { return }
        appliedBrightness = value
        brightnessSetAt = ProcessInfo.processInfo.systemUptime
        screen.brightness = CGFloat(value)
        connection.screenBrightness = value
        hudToken += 1
        let token = hudToken
        connection.brightnessHUD = (value, token)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, connection.brightnessHUD?.token == token else { return }
            connection.brightnessHUD = nil
        }
    }

    /// Sets iPad brightness directly from the Controls panel slider and syncs it to the Mac.
    func setScreenBrightness(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        appliedBrightness = clamped
        brightnessSetAt = ProcessInfo.processInfo.systemUptime
        screen?.brightness = CGFloat(clamped)
        connection.screenBrightness = clamped
        session?.sendBrightness(clamped)
    }

    private func reportBrightness() {
        guard let screen else { return }
        if ProcessInfo.processInfo.systemUptime - brightnessSetAt < 0.4 { return }
        let value = min(max(Float(screen.brightness), 0), 1)
        connection.screenBrightness = value
        if let applied = appliedBrightness, abs(applied - value) < 0.01 { return }
        appliedBrightness = nil
        session?.sendBrightness(value)
    }

    private func reportBattery() {
        let dev = UIDevice.current
        guard dev.batteryLevel >= 0 else { return }
        let pct = UInt8(min(max(Int((dev.batteryLevel * 100).rounded()), 0), 100))
        let charging = (dev.batteryState == .charging || dev.batteryState == .full)
        session?.sendBatteryStatus(level: pct, charging: charging)
    }

    /// A Mac control from the soft keyboard's bar (P1-218). Volume and mute go as the Mac's own
    /// media keys (HID Volume Up 0x80, Down 0x81, Mute 0x7F), so macOS steps the volume and shows
    /// its volume indicator (P1-221). The mute key changes at once; the Mac's real state follows.
    func handleMacAction(_ action: SoftKeyboardMacAction) {
        let usage: UInt16
        switch action {
        case .lock:
            return sendQuickAction(.lockMac)
        case .volumeUp: usage = 0x80; connection.macMuted = false
        case .volumeDown: usage = 0x81; connection.macMuted = false
        case .mute: usage = 0x7F; connection.macMuted.toggle()
        }
        session?.send(.key(usage: usage, down: true))
        session?.send(.key(usage: usage, down: false))
        videoView.setMacMuted(connection.macMuted)
    }

    /// Sends a one-tap macOS shortcut from the iPad Input tab (works without a hardware keyboard).
    func sendQuickAction(_ action: QuickAction) {
        guard let session else { return }
        for usage in action.usages { session.send(.key(usage: usage, down: true)) }
        for usage in action.usages.reversed() { session.send(.key(usage: usage, down: false)) }
    }

    func setAudio(speaker: Bool, microphone: Bool) {
        wantedAudio = (speaker, microphone)
        if speaker || microphone { connection.lastError = nil }
        let effectiveMic = microphone && macConnected
        connection.speakerOn = speaker
        connection.microphoneOn = effectiveMic
        // The route is sent from onStateChange once audio really runs (or fails).
        audio.apply(speaker: speaker, microphone: effectiveMic)
        if !speaker && !effectiveMic {
            session?.setAudioRoute(speaker: false, microphone: false)
            if inBackground {
                session?.stop(reason: "audio stopped in the background")
            }
        }
    }

    func setMicrophone(_ enabled: Bool) {
        micRequestGeneration &+= 1
        let gen = micRequestGeneration
        guard enabled else { return setAudio(speaker: wantedAudio.speaker, microphone: false) }
        Task { @MainActor in
            let granted = await ClientAudio.requestMicrophonePermission()
            guard gen == micRequestGeneration else { return }
            if granted {
                setAudio(speaker: wantedAudio.speaker, microphone: true)
            } else {
                connection.lastError = "Microphone permission denied (Settings › Privacy & Security › Microphone)"
                connection.microphoneOn = false
            }
        }
    }

    private func macSessionChanged(_ connected: Bool) {
        macConnected = connected
        if connected {
            reportBattery()
            resumeCameraIfWanted()
            if wantedAudio.microphone && !inBackground && !audio.microphoneOn {
                audio.apply(speaker: wantedAudio.speaker, microphone: true)
            }
        } else {
            // Nobody receives camera or microphone streams now: cancel pending permission prompts
            // and pause capture without forgetting `wantedAudio.microphone` so reconnect resumes it.
            cameraRequestGeneration &+= 1
            micRequestGeneration &+= 1
            camera.stop()
            if audio.microphoneOn {
                connection.microphoneOn = false
                audio.apply(speaker: audio.speakerOn && wantedAudio.speaker, microphone: false)
            }
            if inBackground && !audio.speakerOn && !audio.microphoneOn {
                session?.stop(reason: "audio stopped in the background")
            }
        }
    }

    private func resumeCameraIfWanted() {
        guard wantedCamera, macConnected, !inBackground, !connection.cameraOn,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        camera.apply(enabled: true, centerStage: connection.cameraCenterStage)
    }

    func setCamera(enabled: Bool, centerStage: Bool? = nil) {
        cameraRequestGeneration &+= 1
        let gen = cameraRequestGeneration
        let cs = centerStage ?? connection.cameraCenterStage
        connection.cameraCenterStage = cs
        wantedCamera = enabled
        guard enabled else {
            connection.cameraOn = false
            camera.apply(enabled: false, centerStage: cs)
            session?.setCameraState(enabled: false, centerStage: cs)
            return
        }
        connection.lastError = nil
        Task { @MainActor in
            let granted = await ClientCamera.requestCameraPermission()
            guard gen == cameraRequestGeneration, wantedCamera, macConnected, !inBackground else { return }
            if granted {
                camera.apply(enabled: true, centerStage: connection.cameraCenterStage)
            } else {
                connection.lastError = "Camera permission denied (Settings › Privacy & Security › Camera)"
                wantedCamera = false
                connection.cameraOn = false
                session?.setCameraState(enabled: false, centerStage: connection.cameraCenterStage)
            }
        }
    }

    /// For the controls panel: what this iPad tells the Mac.
    var deviceInfo: DeviceInfo {
        let hello = makeHello()
        return DeviceInfo(model: Self.modelIdentifier(), panel: "\(hello.pixelWidth) × \(hello.pixelHeight) px",
                          pixelsPerInch: Int(hello.pixelsPerInch), maxRefreshHz: Int(hello.maxRefreshHz),
                          hevcHardware: hello.codecs.contains(VideoCodec.hevc))
    }

    private func makeHello() -> Hello {
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        let (width, height) = Self.panelPixels(portrait: Self.isPortrait)
        let scale = UInt8(clamping: Int((screen?.nativeScale ?? 2).rounded()))
        let refresh = UInt16(clamping: screen?.maximumFramesPerSecond ?? 60)
        // HEVC only where it is decoded in hardware (D-031); H.264 always.
        var codecs: CodecSet = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) ? [.h264, .hevc] : [.h264]
        codecs.insert(.clipboardSync)
        codecs.insert(.remoteUnlock)
        codecs.insert(.displaySpaceLarger)
        codecs.insert(.proBitrateControl)
        return Hello(role: .client, deviceName: UIDevice.current.name, pixelWidth: width, pixelHeight: height,
                     scale: max(scale, 1), maxRefreshHz: max(refresh, 1), codecs: codecs,
                     pixelsPerInch: Self.pixelsPerInch())
    }

    // MARK: orientation (D-039)

    static var isPortrait: Bool {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.effectiveGeometry.interfaceOrientation.isPortrait ?? false
    }

    /// Panel pixels in the given orientation (nativeBounds is portrait-up).
    static func panelPixels(portrait: Bool) -> (UInt32, UInt32) {
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        let native = screen?.nativeBounds.size ?? CGSize(width: 2048, height: 2732)
        let long = UInt32(max(native.width, native.height)), short = UInt32(min(native.width, native.height))
        return portrait ? (short, long) : (long, short)
    }

    private var orientationWork: DispatchWorkItem?

    /// The view changed shape: after it settles, tell the Mac (rotation).
    func viewShapeChanged(portrait: Bool) {
        orientationWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                let (width, height) = Self.panelPixels(portrait: portrait)
                self?.session?.setPanelSize(width: width, height: height)
            }
        }
        orientationWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// iPad mini panels are 326 ppi; every other iPad on iPadOS 17+ is 264.
    /// Hardware model identifier, e.g. "iPad14,10".
    static func modelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func pixelsPerInch() -> UInt16 {
        let model = modelIdentifier()
        // mini 5 (iPad11,1/2), mini 6 (iPad14,1/2), mini A17 Pro (iPad16,1/2).
        let minis: Set<String> = ["iPad11,1", "iPad11,2", "iPad14,1", "iPad14,2", "iPad16,1", "iPad16,2"]
        return minis.contains(model) ? 326 : 264
    }
}

/// Controls ▸ Transition effects (P1-200): off, the app moves as with Reduce Motion (plain
/// fades: no warp, glass ring, refraction or springs). Reduce Motion in Settings still wins.
private struct TransitionEffectsSetting: ViewModifier {
    @AppStorage(Motion.transitionEffectsKey) private var transitionEffects = true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func body(content: Content) -> some View {
        content.environment(\.wdReduceMotion, systemReduceMotion || !transitionEffects)
    }
}

extension EnvironmentValues {
    /// Reduce Motion in Settings, or Controls ▸ Transition effects off (P1-200). Views read this
    /// instead of `accessibilityReduceMotion`.
    @Entry var wdReduceMotion = false
}

@main
struct WiredDisplayClientApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(app: app, connection: app.connection)
                .modifier(TransitionEffectsSetting())
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active: app.activate()
                    case .inactive: app.videoView.metalRenderer?.setBackgrounded(true)
                    case .background: app.deactivate(reason: "iPad app moved to background")
                    @unknown default: break
                    }
                }
        }
    }
}

struct RootView: View {
    let app: AppModel
    let connection: ConnectionModel
    @State private var showControls = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // Under everything: what shows while the status layer cross-fades over the desktop.
            // Black in Light Mode read as a grey edge as the desktop began to recede (P1-185).
            Color(uiColor: .systemBackground).ignoresSafeArea()
            Group {
                if let code = connection.pairingCode {
                    ZStack {
                        Backdrop()
                        PairingScreen(macName: connection.macName, code: code) { accept in
                            app.session?.answerPairing(code: code, accept: accept)
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else if !(connection.phase == .streaming || demoConnected) || !videoRevealed || warpStart != nil {
                    ZStack {
                        Backdrop(mood: currentBackdropMood)
                        Color.clear
                            .ignoresSafeArea()
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { overlayFrame = $0 }
                        // The tunnel runs behind the status content, so the hero icon visibly
                        // flies toward the user over the streaks before it passes the camera.
                        if warpStart != nil || warpAmbientSince != nil || recedeStart != nil {
                            WarpTunnel(start: warpStart, ambientSince: warpAmbientSince,
                                       recedeSince: recedeStart, origin: warpOrigin)
                                .transition(.asymmetric(insertion: .identity, removal: .opacity))
                                .onAppear { MotionFrameProbe.shared.start(recedeStart != nil ? "recede" : "warp") }
                                .onDisappear { MotionFrameProbe.shared.stop() }
                        }
                        StatusScreen(info: statusInfo, onReconnect: { app.reconnect() },
                                     departing: departing,
                                     onHeroIconCenter: { heroIconCenter = $0 })
                            .environment(\.wdFocusPull, warpAmbientSince != nil)
                            // P1-228 (owner: leaving felt like two parts, "tidak seperti ketika
                            // connected"): the arrival played backwards. Out of the point the
                            // desktop went into, the icon pops first, then the title, subtitle,
                            // pill and cards fly out of it, nearest first. It was one window
                            // blooming and springing (`BloomIn`, `StatusPull`).
                            .environment(\.wdEmergeAt, recedeStart.map {
                                $0.addingTimeInterval(Motion.lightRecedeClose + Motion.emergeGap)
                            })
                    }
                    // Its rim light, on the screen's edge (P1-197, P1-199). P1-231: the one edge
                    // light of leaving, once everything is out, pulsing with the cards' spring.
                    // `ArrivalGlow`'s earlier flash is gone.
                    .overlay {
                        if let statusLandAt { StatusRimLight(landAt: statusLandAt, tints: environmentTints) }
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: connection.pairingCode)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: connection.phase)
            .animation(reduceMotion ? nil : Motion.reveal, value: videoRevealed)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: launchIntroActive)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: connection.brightnessHUD == nil)

            // The Mac's picture sits above the status overlay so that, after a warp, it can grow
            // out of the tunnel's centre while the streaks keep running around it (P1-172).
            // Hidden (alpha 0, no hits) until revealed, so the overlay below stays usable.
            VideoSurface(view: app.videoView, streamConfig: connection.streamConfig)
                .modifier(DesktopEmerge(shown: videoShown, fromWarp: emergeFromWarp, anchor: warpOrigin,
                                        receding: recedeStart != nil || desktopDropped,
                                        dropped: desktopDropped, reduceMotion: reduceMotion,
                                        leavingTints: environmentTints))
                #if targetEnvironment(simulator)
                // The demo has no picture: the empty (black) video view would darken the
                // demo desktop drawn above it while both fade in.
                .opacity(ProcessInfo.processInfo.arguments.contains("-wdDemoWarp") ? 0 : 1)
                #endif
            #if targetEnvironment(simulator)
            if demoConnected || recedeStart != nil || videoRevealed {   // like the video view, it stays until the recede
                DemoMacDesktop()
                    .modifier(DemoLens(wave: recedeWave ?? arrivalWave, anchor: warpOrigin,
                                       fringe: recedeWave == nil ? nil : environmentTints.0))
                    .modifier(DesktopEmerge(shown: videoShown, fromWarp: emergeFromWarp, anchor: warpOrigin,
                                        receding: recedeStart != nil || desktopDropped,
                                        dropped: desktopDropped, reduceMotion: reduceMotion,
                                        leavingTints: environmentTints))
            }
            #endif
            // Light Mode arrival (P1-185): the same warp drawn over the desktop with a hole that
            // opens from the icon. The video view itself is never masked, so its path to the
            // screen stays direct.
            if let arrivalWave, let warpStart {
                WarpTunnel(start: warpStart, ambientSince: warpAmbientSince, origin: warpOrigin, cover: true)
                    .modifier(GlassWave(run: arrivalWave, anchor: warpOrigin, tints: Motion.arrivalTints))
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            // Leaving, in Light Mode (P1-186): the reverse warp closes over the desktop.
            // P1-195: Dark Mode arrives and leaves the same way, through the glass ring.
            if let recedeStart, let recedeWave {
                WarpTunnel(start: nil, recedeSince: recedeStart, origin: warpOrigin, cover: true)
                    .modifier(GlassWave(run: recedeWave, anchor: warpOrigin, tints: environmentTints, tintedFringe: true))
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            // Draw each transition effect once, invisibly, in both appearances, so their GPU
            // pipelines (the added-light blends Dark Mode uses) are built before the first
            // transition; built on first use they stalled it ~0.4 s (P1-200).
            if warmEffects {
                EffectsWarmup()
                    .frame(width: 8, height: 8)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .task {
                        try? await Task.sleep(for: .milliseconds(500))
                        warmEffects = false
                    }
            }
            Color.clear.frame(width: 0, height: 0)
            // Compile the glass wave now: compiled on first use, it froze the first arrival for
            // ~0.7 s (P1-188).
            .task { await GlassWave.prewarm() }
            // The same ring refracts the Mac's picture (P1-191).
            .onChange(of: arrivalWave) { _, wave in
                if let wave { LensDriver.shared.start(wave, anchor: warpOrigin, dark: rootScheme == .dark,
                                                    renderer: app.videoView.metalRenderer) }
            }
            .onChange(of: recedeWave) { _, wave in
                if let wave { LensDriver.shared.start(wave, anchor: warpOrigin, dark: rootScheme == .dark,
                                                    fringe: environmentTints.0,
                                                    renderer: app.videoView.metalRenderer) }
            }
            .task {
                // Show the App Icon and "Starting WiredDisplay…" long enough to read before switching
                // to Waiting/Connecting; a shorter hold reads as a flicker (P1-171).
                guard launchIntroActive else { return }
                try? await Task.sleep(for: .milliseconds(650))
                withAnimation(reduceMotion ? nil : Motion.appEnter) {
                    launchIntroActive = false
                }
            }
            #if targetEnvironment(simulator)
            // Simulator check for the status board (P1-213): `-wdDemoConnecting` steps the status
            // through Connecting to a Mac and Connected, with no Mac attached.
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-wdDemoConnecting") else { return }
                try? await Task.sleep(for: .seconds(3))
                connection.macName = "Mac mini"
                withAnimation(Motion.statusSwap) { connection.phase = .connecting }
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation(Motion.statusSwap) { demoConnected = true }
            }
            // Simulator check for the soft keyboard bar (P1-216): `-wdDemoKeyboard` shows it with no Mac.
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-wdDemoKeyboard") else { return }
                try? await Task.sleep(for: .seconds(2))
                app.videoView.isHidden = false
                app.videoView.showSoftKeyboard()
            }
            // Simulator check for the warp (P1-172): `-wdDemoWarp` replays the real sequence with
            // no Mac attached: Connected for the reading time, then the warp. Never compiled for a device.
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-wdDemoWarp") else { return }
                // `-wdDemoInterrupt` (P1-187): the cases a real connection can produce mid-animation.
                // A disconnect during the warp, then a reconnect during the reverse warp.
                if ProcessInfo.processInfo.arguments.contains("-wdDemoInterrupt") {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation(Motion.statusSwap) { demoConnected = true }
                        warpAmbientSince = Date()
                        try? await Task.sleep(for: Motion.connectedReadTime)
                        emergeFromWarp = true
                        departing = true
                        warpStart = Date()
                        try? await Task.sleep(for: .milliseconds(500))      // mid-warp
                        withAnimation(Motion.statusSwap) { demoConnected = false }
                        sessionEnded()
                        // Cut off while the desktop is arriving: the wave turns back (P1-188).
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation(Motion.statusSwap) { demoConnected = true }
                        warpAmbientSince = Date()
                        try? await Task.sleep(for: Motion.connectedReadTime)
                        emergeFromWarp = true
                        departing = true
                        warpStart = Date()
                        try? await Task.sleep(for: Motion.warpRevealAt)
                        arrivalWave = WaveRun(from: 0, to: 1, length: Motion.irisLength)
                        videoRevealed = true
                        try? await Task.sleep(for: .milliseconds(400))     // mid-wave
                        withAnimation(Motion.statusSwap) { demoConnected = false }
                        sessionEnded()
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation(Motion.statusSwap) { demoConnected = true }
                        warpAmbientSince = Date()
                        try? await Task.sleep(for: Motion.connectedReadTime)
                        emergeFromWarp = true
                        departing = true
                        warpStart = Date()
                        try? await Task.sleep(for: Motion.warpRevealAt)
                        arrivalWave = WaveRun(from: 0, to: 1, length: Motion.irisLength)
                        videoRevealed = true
                        try? await Task.sleep(for: Motion.emergeTime)
                        try? await Task.sleep(for: Motion.lightArrivalHold)
                        warpStart = nil
                        arrivalWave = nil
                        warpAmbientSince = nil
                        departing = false
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation(Motion.statusSwap) { demoConnected = false }
                        try? await Task.sleep(for: .milliseconds(50))
                        runRecede()
                        try? await Task.sleep(for: .milliseconds(500))     // mid-recede
                        withAnimation(Motion.statusSwap) { demoConnected = true }
                        cancelRecede()
                        videoRevealed = false
                        warpAmbientSince = Date()
                        try? await Task.sleep(for: .seconds(3))
                        warpAmbientSince = nil
                        withAnimation(Motion.statusSwap) { demoConnected = false }
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    withAnimation(Motion.statusSwap) { demoConnected = true }
                    warpAmbientSince = Date()
                    try? await Task.sleep(for: Motion.connectedReadTime)
                    // Same steps as the real reveal: warp, then the desktop fades in under it.
                    emergeFromWarp = true
                    departing = true
                    warpStart = Date()
                    try? await Task.sleep(for: Motion.warpRevealAt)
                    arrivalWave = WaveRun(from: 0, to: 1, length: Motion.irisLength)
                    videoRevealed = true
                    try? await Task.sleep(for: Motion.emergeTime)
                    try? await Task.sleep(for: Motion.lightArrivalHold)
                    warpStart = nil
                    arrivalWave = nil
                    warpAmbientSince = nil
                    departing = false
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation(Motion.statusSwap) { demoConnected = false }
                    // As on the iPad: the status screen is in place a frame before the recede
                    // starts (P1-183).
                    try? await Task.sleep(for: .milliseconds(50))
                    runRecede()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            #endif
            .onChange(of: connection.phase, initial: true) { _, newPhase in
                connectedBeatTask?.cancel()
                connectedBeatTask = nil
                if newPhase == .streaming {
                    // Overlay stays continuously mounted (`!videoRevealed` is already true -> zero 1-frame black blink).
                    // Keep "Connected to <Mac> via <transport>" up long enough to read, and until the
                    // Mac's first picture is on the glass, so the fade never lands on black (P1-171).
                    launchIntroActive = false
                    cancelRecede()
                    guard !videoRevealed else { return }
                    let renderer = app.videoView.metalRenderer
                    let connectedAt = CACurrentMediaTime()
                    // Warp only into a fresh session; a quick reconnect (transport switch, blip)
                    // just fades back, and Reduce Motion never gets the radiating streaks.
                    let freshSession = lastVideoHiddenAt.map { Date().timeIntervalSince($0) > Motion.quickReconnect } ?? true
                    let useWarp = !reduceMotion && freshSession
                    // A decoded frame drawn into the (still hidden) video view: the picture is
                    // ready to be revealed. Frames are not counted as presented while hidden.
                    func pictureReady() -> Bool {
                        guard let renderer else { return false }
                        return max(renderer.lastSubmittedTime, renderer.lastPresentedTime) > connectedAt
                    }
                    // Warp lines start gathering as soon as Connected shows (P1-176).
                    if useWarp { warpAmbientSince = Date() }
                    connectedBeatTask = Task {
                        try? await Task.sleep(for: Motion.connectedReadTime)
                        while !Task.isCancelled,
                              CACurrentMediaTime() - connectedAt < Motion.connectedMaxWait,
                              !pictureReady() {
                            try? await Task.sleep(for: .milliseconds(30))
                        }
                        guard !Task.isCancelled else { return }
                        ClientLog.write(String(format: "reveal after %.0f ms (picture ready: %@, warp: %@)",
                                               (CACurrentMediaTime() - connectedAt) * 1000,
                                               pictureReady() ? "yes" : "no", useWarp ? "yes" : "no"))
                        emergeFromWarp = useWarp
                        if useWarp {
                            // Edges clear first; the streaks ignite at the icon as it starts to grow.
                            departing = true
                            warpStart = Date()
                            try? await Task.sleep(for: Motion.warpRevealAt)
                            guard !Task.isCancelled else { return }
                        }
                        if useWarp { arrivalWave = WaveRun(from: 0, to: 1, length: Motion.irisLength) }
                        videoRevealed = true   // DesktopEmerge owns the curves.
                        if useWarp {
                            // Keep the streaks behind the growing desktop until it fills the screen.
                            try? await Task.sleep(for: Motion.emergeTime)
                            try? await Task.sleep(for: Motion.lightArrivalHold)
                            guard !Task.isCancelled else { return }
                            warpStart = nil
                            arrivalWave = nil
                            warpAmbientSince = nil
                            departing = false   // hidden under the full-screen desktop
                        }
                    }
                } else {
                    #if targetEnvironment(simulator)
                    if demoConnected { return }   // the demo has no Mac; ignore listener errors
                    #endif
                    sessionEnded()
                }
            }

            if showStatsHUD, connection.phase == .streaming, (connection.liveFPS > 0 || connection.hostFPS > 0) {
                DraggableStatsHUD(
                    fps: connection.hostFPS > 0 ? connection.hostFPS : Double(connection.liveFPS),
                    glassMs: connection.liveLatencyMs,
                    encodeMs: connection.hostEncodeMs,
                    rttMs: connection.hostRTTMs,
                    bitrateMbps: connection.hostBitrateMbps,
                    dropped: connection.hostDropped,
                    transport: connection.hostTransport,
                    codec: connection.streamConfig.map { $0.codec == .hevc ? "HEVC" : "H.264" }
                )
                .transition(.opacity)
            }

            VStack(spacing: 10) {
                if let hud = connection.brightnessHUD {
                    BrightnessHUD(value: hud.value)
                        .transaction { $0.animation = nil }
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.15)),
                                                removal: .opacity.animation(.easeIn(duration: 0.25))))
                        .allowsHitTesting(false)
                }

                if let toast = connection.fileTransferToast {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: toast.kind == .progress ? "paperplane.fill" : (toast.kind == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"))
                                .font(.wd(16, weight: .semibold))
                                .foregroundStyle(toast.kind == .progress ? Color.accentColor : (toast.kind == .success ? Color.green : Color.orange))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(toast.title)
                                    .font(.wd(13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if let detail = toast.detail {
                                    Text(detail)
                                        .font(.wd(11.5))
                                        .foregroundStyle(.white.opacity(0.78))
                                        .lineLimit(1)
                                }
                            }
                            if let url = toast.url {
                                ShareLink(item: url) {
                                    Text("Share")
                                        .font(.wd(12, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.accentColor, in: Capsule())
                                }
                            }
                            Button {
                                connection.fileTransferToast = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.wd(11, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .frame(width: 26, height: 26)
                                    .background(.white.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Dismiss")
                        }
                        if let progress = toast.progress {
                            ProgressView(value: progress, total: 1.0)
                                .progressViewStyle(.linear)
                                .tint(Color.accentColor)
                                .animation(reduceMotion ? nil : .linear(duration: 0.15), value: progress)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: 340)
                    .background {
                        if reduceTransparency {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.11, green: 0.13, blue: 0.17))
                        } else {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(.white.opacity(contrast == .increased ? 0.55 : 0.25), lineWidth: 1))
                    .shadow(color: .black.opacity(0.42), radius: 16, y: 6)
                    .environment(\.colorScheme, .dark)
                    .transition(Motion.banner(reduceMotion: reduceMotion))
                }

                if connection.phase == .streaming, let pending = connection.pendingUnlock {
                    let kind = BiometricAuthKey.biometryKind
                    HStack(spacing: 8) {
                        Button {
                            app.session?.approvePendingUnlock(pending)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: kind.symbol)
                                    .font(.wd(19, weight: .semibold))
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pending.service == "admin" ? "Retry \(kind.label) Admin" : "Retry \(kind.label) Unlock")
                                        .font(.wd(14, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text("WiredDisplay · Tap on iPad")
                                        .font(.wd(12, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressedScaleButtonStyle())

                        Button {
                            app.session?.dismissPendingUnlock()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.wd(12, weight: .bold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 30, height: 30)
                                .background(.white.opacity(0.16), in: Circle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressedScaleButtonStyle())
                        .accessibilityLabel("Dismiss")
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    .background {
                        if reduceTransparency {
                            Capsule().fill(Color(red: 0.11, green: 0.13, blue: 0.17))
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                        }
                    }
                    .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.55 : 0.28), lineWidth: contrast == .increased ? 1.5 : 1))
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
                    .environment(\.colorScheme, .dark)
                    .transition(Motion.banner(reduceMotion: reduceMotion))
                } else if connection.phase == .streaming, connection.macLocked, BiometricAuthKey.isEnrolled {
                    let kind = BiometricAuthKey.biometryKind
                    Button {
                        app.session?.requestRemoteUnlock()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: kind.symbol)
                                .font(.wd(19, weight: .semibold))
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Unlock Mac with \(kind.label)")
                                    .font(.wd(14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("WiredDisplay · 1-Tap Unlock")
                                    .font(.wd(12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .frame(minHeight: 44)
                        .background {
                            if reduceTransparency {
                                Capsule().fill(Color(red: 0.11, green: 0.13, blue: 0.17))
                            } else {
                                Capsule().fill(.ultraThinMaterial)
                            }
                        }
                        .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.55 : 0.28), lineWidth: contrast == .increased ? 1.5 : 1))
                        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
                        .environment(\.colorScheme, .dark)
                    }
                    .buttonStyle(PressedScaleButtonStyle())
                    .transition(Motion.banner(reduceMotion: reduceMotion))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 24)

            GeometryReader { space in
                movableControls(in: space.size)
            }
        }
        // Banners are driven by the Mac, not the finger: easing, keyed on presence only, so
        // progress ticks no longer re-animate the whole stack (P1-171).
        .animation(reduceMotion ? nil : Motion.appEnter, value: connection.pendingUnlock)
        .animation(reduceMotion ? nil : Motion.appEnter, value: connection.macLocked)
        .animation(reduceMotion ? nil : Motion.appEnter, value: connection.fileTransferToast == nil)
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            guard connection.phase == .streaming, let text = UIPasteboard.general.string, !text.isEmpty else { return }
            app.session?.sendLocalClipboardText(text)
        }
        .background(.black)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
    }

    @AppStorage("showStatsHUD") private var showStatsHUD = false
    /// Where the controls button sits: left or right edge (0 or 1) and height (0...1), remembered.
    @AppStorage("controlsEdgeX") private var controlsX = 1.0
    @AppStorage("controlsEdgeY") private var controlsY = 0.0
    @State private var controlsDrag = CGSize.zero
    @State private var controlsResting = false
    @State private var controlsTouched = 0
    @State private var launchIntroActive = true
    @State private var videoRevealed = false
    @State private var connectedBeatTask: Task<Void, Never>? = nil
    @State private var warpStart: Date? = nil
    /// This reveal comes out of a warp: the desktop grows from the tunnel's centre.
    @State private var emergeFromWarp = false
    /// The Connected screen is clearing for the warp.
    /// When Connected appeared on a fresh session: the warp lines gather from then (P1-176).
    @State private var warpAmbientSince: Date? = nil
    /// When the session ended while the desktop was shown: the warp plays backwards (P1-178).
    @State private var recedeStart: Date? = nil
    /// A reverse warp was cut short: the old desktop fades where it stands (P1-187).
    @State private var desktopDropped = false
    /// Light Mode: the glass wave opening over the desktop (P1-185, P1-188).
    @State private var arrivalWave: WaveRun? = nil
    /// Light Mode: the glass wave closing over the desktop when leaving (P1-186, P1-188).
    @State private var recedeWave: WaveRun? = nil
    @Environment(\.colorScheme) private var rootScheme
    @State private var recedeTask: Task<Void, Never>? = nil
    @State private var warmEffects = true
    /// Leaving (P1-197): when the status screen's contents are tugged, before they spring back.
    @State private var statusLandAt: Date? = nil

    /// Desktop → status screen: the reverse of the warp. Only from a shown desktop, never with
    /// Reduce Motion; a new session cancels it.
    /// `from`: where the Light Mode wave front stands; below 1 when an arrival is cut short,
    /// and the wave turns back from there (P1-188).
    private func runRecede(from: Double = 1) {
        recedeTask?.cancel()
        emergeFromWarp = true
        recedeWave = WaveRun(from: from, to: 0, length: Motion.lightRecedeClose)
        recedeStart = Date()
        videoRevealed = false
        // Once its contents have bloomed in (0.48 s and a little), so the pull is seen. A
        // cancelled recede keeps its spring: the screen is on show by then.
        // P1-231 (owner: "berikan edge light terakhir setelah semua elemen muncul... seirama
        // dengan efek pegas"): from the moment the last elements, the cards, spring out.
        let landAt = Date().addingTimeInterval(Motion.lightRecedeClose + Motion.emergeGap + Motion.emergeLast)
        statusLandAt = landAt
        Task {
            try? await Task.sleep(for: .seconds(Motion.lightRecedeClose + Motion.emergeGap + Motion.emergeLast + Motion.statusLength))
            if statusLandAt == landAt { statusLandAt = nil }
        }
        recedeTask = Task {
            // The desktop is let go just before the reverse warp opens its own iris (0.45 s).
            // A delayed fade alone ran late when the desktop was still arriving (P1-188).
            // Both modes since P1-195.
            // P1-232: 60 ms before the end (was 30), ahead of the field opening on the status
            // screen: the desktop showed again through it for ~0.2 s.
            // P1-238: dropped as the ring shuts (`ringShuts`, 0.765 s), not 60 ms before the wave's
            // end: the fully puckered desktop, squeezed to a small square, showed at the point for
            // a frame or two once the ring had closed.
            let dropAt = Int(Motion.lightRecedeClose * Motion.ringShuts * 1000) - 15
            try? await Task.sleep(for: .milliseconds(dropAt))
            guard !Task.isCancelled else { return }
            desktopDropped = true
            try? await Task.sleep(for: .milliseconds(Int(WarpTunnel.recedeLength * 1000) - dropAt))
            guard !Task.isCancelled else { return }
            desktopDropped = false
            recedeStart = nil
            recedeWave = nil
            emergeFromWarp = false
            if connection.phase != .streaming { app.clearVideoImage() }
        }
    }
    private func cancelRecede() {
        recedeTask?.cancel()
        recedeTask = nil
        guard recedeStart != nil else { return }
        // Interrupted by a new session (P1-187). The old desktop fades where it is (no jump in
        // size), and the reverse warp fades out instead of cutting.
        // It sits under the closing cover, so it goes at once (both modes since P1-195).
        withAnimation(nil) {
            desktopDropped = true
        }
        withAnimation(reduceMotion ? nil : Motion.abort) {
            recedeStart = nil
        }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if recedeStart == nil { desktopDropped = false }
        }
    }
    /// The session ended. A warp still in progress is let go softly: the tunnel fades and the
    /// status screen's contents spring back (P1-187); a shown desktop recedes.
    private func sessionEnded() {
        let wasShown = videoRevealed
        if wasShown { lastVideoHiddenAt = Date() }
        let midWarp = warpStart != nil || warpAmbientSince != nil || departing
        // An arrival wave still opening turns back from where it stands (P1-188).
        let waveAt = arrivalWave.map { min($0.progress(at: Date()), 1) } ?? 1
        // The arrival cover stays a moment under the returning one, which needs a frame or
        // two to draw its first picture; dropping it at once shows the desktop whole.
        let turning = arrivalWave != nil && wasShown && !reduceMotion && connection.pairingCode == nil
        withAnimation(midWarp && !reduceMotion ? Motion.abort : nil) {
            if !turning {
                warpStart = nil
                arrivalWave = nil
            }
            warpAmbientSince = nil
            departing = false
        }
        if turning {
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                if recedeStart != nil {
                    warpStart = nil
                    arrivalWave = nil
                }
            }
        }
        if wasShown && !reduceMotion && connection.pairingCode == nil {
            runRecede(from: waveAt)
        } else {
            videoRevealed = false
            app.clearVideoImage()
        }
    }
    @State private var departing = false
    @State private var heroIconCenter: CGPoint? = nil
    @State private var overlayFrame: CGRect = .zero
    /// One point for the whole hand-off: the hero icon is the tunnel's vanishing point and the
    /// spot the desktop grows from.
    private var warpOrigin: UnitPoint {
        guard let p = heroIconCenter, overlayFrame.width > 0, overlayFrame.height > 0 else { return .center }
        return UnitPoint(x: (p.x - overlayFrame.minX) / overlayFrame.width,
                         y: (p.y - overlayFrame.minY) / overlayFrame.height)
    }
    private var videoShown: Bool { videoRevealed && connection.pairingCode == nil }
    /// Simulator demo only (`-wdDemoWarp`): shows the Connected stage without a Mac.
    @State private var demoConnected = false
    @State private var lastVideoHiddenAt: Date? = nil
    @State private var showHiddenControlsHint = false
    @State private var hiddenControlsHintTask: Task<Void, Never>? = nil
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.wdReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// The button can be dragged anywhere and settles on the nearer side edge, so it can
    /// sit where it covers nothing the user is working on. A tap still opens the panel.
    private func movableControls(in space: CGSize) -> some View {
        let button = ControlsButton.footprint
        let range = CGSize(width: max(space.width - button, 0), height: max(space.height - button, 0))
        let origin = CGPoint(x: controlsX * range.width + controlsDrag.width, y: controlsY * range.height + controlsDrag.height)
        var morph = false
        if #available(iOS 26.0, *) { morph = !reduceMotion && !reduceTransparency }
        return ZStack(alignment: .topLeading) {
            if showControls {
                // A light scrim: Liquid Glass keeps the content behind it visible (P1-205, was 25 %).
                Color.black.opacity(contrast == .increased ? 0.25 : 0.12)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { setControls(false) }
                    .accessibilityHidden(true)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)),
                                            removal: .opacity.animation(.easeIn(duration: 0.15))))
            }
            // The button and the panel are one piece of glass: the button becomes the panel and
            // the panel shrinks back into the button (P1-205).
            if showControls {
                controlsPanel(in: space, buttonX: origin.x, buttonY: origin.y, morph: morph)
            }
            let hideFloatingButton = connection.phase == .streaming && connection.controlsButtonHidden && !showControls
            if !(showControls && morph) && !hideFloatingButton {
                // The unfolding glass takes the button's place at once, and gives it back at the end.
                controlsButton(origin: origin, range: range, space: space)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.24)),
                                            removal: .identity))
            }
            if showHiddenControlsHint && hideFloatingButton {
                VStack {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.tap")
                            .font(.wd(13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                        Text("Controls hidden · Tap with 4 fingers to open")
                            .font(.wd(12.5, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .wdGlassCapsule(
                        tint: Color(red: 0.06, green: 0.09, blue: 0.14).opacity(0.35),
                        interactive: false,
                        fallbackFill: reduceTransparency ? Color(red: 0.11, green: 0.13, blue: 0.17) : Color.black.opacity(0.55),
                        fallbackStroke: .white.opacity(contrast == .increased ? 0.45 : 0.14)
                    )
                    .environment(\.colorScheme, .dark)
                    .padding(.top, 20)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            app.videoView.onFourFingerTap = {
                setControls(!showControls)
            }
        }
        .onChange(of: connection.controlsButtonHidden) { _, hidden in
            if hidden && connection.phase == .streaming {
                flashHiddenControlsHint()
            } else {
                hiddenControlsHintTask?.cancel()
                showHiddenControlsHint = false
            }
        }
        .onChange(of: connection.phase) { _, phase in
            if phase == .streaming && connection.controlsButtonHidden {
                flashHiddenControlsHint()
            } else if phase != .streaming {
                hiddenControlsHintTask?.cancel()
                showHiddenControlsHint = false
            }
        }
        .onChange(of: showControls) { _, open in
            if !open { app.videoView.becomeFirstResponder() }
        }
    }

    private func flashHiddenControlsHint() {
        hiddenControlsHintTask?.cancel()
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
            showHiddenControlsHint = true
        }
        hiddenControlsHintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                showHiddenControlsHint = false
            }
        }
    }

    /// Opens or closes the panel inside an explicit animation: the Liquid Glass morph between the
    /// button and the panel only runs for a change made in `withAnimation`.
    private func setControls(_ open: Bool) {
        withAnimation(reduceMotion ? nil : (open ? Motion.glassOpen : Motion.glassClose)) { showControls = open }
    }

    private func controlsButton(origin: CGPoint, range: CGSize, space: CGSize) -> some View {
        let button = ControlsButton.footprint
        return ControlsButton(streaming: connection.phase == .streaming, resting: controlsResting) {
                controlsTouched += 1
                setControls(!showControls)
            }
            .onHover { hovering in
                if hovering {
                    controlsResting = false
                    controlsTouched += 1
                }
            }
            // Placed by layout, not `offset`, so the glass morph knows where the button is (P1-205).
            .padding(.leading, max(origin.x, 0)).padding(.top, max(origin.y, 0))
            .highPriorityGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged {
                        controlsDrag = $0.translation
                        if controlsResting {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { controlsResting = false }
                        }
                    }
                    .onEnded { drag in
                        // Settle where the flick was heading, not where the finger lifted (P1-171).
                        let x = controlsX * range.width + drag.predictedEndTranslation.width
                        let y = controlsY * range.height + drag.predictedEndTranslation.height
                        withAnimation(reduceMotion ? nil : Motion.settle) {
                            controlsX = x + button / 2 < space.width / 2 ? 0 : 1
                            controlsY = range.height > 0 ? min(max(y / range.height, 0), 1) : 0
                            controlsDrag = .zero
                        }
                        controlsTouched += 1
                    })
            // Fades out 4 s after the last touch while streaming and the panel is closed.
            .task(id: "\(controlsTouched) \(showControls) \(connection.phase == .streaming)") {
                controlsResting = false
                guard connection.phase == .streaming, !showControls, !voiceOver else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { controlsResting = true }
            }
            .accessibilityAction(named: "Move to the other side") { controlsX = controlsX < 0.5 ? 1 : 0 }
    }

    /// The panel opens beside the button on regular widths, or centered with safe margins on
    /// compact widths (Slide Over), and respects Reduce Transparency & Increase Contrast.
    private func controlsPanel(in space: CGSize, buttonX: CGFloat, buttonY: CGFloat, morph: Bool) -> some View {
        let margin: CGFloat = 16, button = ControlsButton.footprint
        let width = min(360, max(space.width - 2 * margin, 260))
        let height = max(min(540, space.height - 2 * margin), 0)
        let onRight = controlsX >= 0.5
        let isCompact = horizontalSizeClass == .compact || space.width < width + button + 2 * margin
        let x: CGFloat = isCompact
            ? max((space.width - width) / 2, margin)
            : min(max(onRight ? space.width - button - width : button, margin), max(space.width - width - margin, margin))
        let y = min(max(buttonY + button / 2 - height / 2, margin), max(space.height - height - margin, margin))
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        // Grows from the button's centre (P1-205; was the panel's near edge).
        let anchor = UnitPoint(x: width > 0 ? (buttonX + button / 2 - x) / width : 0.5,
                               y: height > 0 ? min(max((buttonY + button / 2 - y) / height, 0), 1) : 0.5)
        // The button's glass circle (46 pt inside its 15 pt padding), in screen points.
        let source = CGRect(x: max(buttonX, 0) + 15, y: max(buttonY, 0) + 15, width: 46, height: 46)
        return ControlsPanel(app: app, connection: connection, close: { setControls(false) })
            .frame(width: width, height: height)
            .modifier(ControlsPanelGlassModifier(shape: shape, reduceTransparency: reduceTransparency, contrast: contrast,
                                                 glassID: nil, glassless: morph))
            .background {
                // Escape on a hardware keyboard closes the panel.
                Button("Close") { setControls(false) }
                    .keyboardShortcut(.cancelAction)
                    .hidden()
            }
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { setControls(false) }
            .padding(.leading, x).padding(.top, y)
            // One body of glass (P1-206, owner: like liquidglass.onemorethink.dev's Dropdown Menu):
            // the button's glass swells and unfolds into the panel, the panel's contents come out
            // of blur once it has nearly its shape, and closing folds it back into the button.
            .transition(morph ? .modifier(active: GlassUnfold(progress: 0, source: source, target: CGRect(x: x, y: y, width: width, height: height),
                                                              streaming: connection.phase == .streaming, contrast: contrast),
                                          identity: GlassUnfold(progress: 1, source: source, target: CGRect(x: x, y: y, width: width, height: height),
                                                                streaming: connection.phase == .streaming, contrast: contrast))
                              : reduceMotion ? .opacity : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: anchor)),
                removal: .opacity.combined(with: .scale(scale: 0.97, anchor: anchor))))
    }

    /// Leaving (P1-198, owner): the ring's light, the rim and the colour fringe take the
    /// ready-to-connect screen's own colours.
    private var environmentTints: (Color, Color) {
        let mood = currentBackdropMood == .connected ? BackdropMood.waiting : currentBackdropMood
        return (mood.primaryGlow, mood.secondaryGlow)
    }

    private var currentBackdropMood: BackdropMood {
        switch statusInfo.stage {
        case .starting: return .brand
        case .waitingForMac, .connecting: return .waiting
        case .connected: return .connected
        case .failed: return .disconnected
        }
    }

    private var statusInfo: StatusInfo {
        let stage: StatusInfo.Stage
        if connection.phase == .streaming || demoConnected {
            stage = .connected
        } else if launchIntroActive {
            stage = .starting
        } else {
            switch connection.phase {
            case .starting: stage = .starting
            case .streaming: stage = .connected
            case .waitingForMac: stage = .waitingForMac
            case .connecting: stage = .connecting
            case .failed(let reason): stage = .failed(reason)
            }
        }
        return StatusInfo(
            stage: stage,
            macName: connection.macName,
            activeTransport: (stage == .connecting || stage == .connected) ? connection.activeTransport : nil,
            wifiConnected: connection.wifiConnected,
            wifiName: connection.wifiName,
            lastError: connection.lastError,
            hostNotice: connection.hostNotice
        )
    }
}

/// Bridges the UIKit video view and keeps its stream size in sync.
struct VideoSurface: UIViewRepresentable {
    let view: VideoView
    let streamConfig: StreamConfig?

    func makeUIView(context: Context) -> VideoView { view }

    func updateUIView(_ uiView: VideoView, context: Context) {
        uiView.streamSize = streamConfig.map { CGSize(width: Int($0.pointWidth), height: Int($0.pointHeight)) }
        uiView.streamRefreshHz = streamConfig.map { Int($0.refreshHz) } ?? 0
        uiView.metalRenderer?.setStreamGeometry(streamConfig)
    }
}

/// Binds the controls panel to the live session.
struct ControlsPanel: View {
    let app: AppModel
    let connection: ConnectionModel
    var close: () -> Void = {}
    /// BUG-035: on = video composited by the GPU (dithered) instead of a
    /// hardware overlay plane, which showed rings in smooth gradients.
    @AppStorage(VideoView.smoothGradientsKey) private var smoothGradients = true
    @AppStorage(VideoView.metalRendererKey) private var metalRenderer = true
    @AppStorage("showStatsHUD") private var showStatsHUD = false
    @AppStorage(VideoView.pencilActionKey) private var pencilActionRaw = PencilAction.rightClick.rawValue
    @AppStorage(VideoView.remapControlShortcutsKey) private var remapControlShortcuts = true

    var body: some View {
        ControlsContent(
            summary: summary,
            displaySpace: Binding(
                get: { connection.displaySpace ?? 0 },
                set: { connection.displaySpace = $0; app.session?.setDisplaySpace($0) }),
            qualityPreset: Binding(
                get: { connection.qualityPreset ?? 0 },
                set: { connection.qualityPreset = $0; app.session?.setQualityPreset($0) }),
            proBitrate: Binding(
                get: { connection.proBitrateEnabled },
                set: { connection.proBitrateEnabled = $0; app.session?.setProBitrate($0) }),
            proBitrateAvailable: connection.proBitrateAvailable,
            livePerformance: LivePerformanceSnapshot(
                transport: connection.hostTransport,
                fps: connection.hostFPS > 0 ? connection.hostFPS : Double(connection.liveFPS),
                encodeMs: connection.hostEncodeMs,
                glassMs: connection.liveLatencyMs,
                rttMs: connection.hostRTTMs,
                bitrateMbps: connection.hostBitrateMbps,
                dropped: connection.hostDropped
            ),
            brightness: Binding(
                get: { Double(connection.screenBrightness) },
                set: { app.setScreenBrightness(Float($0)) }),
            showStatsHUD: $showStatsHUD,
            speaker: Binding(get: { connection.speakerOn },
                             set: { app.setAudio(speaker: $0, microphone: app.wantedMicrophone) }),
            microphone: Binding(get: { connection.microphoneOn }, set: { app.setMicrophone($0) }),
            camera: Binding(get: { connection.cameraOn }, set: { app.setCamera(enabled: $0) }),
            cameraCenterStage: Binding(get: { connection.cameraCenterStage },
                                       set: { app.setCamera(enabled: connection.cameraOn, centerStage: $0) }),
            cameraCenterStageSupported: connection.cameraCenterStageSupported,
            macVolume: Binding(
                get: { Double(connection.macVolume) },
                set: {
                    let level = Float($0)
                    connection.macVolume = level
                    if level > 0.01 && connection.macMuted { connection.macMuted = false }
                    app.session?.setMacVolume(level: level, muted: connection.macMuted)
                }),
            macMuted: Binding(
                get: { connection.macMuted },
                set: {
                    connection.macMuted = $0
                    app.session?.setMacVolume(level: connection.macVolume, muted: $0)
                }),
            smoothGradients: Binding(get: { smoothGradients },
                                     set: { smoothGradients = $0; app.videoView.smoothGradients = $0 }),
            remapControlShortcuts: Binding(get: { remapControlShortcuts },
                                           set: { remapControlShortcuts = $0; app.videoView.remapControlShortcuts = $0 }),
            metalRenderer: app.videoView.metalRenderer == nil ? nil
                : Binding(get: { metalRenderer }, set: { metalRenderer = $0; app.setMetalRenderer($0) }),
            pencilAction: Binding(
                get: { PencilAction(rawValue: pencilActionRaw) ?? .rightClick },
                set: { pencilActionRaw = $0.rawValue; app.videoView.pencilAction = $0 }),
            quickAction: { action in
                close()
                app.sendQuickAction(action)
            },
            showKeyboard: {
                close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    app.videoView.setMacMuted(connection.macMuted)
                    app.videoView.showSoftKeyboard()
                }
            },
            sleepMac: {
                close()
                app.session?.sleepMac()
            },
            pairedMacs: connection.pairedMacs.map { PairedMacRow(name: $0.name, fingerprint: $0.fingerprint) },
            forgetPaired: { app.session?.forgetPairedMacs() },
            onBiometricKeyChanged: { key in app.session?.sendBiometricPublicKey(key) },
            fileTransferStatus: connection.fileTransferStatus,
            fileTransferProgress: connection.fileTransferProgress,
            lastReceivedFileURL: connection.lastReceivedFileURL,
            onSendFile: { url in app.session?.sendFile(url: url) },
            onSendTempFile: { url, filename in app.session?.sendFile(url: url, displayName: filename, deleteAfterSend: true) },
            onFileError: { msg in connection.showFileToast(kind: .error, title: "Cannot Load Media", detail: msg, progress: nil) },
            reconnect: { app.reconnect() },
            close: close,
            device: app.deviceInfo)
    }

    private var summary: SessionSummary {
        let config = connection.streamConfig
        let transportLabel: String
        if connection.activeTransport == "Wi-Fi", let ssid = connection.wifiName, !ssid.isEmpty {
            transportLabel = "Wi-Fi · \(ssid)"
        } else {
            transportLabel = connection.activeTransport
        }
        return SessionSummary(
            macName: connection.macName,
            streaming: connection.phase == .streaming,
            activeTransport: transportLabel,
            logicalSize: config.map { "\($0.pointWidth) × \($0.pointHeight)" },
            detail: config.map { "\($0.pixelWidth) × \($0.pixelHeight) px · \($0.refreshHz) Hz · \($0.codec == .hevc ? "HEVC" : "H.264")" },
            framesShown: connection.framesShown,
            framesDropped: connection.framesDropped,
            liveFPS: connection.liveFPS,
            liveLatencyMs: connection.liveLatencyMs,
            lastError: connection.lastError)
    }
}

private struct ControlsPanelGlassModifier: ViewModifier {
    let shape: RoundedRectangle
    let reduceTransparency: Bool
    let contrast: ColorSchemeContrast
    var glassID: Namespace.ID? = nil
    /// The glass is drawn by `GlassUnfold` instead (P1-206).
    var glassless = false
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        if glassless {
            content
        } else if #available(iOS 26.0, *), !reduceTransparency {
            Group {
                if isDark {
                    content
                        .glassEffect(
                            .regular.tint(Color(red: 0.05, green: 0.08, blue: 0.14).opacity(0.45)),
                            in: shape
                        )
                        .modifier(GlassMorphID(id: "controls", namespace: glassID))
                } else {
                    content
                        .glassEffect(.regular, in: shape)
                        .modifier(GlassMorphID(id: "controls", namespace: glassID))
                }
            }
            .shadow(color: .black.opacity(isDark ? 0.36 : 0.16), radius: 24, y: 10)
        } else {
            content
                .background {
                    if reduceTransparency {
                        shape.fill(isDark ? Color(red: 0.08, green: 0.10, blue: 0.14) : Color(red: 0.95, green: 0.96, blue: 0.98))
                    } else {
                        shape.fill(.ultraThinMaterial)
                            .background(
                                isDark ? Color(red: 0.05, green: 0.07, blue: 0.12).opacity(0.65) : Color.white.opacity(0.55),
                                in: shape
                            )
                    }
                }
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(
                        (isDark ? Color.white : Color.black).opacity(contrast == .increased ? 0.40 : (isDark ? 0.14 : 0.10)),
                        lineWidth: contrast == .increased ? 1.5 : 0.5
                    )
                )
                .shadow(color: .black.opacity(isDark ? 0.36 : 0.16), radius: 24, y: 10)
        }
    }
}

/// The Controls button's glass becoming the panel (P1-206): one body of glass whose outline
/// pours from the button's circle to the panel, the edges facing the panel ahead of the rest;
/// the glyph softens and goes as the glass leaves it, and the panel's items, already in place,
/// are uncovered by the glass. Run backwards it pours back into the button and the glyph returns.
struct GlassUnfold: ViewModifier, @preconcurrency Animatable {
    var progress: Double
    let source: CGRect
    let target: CGRect
    let streaming: Bool
    let contrast: ColorSchemeContrast
    @Environment(\.colorScheme) private var colorScheme

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private static func ramp(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    func body(content: Content) -> some View {
        // Pours towards the panel (P1-206, as liquidglass.onemorethink.dev's Menu): each edge has
        // its own progress, and an edge that travels further runs ahead of the rest, so the glass
        // flows to its place instead of scaling up. The same path runs back on closing.
        let p = min(max(progress, -0.05), 1.12)
        let lead = p < 1 ? 1 - pow(1 - max(p, 0), 1.9) : p
        let travel = [abs(target.minX - source.minX), abs(target.maxX - source.maxX),
                      abs(target.minY - source.minY), abs(target.maxY - source.maxY)]
        let far = max(travel.max() ?? 1, 1)
        func edge(_ from: CGFloat, _ to: CGFloat, _ i: Int) -> CGFloat {
            let w = travel[i] / far
            let e = p + (lead - p) * Double(w)
            return from + (to - from) * CGFloat(e)
        }
        let minX = edge(source.minX, target.minX, 0), maxX = edge(source.maxX, target.maxX, 1)
        let minY = edge(source.minY, target.minY, 2), maxY = edge(source.maxY, target.maxY, 3)
        let r = CGRect(x: min(minX, maxX - 1), y: min(minY, maxY - 1),
                       width: max(maxX - minX, 1), height: max(maxY - minY, 1))
        let corner = min(23 + 3 * CGFloat(min(max(p, 0), 1)), min(r.width, r.height) / 2)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        // The items (P1-207, owner: "seharusnya dia mengikuti alur dari boxnya"): they ride with
        // the glass. The panel's contents are carried by the box's current outline, moved to its
        // centre and scaled with it, so they pour out of the button with the glass and settle
        // when it settles; closing, the glass carries them back into the button.
        let inside = Self.ramp(0.15, 0.75, progress)
        let sx = r.width / max(target.width, 1), sy = r.height / max(target.height, 1)
        let carry = min(max((sx + sy) / 2, 0.15), 1.06)
        let unit = UnitPoint(x: target.midX / max(target.maxX, 1), y: target.midY / max(target.maxY, 1))
        // The button's glyph softens and goes as the glass leaves it.
        let glyph = 1 - Self.ramp(0.0, 0.25, progress)
        let isDark = colorScheme == .dark
        let k = CGFloat(min(max(p, 0), 1))
        return content
            .blur(radius: 5 * (1 - inside))
            .opacity(Self.ramp(0.1, 0.55, progress))
            .scaleEffect(carry, anchor: unit)
            .offset(x: r.midX - target.midX, y: r.midY - target.midY)
            .mask(alignment: .topLeading) {
                shape.frame(width: r.width, height: r.height).padding(.leading, r.minX).padding(.top, r.minY)
            }
            .background(alignment: .topLeading) {
                // Dark Mode's panel tint grows with the glass and is gone by the time it is the
                // button again, so closing ends on the button's own clear glass (P1-209); the
                // glass hands over to the button in the last few per cent.
                glass(shape: shape, dark: isDark, tint: Self.ramp(0.4, 0.9, progress))
                    .opacity(Self.ramp(0.0, 0.22, progress))
                    .frame(width: r.width, height: r.height)
                    .overlay {
                        Image(systemName: "slider.horizontal.3")
                            .font(.wd(17, weight: .semibold))
                            .foregroundStyle(streaming ? AnyShapeStyle(.white) : AnyShapeStyle(Brand.text))
                            .blur(radius: 6 * (1 - glyph))
                            .opacity(glyph)
                            // Stays where the button's glyph is, so on closing the two meet in
                            // one place instead of showing twice (P1-209).
                            .offset(x: source.midX - r.midX, y: source.midY - r.midY)
                    }
                    .shadow(color: .black.opacity((isDark ? 0.36 : 0.16) * Double(k)), radius: 24 * k, y: 10 * k)
                    .padding(.leading, r.minX).padding(.top, r.minY)
            }
    }

    @ViewBuilder private func glass(shape: RoundedRectangle, dark: Bool, tint: Double) -> some View {
        if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(dark ? .regular.tint(Color(red: 0.05, green: 0.08, blue: 0.14).opacity(0.45 * tint)) : .regular, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.4 : 0), lineWidth: 1))
        } else {
            shape.fill(.ultraThinMaterial)
        }
    }
}

/// A glass shape emerging from its source (P1-205): it grows from the source point, comes into
/// focus and turns opaque; run backwards it sinks back into the source.
struct GlassEmerge: ViewModifier, @preconcurrency Animatable {
    var progress: Double
    let anchor: UnitPoint

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1.2)
        content
            .scaleEffect(0.12 + 0.88 * p, anchor: anchor)
            .blur(radius: 14 * (1 - min(p, 1)))
            .opacity(min(p * 2.2, 1))
    }
}

/// Timing for the streaming screen (P1-171). Springs for what the finger moves, easing for
/// what the Mac or the app does on its own; nothing the user waits on runs past 400 ms.
enum Motion {
    /// The app or the Mac shows something: decelerate in.
    static let appEnter: Animation = .easeOut(duration: 0.28)
    /// Overlay to live Mac picture.
    static let reveal: Animation = .easeOut(duration: 0.3)
    /// A tap opens a panel: short spring, barely any bounce.
    static let touchOpen: Animation = .spring(duration: 0.3, bounce: 0.12)
    /// Something leaves: accelerate out, faster than it came in.
    static let dismiss: Animation = .easeIn(duration: 0.18)
    /// The button's glass unfolds into the panel (P1-206): a spring with some give, so the glass
    /// swells a little past its place and settles, as liquid does.
    static let glassOpen: Animation = .spring(duration: 0.59, bounce: 0.14)
    /// Folding back into the button: a spring too, so it never snaps, with almost no bounce.
    static let glassClose: Animation = .spring(duration: 0.42, bounce: 0)
    /// A dragged control settles on an edge.
    static let settle: Animation = .spring(duration: 0.35, bounce: 0.15)
    /// Status text swaps (title, pill) when the stage changes.
    static let statusSwap: Animation = .easeOut(duration: 0.25)

    /// Reading time for the Connected screen: the green ✓ and one word are recognised at a
    /// glance. 1.0 s of a still screen felt like a wait (P1-172); the warp lines gathering
    /// over it fill 1.6 s (P1-176, P1-177; = WarpTunnel.ambientRamp).
    /// P1-191: 1.0 s (owner: from Connected to the desktop felt long); the lines gather faster.
    /// P1-230 (owner: "bagian dari connected ke warpnya apa bisa dipercepat?"): 0.7 s.
    static let connectedReadTime: Duration = .milliseconds(700)
    /// Upper bound when no picture is reported (renderer off, Simulator): reveal anyway.
    static let connectedMaxWait: CFTimeInterval = 2.5

    /// Warp into the Mac (P1-172). One clock from the moment the Connected screen starts to
    /// clear; the stages themselves are in `WarpTunnel`. The desktop starts growing from the
    /// collapsed icon 1.1 s in, 0.3 s after the jump.
    /// P1-191: the warp runs at `WarpTunnel.pace` (1.4×), so the jump comes 0.79 s in.
    /// P1-230: the warp runs at 1.7×, so the reveal comes 0.65 s in.
    static let warpRevealAt: Duration = .milliseconds(647)   // = WarpTunnel.emergeFrom / pace (1.10 / 1.7)
    static let emergeTime: Duration = .milliseconds(550)
    /// Light Mode: the glass wave takes 1.1 s, so the light warp stays behind it this much
    /// longer; removing it early shows black around the opening (P1-185).
    /// P1-192: the cover and the pale room stay until the desktop's bounce has settled
    /// (0.55 + 0.7 = `landLength`): during the bounce the room shows around the window.
    static let lightArrivalHold: Duration = .milliseconds(920)   // P1-233: = landLength − emergeTime (was 700)
    /// How long the Light Mode glass wave takes to open (P1-188; 0.8 s since P1-191).
    /// P1-233: 0.86 s (was 0.8): the ring's visible travel is longer, and it reaches the screen's
    /// edges at `landImpact`.
    nonisolated static let irisLength = 0.86
    /// The glass wave (P1-188), in points: the front's soft edge and swell, the light band's
    /// reach ahead of and behind it, how far the swell pushes, and its colour fringe.
    static let waveFeather: Float = 60
    static let waveLead: Float = 120
    static let waveFringe: Float = 14
    static let waveGlow = 0.7
    /// How far behind the front the cover thins out (P1-190).
    static let waveHaze: Float = 420
    /// The glass wave's front for a progress of 0…1. It starts and ends past the haze, so the
    /// cover is whole at 0 (no mist at the icon) and fully clear at 1.
    /// P1-233: in three fixed stages, so the ring's timing no longer depends on the screen's
    /// size: the haze blooming out of the icon (0…`waveBorn`), the ring crossing the screen to the
    /// farthest corner (…`waveEdge`), and the trailing band sweeping off.
    nonisolated static let waveBorn = 0.22, waveEdge = 0.69
    nonisolated static func waveRadius(progress p: Double, far: CGFloat) -> CGFloat {
        let haze = Double(waveHaze), f = Double(far)
        if p < waveBorn { return CGFloat(-haze * (1 - p / waveBorn)) }
        if p < waveEdge { return CGFloat(f * (p - waveBorn) / (waveEdge - waveBorn)) }
        let tail = Double(waveFeather + waveLead) + haze
        return CGFloat(f + tail * (p - waveEdge) / (1 - waveEdge))
    }
    /// The wave's timing (P1-233, owner: "buat animasinya jauh lebih sinematik"), 0…1 of its
    /// length → progress. Every stage meets the next at the same speed: no stall, no jerk.
    /// - Opening: the haze blooms out of the icon (12 %); the ring crosses the screen gathering
    ///   speed (0.6 → 1.4), so it strikes the edges at `ringHits` of the wave with the desktop's
    ///   landing; the band then sweeps off at that speed.
    /// - Closing, its mirror for the swallow: the ring glides in from past the edges (12 %),
    ///   accelerates across the screen (0.4 → 1.6) and shuts at 90 %; the last glow collapses
    ///   into the point, faster still.
    nonisolated static let ringHits = 0.72, ringShuts = 0.9
    nonisolated static func waveEase(_ x0: Double, opening: Bool) -> Double {
        let x = min(max(x0, 0), 1), a = waveBorn, b = waveEdge, x1 = 0.12
        func quad(_ v: Double, _ k: Double) -> Double { (2 - k) * v + (k - 1) * v * v }  // end slope k
        if opening {
            if x < x1 { return a * quad(x / x1, 0.256) }
            if x < ringHits {
                let u = (x - x1) / (ringHits - x1)
                return a + (b - a) * (0.6 * u + 0.4 * u * u)
            }
            return b + (1 - b) * (x - ringHits) / (1 - ringHits)
        }
        let p: Double
        if x < x1 {
            p = 1 - (1 - b) * quad(x / x1, 0.093)
        } else if x < ringShuts {
            let u = (x - x1) / (ringShuts - x1)
            p = b - (b - a) * (0.4 * u + 0.6 * u * u)
        } else {
            p = a * (1 - quad((x - ringShuts) / (1 - ringShuts), 1.56))
        }
        return 1 - p
    }
    /// The glass ring under the front (P1-191): its thickness, and how hard it refracts what is
    /// under it, in points. The strength falls as the ring spreads out, like a wave losing energy.
    static let lensRing: CGFloat = 40
    static let lensStrength: CGFloat = 26
    /// P1-234 (owner: "efek refraction distortionnya ditambah, biar lebih terasa ketika lingkaran
    /// sudah setengah besar menuju full desktop"): arriving, the ring refracts harder as it grows
    /// from half the way to the far corner to all of it, about 2.5× by the edges, and its band
    /// widens by half. Leaving is unchanged.
    static let lensPeak: CGFloat = lensStrength * 2
    nonisolated static func lensSwell(progress: Double) -> Double {
        let q = min(max((progress - waveBorn) / (waveEdge - waveBorn), 0), 1)
        let t = min(max((q - 0.35) / 0.4, 0), 1)
        return t * t * (3 - 2 * t)
    }
    /// The Connected green lighting the inside of the arriving ring (P1-240, owner: "glow warna
    /// hijau hingga lingkaran setengah layar"), 0…1: full while the dome is full, fading out with
    /// it (the ring 30 → 55 % of the way to the far corner), so the glass that follows is clear.
    nonisolated static func innerGlow(progress: Double) -> Double {
        guard progress > waveBorn else { return 0 }
        let q = min(max((progress - waveBorn) / (waveEdge - waveBorn), 0), 1)
        let f = min(max((q - 0.3) / 0.25, 0), 1)
        let born = min(q / 0.04, 1)   // grows in as the ring leaves the icon
        return born * (1 - f * f * (3 - 2 * f))
    }
    /// The ring's light turning round it (P1-235, owner: "light ringnya dibuat animasi
    /// berputar"), in radians, screen-clockwise positive.
    /// - Arriving: one turn clockwise, fastest as the ring leaves the icon, slowing to a stop as it
    ///   strikes the edges (`ringHits`), so the spin settles with the landing.
    /// - Leaving: counter-clockwise, the way the pucker twirls the desktop, accelerating with the
    ///   closing ring: 1¼ turns, fastest as it shuts into the point.
    nonisolated static func ringSpin(elapsed: Double, length: Double, opening: Bool) -> Double {
        let x = min(max(elapsed / max(length, 0.01), 0), 1)
        if opening {
            let u = min(x / ringHits, 1)
            return 2 * .pi * (1 - pow(1 - u, 3))
        }
        return -2.5 * .pi * x * x
    }
    nonisolated static func lensAmp(progress: Double, opening: Bool = false) -> CGFloat {
        let p = min(max(progress, 0), 1)
        return lensStrength * CGFloat(1 - 0.5 * p + (opening ? 1.2 * lensSwell(progress: p) : 0))
    }
    /// Light Mode: the desktop is pushed in by the ring and settles as it passes (P1-191: in step
    /// with the ring, so the push reads as the ring's doing). Leaving, the camera eases back.
    static let landPush = 1.06
    static let leavePull = 0.9   // P1-224: 0.95; owner: harder, more dramatic
    /// P1-233: the camera pulls back for the whole swallow and on the same accelerating curve as
    /// the ring (it had settled at 0.6 s, before the ring shut).
    nonisolated static var leaveLength: Double { lightRecedeClose }
    nonisolated static let leaveCurve = (0.55, 0.0, 0.85, 0.35)
    /// The landing bounce (P1-192). The ring drives the desktop back from its push-in,
    /// accelerating, until it meets the screen's edges at `landImpact`. The window gives a
    /// little there (its corners round, its edges refract and glow), then springs back past
    /// rest and settles by `landLength`.
    /// P1-233: the impact is the moment the ring strikes the screen's edges (it was 0.18 s
    /// before it, so the desktop bounced under a ring still crossing it).
    nonisolated static let landImpact = irisLength * ringHits   // 0.62 s
    nonisolated static let landLength = landImpact + 0.85
    /// P1-194 (owner: the hand-off to the real desktop must be much smoother):
    /// - the spring starts at exactly the speed the window arrives with (no kink at impact);
    /// - it is softer and better damped;
    /// - everything fades to exactly rest over the last 0.4 s (nothing pops off at the end).
    nonisolated private static let springPeriod = 0.6, springDamping = 5.5
    nonisolated static func landWindow(_ t: Double) -> Double {
        let x = min(max((t - (landLength - 0.4)) / 0.4, 0), 1)
        return 1 - x * x * (3 - 2 * x)
    }
    nonisolated static func landScale(_ t: Double) -> Double {
        if t <= 0 { return landPush }
        if t < landImpact {
            let x = t / landImpact
            return 1 + (landPush - 1) * (1 - x * x * x)
        }
        let tau = t - landImpact
        let omega = 2 * .pi / springPeriod
        let speed = 3 * (landPush - 1) / landImpact       // the approach's speed at impact
        let amp = speed / omega
        return 1 - amp * exp(-springDamping * tau) * sin(omega * tau) * landWindow(t)
    }
    /// The convex desktop (P1-223, owner: "desktop mac dibuat cembung sehingga terasa seperti ada
    /// dorongan dari belakang"): from the moment it shows through the ring the desktop bulges
    /// toward the viewer, its middle swollen by `bulgeStrength`, and is pressed flat as the ring
    /// drives it back. P1-232: it holds by the ring's size (see `bulge`), no longer by time.
    nonisolated static let bulgeStrength = 0.5   // P1-225: was 0.42
    /// Leaving (P1-224, owner: "ketika koneksi mati, maka layar desktop akan mencekung seperti ke
    /// satu titik"): the reverse of the dome. The desktop sinks in toward the icon, its middle
    /// shrinking as if sucked into one point, like Liquify's pucker ("cekungnya seperti liquify
    /// shrink"): each radius r samples from r^p of the dome's radius, p = 1 / (1 + strength), so
    /// it never folds, and its reach stops at the picture's edge in every direction. It sinks
    /// gradually (smoothstep: the desktop is still recognisable as it starts to go) and is deepest (`pinchStrength`, p ≈ 0.24; owner: "buat lebih dramatis") when the ring has covered it.
    /// Negative: concave.
    static let pinchStrength = 3.2
    /// The simulator demo's dome reach, in points (`kDomeReach` in GlassWave.metal).
    static let domeReach: CGFloat = 260
    nonisolated static func leavePinch(_ t: Double) -> Double {
        // P1-227: slow, then fast into the point (was a smoothstep): the twirl is seen forming,
        // then the desktop is swallowed.
        // P1-233: anticipation, an inhale before the swallow: the desktop swells toward the
        // viewer for the first 0.17 s as the ring glides in, then sinks.
        let x = min(max(t / lightRecedeClose, 0), 1)
        let inhale = 0.16 * sin(.pi * min(x / 0.2, 1))
        let sink = pow(max((x - 0.08) / 0.92, 0), 2.2)
        return inhale - pinchStrength * sink
    }
    /// The dome's strength and the radius where it fades out, in a view of `size`, in its own
    /// points, for the view's current `scale` about the icon. The dome spans the opening the
    /// ring has made (owner: "buat cembungnya lebih terlihat"), so what shows through it is one
    /// whole dome, and it widens with the ring up to the farthest corner.
    nonisolated static func bulge(size: CGSize, anchor: UnitPoint, scale: Double = 1,
                                  ringRadius: CGFloat, arriving: Bool,
                                  elapsed: Double) -> (amount: CGFloat, radius: CGFloat) {
        let c = CGPoint(x: size.width * anchor.x, y: size.height * anchor.y)
        let far = max(hypot(c.x, c.y), hypot(size.width - c.x, c.y),
                      hypot(c.x, size.height - c.y), hypot(size.width - c.x, size.height - c.y))
        let s = CGFloat(scale)
        let opening = ringRadius * 1.15 + 40 / s
        // P1-232 (owner: "cembung buldgenya bisa dibuat hingga frame ini"): arriving, the dome
        // holds by the ring's size, not by time: full until the ring spans 70 % of the way to
        // the farthest corner, flat once it is past it (was gone 0.4 s into the wave).
        let q = Double(ringRadius * s / max(far, 1))
        // P1-234 (owner: "bulgenya hingga sampai setengah aja (mirip diawal)"): full until the
        // ring spans 30 % of the way, flat by 55 %; the ring's refraction takes over from there.
        let f = min(max((q - 0.3) / 0.25, 0), 1)
        let amount = arriving ? bulgeStrength * (1 - f * f * (3 - 2 * f)) : leavePinch(elapsed)
        return (CGFloat(amount), min(max(opening, 60 / s), far / s))
    }
    /// How hard the window is pressed at `t`, 0…1: drives its corners, edge refraction and glow.
    nonisolated static func landEnergy(_ t: Double) -> Double {
        guard t > landImpact else { return 0 }
        return min(max((1 - landScale(t)) / 0.018, 0), 1)
    }
    /// The window's edges while pressed: a glass slab's rim, magnifying toward the edge.
    static let bevelWidth: CGFloat = 72
    static let bevelStrength: CGFloat = 50
    /// The rim's refraction and glow (P1-192, owner: stronger on the desktop's frame): struck
    /// at the impact, then fading through the whole bounce, a little brighter while pressed.
    nonisolated static func landRim(_ t: Double) -> Double {
        guard t > landImpact - 0.04 else { return 0 }
        let tau = t - landImpact
        let rise = min(max((tau + 0.04) / 0.08, 0), 1)
        // P1-225 made it decay at 4.2/s; P1-229 (owner: "durasi animasinya dikembalikan") puts
        // it back to 2.6/s. The fringe is kept off the text instead (`MetalVideoRenderer`).
        return min(rise * exp(-2.6 * max(tau, 0)) * 0.75 + landEnergy(t) * 0.35, 1) * landWindow(t)
    }
    static let landCorner: CGFloat = 30
    /// Leaving (P1-196): the window's rim is struck as the camera pulls back, then fades while
    /// the glass ring closes over it; gone by the time the ring has covered the desktop.
    nonisolated static func leaveRim(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        let rise = min(t / 0.05, 1)
        let x = min(max((t - 0.12) / (lightRecedeClose - 0.12), 0), 1)
        return rise * (1 - x * x * (3 - 2 * x))
    }
    /// How long the status screen's edge light runs (P1-231; the tug spring it once timed,
    /// `statusScale`, went with P1-228).
    nonisolated static let statusLength = 1.6
    /// The leaving edge light (P1-231), `t` from the cards' spring start. It rides that spring:
    /// it grows as they fly out, peaks as they overshoot, dims on the rebound, swells a little on
    /// the next overshoot, and dies away as they settle.
    nonisolated static func statusRim(_ t: Double) -> Double {
        guard t > 0, t < statusLength else { return 0 }
        let w0 = 2 * .pi / emergeResponse, z = emergeDamping
        let wd = w0 * (1 - z * z).squareRoot()
        func x(_ s: Double) -> Double { 1 - exp(-z * w0 * s) * (cos(wd * s) + z * w0 / wd * sin(wd * s)) }
        let tp = .pi / wd                        // first overshoot
        let over = x(tp) - 1
        let f = min(max((t - (statusLength - 0.3)) / 0.3, 0), 1)
        let window = 1 - f * f * (3 - 2 * f)
        if t < tp { return max(x(t), 0) / (1 + over) * window }
        let beat = max(0.35 + 0.65 * (x(t) - 1) / over, 0.05)
        return exp(-2.4 * (t - tp)) * beat * window
    }
    /// The rim's strength either way.
    nonisolated static func rim(arriving: Bool, elapsed: Double) -> Double {
        arriving ? landRim(elapsed) : leaveRim(elapsed)
    }
    /// Dark Mode (P1-195): refraction's colour split and the edges' highlight and fringe are
    /// stronger, so they read against a dark desktop as they do against a pale one.
    nonisolated static func dispersion(dark: Bool) -> Float { dark ? 1.8 : 1 }
    /// Prototype (P1-201): `defaults write … wd.ringStyle airdrop` (or launch argument
    /// `-wd.ringStyle airdrop`) switches the glass ring to the AirDrop-style shock wave.
    nonisolated static var ringStyle: Float {
        UserDefaults.standard.string(forKey: "wd.ringStyle") == "airdrop" ? 1 : 0
    }
    /// Controls ▸ Transition effects (P1-200).
    static let transitionEffectsKey = "wd.transitionEffects"
    nonisolated static func edgeBoost(dark: Bool) -> Float { dark ? 1.5 : 1 }
    nonisolated static func desktopScale(arriving: Bool, elapsed: Double) -> Double {
        if arriving { return landScale(elapsed) }
        let c = leaveCurve
        return 1 + (leavePull - 1) * cubic(elapsed / leaveLength, c.0, c.1, c.2, c.3)
    }
    /// `timingCurve(p1x, p1y, p2x, p2y)` at `x`, so code can follow a SwiftUI animation exactly.
    nonisolated static func cubic(_ x0: Double, _ p1x: Double, _ p1y: Double,
                                  _ p2x: Double, _ p2y: Double) -> Double {
        let x = min(max(x0, 0), 1)
        func bez(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        var t = x
        for _ in 0..<8 {
            let f = bez(t, p1x, p2x) - x
            let d = 3 * (1 - t) * (1 - t) * p1x + 6 * (1 - t) * t * (p2x - p1x) + 3 * t * t * (1 - p2x)
            if abs(d) < 1e-6 { break }
            t = min(max(t - f / d, 0), 1)
        }
        return bez(t, p1y, p2y)
    }
    /// The ring's geometry in a view of `size`, in that view's own points. `scale` is the view's
    /// current scale about the icon: the ring sits where the cover's ring is on screen.
    nonisolated static func lens(progress: Double, size: CGSize, anchor: UnitPoint,
                                 scale: Double = 1, opening: Bool = false) -> (center: CGPoint, radius: CGFloat, ring: CGFloat, amp: CGFloat) {
        let c = CGPoint(x: size.width * anchor.x, y: size.height * anchor.y)
        let far = max(hypot(c.x, c.y), hypot(size.width - c.x, c.y),
                      hypot(c.x, size.height - c.y), hypot(size.width - c.x, size.height - c.y))
        let s = CGFloat(scale)
        let ring = lensRing * CGFloat(1 + (opening ? 0.5 * lensSwell(progress: progress) : 0))
        return (c, waveRadius(progress: progress, far: far) / s, ring / s,
                lensAmp(progress: progress, opening: opening) / s)
    }
    /// Arriving: the connected green-teal drifting to a soft violet. Leaving: amber to magenta.
    static let arrivalTints = (Color(red: 0.18, green: 0.80, blue: 0.66), Color(red: 0.55, green: 0.52, blue: 0.98))
    static let leavingTints = (Color(red: 1.00, green: 0.58, blue: 0.24), Color(red: 0.93, green: 0.32, blue: 0.62))
    /// A warp or reverse warp cut short by the connection changing (P1-187).
    static let abort: Animation = .easeOut(duration: 0.4)
    /// Light Mode leaving: how long the glass wave takes to close over the desktop (P1-186).
    /// P1-227 (owner: "durasi saat terputus dibuat sedikit lebih lama"): 0.7 s (was 0.45 s), so
    /// the twirl can be followed. Everything after it is shifted by `recedeExtra`.
    static let lightRecedeClose = 0.85   // P1-232 (owner: "efek terhisapnya ... lebih lama"): was 0.7
    static let recedeExtra = lightRecedeClose - 0.45
    /// P1-228: from the point closing to the icon popping out of it. Negative: it starts just
    /// before the wave's end: the first tenth of a second of the spring is too small to see.
    /// P1-232: −0.08 (was −0.22, when the ring shut at ~65 % of the wave).
    static let emergeGap = -0.08
    /// The emerging status screen's spring (P1-224's hard spring, now per element).
    static let emergeSpring = Spring(response: 0.36, dampingRatio: 0.42)
    nonisolated static let emergeResponse = 0.36, emergeDamping = 0.42
    /// When the last elements (the cards) start out, after the icon: see `SuckedIn`.
    static let emergeLast = 0.32
    /// Leaving the Mac (P1-178): the desktop accelerates away into the icon (0.5 s) and is gone
    /// as it becomes a point; the rest is `WarpTunnel.recedeLength`.
    static let recede: Animation = .timingCurve(0.55, 0, 0.85, 0.35, duration: 0.5)
    static let recedeFade: Animation = .easeIn(duration: 0.1).delay(0.42)
    static let emerge: Animation = .timingCurve(0.6, 0.0, 0.15, 1.0, duration: 0.55)
    /// The emerging desktop becomes opaque early, so it reads as a window rather than a ghost.
    static let emergeFade: Animation = .easeOut(duration: 0.15)
    /// A reconnect within this many seconds of losing the picture skips the warp: a transport
    /// blip recovers in 1–2 s. Unplugging and replugging the cable takes longer (≈5 s seen) and
    /// is a new session the user starts on purpose, so it gets the warp.
    static let quickReconnect: TimeInterval = 3

    /// Banners slide in from the top and fade out with a small lift.
    static func banner(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .top).combined(with: .opacity).animation(appEnter),
            removal: .opacity.combined(with: .offset(y: -8)).animation(dismiss))
    }
}

#if targetEnvironment(simulator)
/// Simulator demo only: a stand-in for the Mac's picture, so the warp-to-desktop hand-off can be
/// watched without a Mac. Never compiled for a device.
private struct DemoMacDesktop: View {
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.10, green: 0.18, blue: 0.42),
                                    Color(red: 0.42, green: 0.22, blue: 0.55),
                                    Color(red: 0.93, green: 0.52, blue: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 18) {
                Image(systemName: "apple.logo")
                Text("Finder").bold()
                Text("File"); Text("Edit"); Text("View"); Text("Go"); Text("Window")
                Spacer()
                Image(systemName: "wifi")
                Text("Mon 7 Dec  10:41")
            }
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 26)
            .background(.black.opacity(0.18))
            VStack {
                Spacer()
                HStack(spacing: 14) {
                    ForEach(["folder.fill", "safari.fill", "envelope.fill", "message.fill",
                             "photo.fill", "music.note", "gearshape.fill"], id: \.self) { name in
                        Image(systemName: name)
                            .font(.system(size: 26))
                            .foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 13))
                    }
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
                .padding(.bottom, 10)
            }
        }
    }
}
#endif

/// How the Mac's picture appears. After a warp it grows from a small rounded window at the
/// centre to full screen; otherwise (quick reconnect, Reduce Motion) it simply fades in.
private struct DesktopEmerge: ViewModifier {
    let shown: Bool
    let fromWarp: Bool
    var anchor: UnitPoint = .center
    /// The session ended: the desktop recedes into the icon instead of fading (P1-178).
    var receding = false
    /// Cut short while receding: fade out where it stands.
    var dropped = false
    let reduceMotion: Bool
    /// Leaving: the ready-to-connect screen's colours (P1-198).
    var leavingTints = Motion.leavingTints
    @Environment(\.colorScheme) private var colorScheme
    @State private var rimStart: Date? = nil
    @State private var rimArriving = true
    /// Light Mode landing (P1-192): when the bounce started.
    @State private var landStart: Date? = nil
    /// Leaving (P1-196): when the rim was struck.
    @State private var leaveStart: Date? = nil

    func body(content: Content) -> some View {
        let grow = fromWarp && !reduceMotion
        let recede = receding && !shown && grow
        // Light Mode (P1-185): no see-through desktop over the pale field (it reads as murky).
        // The desktop is opaque; `WarpIrisCover` above it opens a soft-edged circle from the
        // icon, and the desktop settles from a slight zoom as it lands.
        // P1-195: Dark Mode too (it used to grow out of the icon).
        let softArrival = grow
        // Light Mode leaving (P1-186): the desktop stays whole while the warp's iris closes over
        // it toward the icon, and the camera eases back a little; it is let go once covered.
        let softRecede = softArrival && recede
        let placed = content
            .opacity(dropped && !shown ? 0 : 1)
            .opacity(shown ? 1 : 0)
            .animation(reduceMotion ? nil
                       : (softRecede ? .linear(duration: 0.01).delay(Motion.lightRecedeClose)
                          : recede ? Motion.recedeFade : softArrival && shown ? .easeOut(duration: 0.12)
                          : grow ? Motion.emergeFade : Motion.reveal), value: shown)
            // Radius in unscaled points: ~10 pt on screen while small, square once full screen.
            .clipShape(RoundedRectangle(cornerRadius: shown || !grow || (softArrival && (shown || receding)) ? 0 : 160, style: .continuous))
            // The rim catches the light (P1-189): where a wave from the icon crosses the screen's
            // edge, the edge lights up. Arriving it runs outward in teal and violet as the desktop
            // lands (with the glass wave in Light Mode); leaving it runs back in amber and magenta.
            // Drawn above the picture; the picture itself is untouched.
            .overlay {
                if grow, let rimStart {
                    RimShimmer(start: rimStart, arriving: rimArriving, light: colorScheme == .light,
                               anchor: anchor, leavingTints: leavingTints)
                        .allowsHitTesting(false)
                }
            }
            // Light Mode leaving: the camera eases back (`Motion.desktopScale` follows the same
            // curve, so the video's refraction ring lines up with the cover's). Arriving, the
            // landing bounce below does the moving.
            .scaleEffect(shown || !grow ? 1 : (softArrival ? (receding ? Motion.leavePull : 1) : 0.06),
                         anchor: anchor)
            .animation(softRecede ? .timingCurve(Motion.leaveCurve.0, Motion.leaveCurve.1, Motion.leaveCurve.2,
                                                 Motion.leaveCurve.3, duration: Motion.leaveLength)
                       : recede ? Motion.recede
                       : grow && !softArrival ? Motion.emerge : nil, value: shown)
            .allowsHitTesting(shown)
        // Light Mode landing (P1-192), one spring for all of it: pushed in, driven back by the
        // ring, pressed against the screen's edges (corners round, edges refract in the video
        // and glow here), then springing back past rest. The structure never changes, so the
        // video view is never re-hosted; the timeline only ticks while it lands.
        // Leaving (P1-196): the same rim, struck as the camera pulls back, in the leaving colours.
        return TimelineView(.animation(minimumInterval: nil, paused: landStart == nil && leaveStart == nil)) { ctx in
            let t = landStart.map { ctx.date.timeIntervalSince($0) } ?? Motion.landLength
            let landing = landStart != nil && t < Motion.landLength
            let tl = leaveStart.map { ctx.date.timeIntervalSince($0) } ?? Motion.lightRecedeClose
            let leaving = !landing && leaveStart != nil && tl < Motion.lightRecedeClose
            let energy = landing ? Motion.landEnergy(t) : leaving ? Motion.leaveRim(tl) : 0
            let rim = landing ? Motion.landRim(t) : leaving ? Motion.leaveRim(tl) : 0
            placed
                .clipShape(RoundedRectangle(cornerRadius: Motion.landCorner * energy, style: .continuous))
                .overlay {
                    if rim > 0.01 {
                        // Leaving in Dark Mode the added light was blown out (P1-200): softer.
                        // P1-226: leaving, at half that again: a lit frame round the pucker
                        // made the desktop read as a box (owner review of a recording).
                        EdgeGlow(energy: leaving ? rim * (colorScheme == .dark ? 0.3 : 0.5) : rim,
                                 corner: Motion.landCorner * energy, time: leaving ? tl : t,
                                 light: colorScheme == .light,
                                 tints: leaving ? leavingTints : Motion.arrivalTints, tintedFringe: leaving)
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(landing ? Motion.landScale(t) : 1, anchor: anchor)
        }
            .ignoresSafeArea()
            .onChange(of: shown) { _, now in
                if now, softArrival {
                    let start = Date()
                    landStart = start
                    Task {
                        try? await Task.sleep(for: .seconds(Motion.landLength))
                        if landStart == start { landStart = nil }
                    }
                } else if !now {
                    landStart = nil
                    if softRecede, !dropped {
                        let start = Date()
                        leaveStart = start
                        Task {
                            try? await Task.sleep(for: .seconds(Motion.lightRecedeClose + 0.05))
                            if leaveStart == start { leaveStart = nil }
                        }
                    } else {
                        leaveStart = nil
                    }
                }
                if now { leaveStart = nil }
                guard grow, !dropped else { return }
                let start = Date()
                rimArriving = now
                rimStart = start
                Task {
                    try? await Task.sleep(for: .seconds(RimShimmer.lifetime))
                    if rimStart == start { rimStart = nil }
                }
            }
    }
}

/// The status screen's rim light during that spring (P1-197, P1-199): always on the screen's
/// own edge (never on a shrunken window), strained while tugged and struck at the release, in
/// the ready-to-connect screen's colours (P1-198).
private struct StatusRimLight: View {
    let landAt: Date
    let tints: (Color, Color)
    @Environment(\.colorScheme) private var colorScheme
    /// The iPad screen's corner radius, roughly (as `RimShimmer`).
    private static let corner: CGFloat = 18

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(landAt)
            let rim = Motion.statusRim(t)
            if rim > 0.01 {
                // Light Mode: stronger, so it reads on the pale screen as it does on the dark (P1-200).
                EdgeGlow(energy: colorScheme == .light ? min(rim * 1.7, 1) : rim,
                         corner: Self.corner, time: t, light: colorScheme == .light,
                         tints: tints, tintedFringe: true)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Every transition effect drawn once, tiny, in both appearances (P1-200): see `RootView`.
private struct EffectsWarmup: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                ZStack {
                    WarpTunnel(start: Date(), ambientSince: nil, origin: .center, cover: true)
                        .modifier(GlassWave(run: WaveRun(from: 0, to: 1, length: 1), anchor: .center,
                                            tints: Motion.arrivalTints))
                    EdgeGlow(energy: 0.5, corner: 1, time: 0, light: scheme == .light)
                    EdgeGlow(energy: 0.5, corner: 1, time: 0, light: scheme == .light,
                             tints: Motion.leavingTints, tintedFringe: true)
                    RimShimmer(start: Date(), arriving: false, light: scheme == .light, anchor: .center)
                }
                .environment(\.colorScheme, scheme)
            }
        }
    }
}

/// The window's sides glowing while it is pressed against the screen's edges (P1-192): the
/// rim shader lit all around, in the arrival's teal and violet.
private struct EdgeGlow: View {
    let energy: Double
    let corner: CGFloat
    let time: Double
    /// Dark Mode (P1-195): the glow is added light, with the rim's white core.
    var light = true
    /// Arriving in teal and violet; leaving in amber and magenta (P1-196).
    var tints = Motion.arrivalTints
    /// The colour fringe in `tints` instead of red and blue (leaving, P1-198).
    var tintedFringe = false

    var body: some View {
        let boost = Motion.edgeBoost(dark: !light)
        GeometryReader { geo in
            ZStack {
                Rectangle().colorEffect(ShaderLibrary.rimGlow(.float2(geo.size), .float(corner), .float2(CGPoint.zero),
                                                              .float(0), .float(1e6), .float(time),
                                                              .float(min(energy * 1.1, 1)), .float(light ? 1 : 0),
                                                              .color(tints.0), .color(tints.1)))
                    .blendMode(light ? .normal : .plusLighter)
                // Edge highlight with its chromatic fringe (P1-193); added light in Dark Mode.
                Rectangle().colorEffect(ShaderLibrary.edgeHighlight(.float2(geo.size), .float(max(corner, 1)),
                                                                    .float(min(energy * 1.3, 1)),
                                                                    .color(tints.1), .float(boost),
                                                                    .color(tints.0), .float(tintedFringe ? 1 : 0)))
                    .blendMode(light ? .normal : .plusLighter)
            }
        }
    }
}

/// The screen's edge catching the light as a wave from the icon crosses it (P1-189).
private struct RimShimmer: View {
    let start: Date
    let arriving: Bool
    let light: Bool
    let anchor: UnitPoint
    var leavingTints = Motion.leavingTints

    static let lifetime = 1.6
    /// The width of the lit stretch, in points, measured across the wave.
    private static let reach: CGFloat = 220

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(start)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let c = CGPoint(x: w * anchor.x, y: h * anchor.y)
                let far = [CGPoint.zero, CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: w, y: h)]
                    .map { hypot($0.x - c.x, $0.y - c.y) }.max() ?? 1
                let near = max(min(c.x, c.y, w - c.x, h - c.y), 0)
                let (r, alpha) = front(t: t, near: near, far: far)
                let tints = arriving ? Motion.arrivalTints : leavingTints
                if alpha > 0 {
                    Rectangle()
                    .colorEffect(ShaderLibrary.rimGlow(
                        .float2(geo.size), .float(Self.corner), .float2(c), .float(r),
                        .float(Self.reach), .float(t), .float(alpha), .float(light ? 1 : 0),
                        .color(tints.0), .color(tints.1)))
                    .blendMode(light ? .normal : .plusLighter)
                }
            }
        }
        .ignoresSafeArea()
    }

    /// The iPad screen's corner radius, roughly.
    private static let corner: Float = 18

    /// Where the wave front is and how bright the rim is, `t` seconds in.
    private func front(t: Double, near: CGFloat, far: CGFloat) -> (CGFloat, Double) {
        // It follows the glass wave's own front (see `GlassWave.shader`), in both modes since
        // P1-195.
        let delay = 0.0
        let length = arriving ? Motion.irisLength : Motion.lightRecedeClose
        let x = min(max((t - delay) / length, 0), 1)
        // P1-233: the wave's own timing (it still followed the old ease-in-out after P1-232).
        let wave = arriving ? Motion.waveEase(x, opening: true) : 1 - Motion.waveEase(x, opening: false)
        let r = Motion.waveRadius(progress: wave, far: far)
        let rise = min(max((t - delay) / 0.08, 0), 1)
        let fall = 1 - min(max((x - 0.75) / 0.25, 0), 1)
        return (r, t < delay ? 0 : rise * fall)
    }
}


/// One stretch of the Light Mode glass wave (P1-188): its front runs from `from` to `to`
/// (0 = at the icon, 1 = past the screen's far corner) over `length` seconds.
/// A wave cut short starts a new run from where the old one stood: it comes to rest there,
/// then turns back.
struct WaveRun: Equatable {
    var start = Date()
    var from: Double
    var to: Double
    var length: Double

    func progress(at now: Date) -> Double {
        let x = min(max(now.timeIntervalSince(start) / length, 0), 1)
        return from + (to - from) * Motion.waveEase(x, opening: to > from)
    }
}

/// The Light Mode warp cover's front as a glass wave (P1-188): clear inside, the warp
/// swelling and fringing at the front, and a band of light that leads the front and trails
/// behind it. Once a closing wave reaches the icon, its light lingers there and fades.
/// Applied to the warp cover only; the video view below is never touched.
private struct GlassWave: ViewModifier {
    let run: WaveRun
    let anchor: UnitPoint
    let tints: (Color, Color)
    /// The colour fringe in `tints` instead of red and blue (leaving, P1-198).
    var tintedFringe = false
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let tinted = tintedFringe ? 1.0 : 0.0
        let boost = Double(Motion.edgeBoost(dark: colorScheme == .dark))
        let innerScale = colorScheme == .dark ? 1.1 : 0.8
        return TimelineView(.animation) { ctx in
            let now = ctx.date
            let p = run.progress(at: now)
            let elapsed = now.timeIntervalSince(run.start)
            // Light: full while the front travels, softening as it leaves the screen, and
            // lingering for 0.6 s at the icon after a close.
            let leaving = 1 - smoothstep(0.82, 1.0, p)
            let after = run.to < run.from ? 1 - smoothstep(0, 0.6, elapsed - run.length) : 1
            let glow = Motion.waveGlow * leaving * after
            let flash = run.to > run.from && run.from == 0 ? 1.0 : 0.0
            let tintA = tints.0
            let tintB = tints.1
            content.visualEffect { view, proxy in
                view.layerEffect(Self.shader(size: proxy.size, anchor: anchor, progress: p,
                                             elapsed: elapsed, glow: glow, flash: flash,
                                             tintA: tintA, tintB: tintB, boost: boost, tinted: tinted,
                                             opening: run.to > run.from,
                                             // P1-234 (owner: "sama efek airdropnya juga"): the
                                             // ring's light, its bloom and the glow spilling ahead
                                             // of it, grows with the refraction from half the way
                                             // to the edges: wider and brighter, up to 1.7×.
                                             light: run.to > run.from ? 1 + 0.7 * Motion.lensSwell(progress: p) : 1,
                                             spin: Motion.ringSpin(elapsed: elapsed, length: run.length,
                                                                   opening: run.to > run.from),
                                             spinDir: run.to > run.from ? 1 : -1,
                                             // P1-240: brighter over the dark desktop, subtler in Light Mode.
                                             inner: run.to > run.from
                                                 ? Motion.innerGlow(progress: p) * innerScale : 0),
                                 maxSampleOffset: Self.reach)
            }
        }
        .ignoresSafeArea()
    }

    private func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func prewarm() async {
        if #available(iOS 18.0, *) {
            let shader = Self.shader(size: CGSize(width: 2, height: 2), anchor: .center, progress: 0.5,
                                     elapsed: 0, glow: 0, flash: 0, tintA: .clear, tintB: .clear, boost: 1, tinted: 0)
            try? await shader.compile(as: .layerEffect)
            let lens = ShaderLibrary.lensRefract(.float2(CGPoint.zero), .float(0), .float(1), .float(0),
                                                 .float2(CGSize(width: 2, height: 2)), .float(1), .float(0), .float(1),
                                                 .color(.clear), .float(0), .float(0), .float(0), .float(1))
            try? await lens.compile(as: .layerEffect)
            let edge = ShaderLibrary.edgeHighlight(.float2(CGSize(width: 2, height: 2)), .float(1), .float(0), .color(.clear), .float(1),
                                                     .color(.clear), .float(0))
            try? await edge.compile(as: .colorEffect)
            let rim = ShaderLibrary.rimGlow(.float2(CGSize(width: 2, height: 2)), .float(1), .float2(CGPoint.zero),
                                            .float(0), .float(1), .float(0), .float(0), .float(0),
                                            .color(.clear), .color(.clear))
            try? await rim.compile(as: .colorEffect)
        }
    }

    nonisolated private static let reach = CGSize(width: Motion.lensPeak + CGFloat(Motion.waveFringe) * 1.5 + 2,
                                                  height: Motion.lensPeak + CGFloat(Motion.waveFringe) * 1.5 + 2)

    nonisolated private static func shader(size: CGSize, anchor: UnitPoint, progress: Double,
                                           elapsed: Double, glow: Double, flash: Double,
                                           tintA: Color, tintB: Color, boost: Double, tinted: Double,
                                           opening: Bool = false, light: Double = 1,
                                           spin: Double = 0, spinDir: Double = 0, inner: Double = 0) -> Shader {
        let lens = Motion.lens(progress: progress, size: size, anchor: anchor, opening: opening)
        return ShaderLibrary.glassWave(.float2(lens.center), .float(lens.radius), .float(Motion.waveFeather),
                                       .float(Motion.waveHaze), .float(lens.ring), .float(lens.amp),
                                       .float(Motion.waveLead), .float(Double(Motion.waveFringe) * boost),
                                       .float(elapsed), .float(glow), .float(flash),
                                       .color(tintA), .color(tintB), .float(boost * light), .float(tinted),
                                       .float(Motion.ringStyle), .float(spin), .float(spinDir), .float(inner))
    }
}

#if targetEnvironment(simulator)
/// The simulator's demo desktop bends through the ring as the video does on the iPad (P1-191).
private struct DemoLens: ViewModifier {
    let wave: WaveRun?
    let anchor: UnitPoint
    /// Leaving: the colour split in this colour (P1-200).
    var fringe: Color? = nil
    @Environment(\.colorScheme) private var colorScheme

    /// One structure whether or not a wave runs (P1-224): switching between the plain content and
    /// the timeline re-created the view, and the recede's effect never showed.
    func body(content: Content) -> some View {
        let disp = Motion.dispersion(dark: colorScheme == .dark)
        TimelineView(.animation(minimumInterval: nil, paused: wave == nil)) { ctx in
            let elapsed = wave.map { ctx.date.timeIntervalSince($0.start) } ?? 0
            let p = wave?.progress(at: ctx.date) ?? 1
            let arriving = wave.map { $0.to > $0.from } ?? true
            let scale = wave == nil ? 1 : Motion.desktopScale(arriving: arriving, elapsed: elapsed)
            let bevel = wave == nil ? 0 : Motion.bevelStrength * CGFloat(Motion.rim(arriving: arriving, elapsed: elapsed))
            let on = wave != nil
            content.visualEffect { view, proxy in
                let g = Motion.lens(progress: p, size: proxy.size, anchor: anchor, scale: scale, opening: arriving)
                // Arriving only: leaving, SwiftUI drew the layer blank with the pucker on (the
                // iPad's Metal renderer is not affected), so the demo leaves it out.
                let dome = on && arriving ? Motion.bulge(size: proxy.size, anchor: anchor, scale: scale,
                                                         ringRadius: g.radius, arriving: arriving, elapsed: elapsed)
                                          : (amount: CGFloat(0), radius: CGFloat(1))
                let reach = (Motion.lensPeak + Motion.bevelStrength) * 1.5 + Motion.domeReach
                return view.layerEffect(ShaderLibrary.lensRefract(.float2(g.center), .float(g.radius),
                                                                       .float(g.ring), .float(on ? g.amp : 0),
                                                                       .float2(proxy.size), .float(Motion.bevelWidth),
                                                                       .float(bevel), .float(disp),
                                                                       .color(fringe ?? .clear), .float(fringe == nil ? 0 : 1),
                                                                       .float(Motion.ringStyle),
                                                                       .float(dome.amount), .float(dome.radius)),
                                        maxSampleOffset: CGSize(width: reach, height: reach),
                                        isEnabled: on)
            }
        }
    }
}
#endif

/// Drives the glass ring's refraction in the video renderer (P1-191): once per display frame
/// while a Light Mode wave runs, it hands the renderer the ring as it is on screen, in the
/// video view's own pixels (the view is scaled about the icon meanwhile), and switches it off
/// when the wave is done.
@MainActor
final class LensDriver: NSObject {
    static let shared = LensDriver()
    private var link: CADisplayLink?
    private var run: WaveRun?
    private var arriving = true
    private var anchor: UnitPoint = .center
    private var dark = false
    private var fringe = SIMD4<Float>(0, 0, 0, 0)
    private weak var renderer: MetalVideoRenderer?

    func start(_ run: WaveRun, anchor: UnitPoint, dark: Bool, fringe: Color? = nil,
               renderer: MetalVideoRenderer?) {
        guard let renderer else { return }
        self.run = run
        self.dark = dark
        self.fringe = .zero
        if let fringe {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(fringe).getRed(&r, green: &g, blue: &b, alpha: &a)
            self.fringe = SIMD4(Float(min(max(r, 0), 1)), Float(min(max(g, 0), 1)), Float(min(max(b, 0), 1)), 1)
        }
        self.arriving = run.to > run.from
        self.anchor = anchor
        self.renderer = renderer
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        tick()
    }

    @objc private func tick() {
        guard let run, let renderer else { finish(); return }
        let now = Date()
        let elapsed = now.timeIntervalSince(run.start)
        let end = arriving ? max(run.length, Motion.landLength) : run.length
        guard elapsed < end + 0.05 else { finish(); return }
        let layer = renderer.layer
        let px = layer.contentsScale
        let scale = Motion.desktopScale(arriving: arriving, elapsed: elapsed)
        let g = Motion.lens(progress: run.progress(at: now), size: layer.bounds.size, anchor: anchor, scale: scale,
                            opening: arriving)
        let bevel = Motion.bevelStrength * CGFloat(Motion.rim(arriving: arriving, elapsed: elapsed))
        let dome = Motion.bulge(size: layer.bounds.size, anchor: anchor, scale: scale,
                                ringRadius: g.radius, arriving: arriving, elapsed: elapsed)
        renderer.setLens(.init(center: SIMD2(Float(g.center.x * px), Float(g.center.y * px)),
                               radius: Float(g.radius * px), ring: Float(g.ring * px), amp: Float(g.amp * px),
                               bevel: Float(Motion.bevelWidth * px), bevelAmp: Float(bevel * px),
                               dispersion: Motion.dispersion(dark: dark), fringe: fringe,
                               echo: Motion.ringStyle, bulge: Float(dome.amount),
                               bulgeRadius: Float(dome.radius * px)))
    }

    private func finish() {
        link?.invalidate()
        link = nil
        run = nil
        renderer?.setLens(nil)   // one clean redraw
        renderer = nil
    }
}

/// Frame timing while a warp or reverse warp plays (P1-187): one log line per animation with
/// frame count, mean and worst interval, and hitches (frames that took more than 1.5 display
/// intervals). Runs only during those animations.
@MainActor
final class MotionFrameProbe: NSObject {
    static let shared = MotionFrameProbe()
    private var link: CADisplayLink?
    private var label = ""
    private var last: CFTimeInterval = 0
    private var intervals: [Double] = []
    private var expected: Double = 1.0 / 60

    func start(_ label: String) {
        stop()
        self.label = label
        intervals.removeAll(keepingCapacity: true)
        last = 0
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        guard intervals.count > 2 else { return }
        let ms = intervals.map { $0 * 1000 }
        let mean = ms.reduce(0, +) / Double(ms.count)
        let worst = ms.max() ?? 0
        let hitches = intervals.filter { $0 > expected * 1.5 }.count
        ClientLog.write(String(format: "motion %@: %d frames, mean %.1f ms, worst %.1f ms, hitches %d (display %.0f Hz)",
                               label, ms.count + 1, mean, worst, hitches, 1 / expected))
    }

    @objc private func tick(_ link: CADisplayLink) {
        let frame = link.targetTimestamp - link.timestamp
        if frame > 0 { expected = frame }
        if last > 0 { intervals.append(link.timestamp - last) }
        last = link.timestamp
    }
}

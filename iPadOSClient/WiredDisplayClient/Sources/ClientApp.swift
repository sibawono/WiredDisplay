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

    /// Sends a one-tap macOS shortcut from the iPad Input tab (works without a hardware keyboard).
    func sendQuickAction(_ action: QuickAction) {
        guard let session else { return }
        for usage in action.usages { session.send(.key(usage: usage, down: true)) }
        for usage in action.usages.reversed() { session.send(.key(usage: usage, down: false)) }
    }

    func setAudio(speaker: Bool, microphone: Bool) {
        wantedAudio = (speaker, microphone)
        if speaker || microphone { connection.lastError = nil }
        connection.speakerOn = speaker
        connection.microphoneOn = microphone
        // The route is sent from onStateChange once audio really runs (or fails).
        audio.apply(speaker: speaker, microphone: microphone)
        if !speaker && !microphone { session?.setAudioRoute(speaker: false, microphone: false) }
    }

    func setMicrophone(_ enabled: Bool) {
        micRequestGeneration &+= 1
        let gen = micRequestGeneration
        guard enabled else { return setAudio(speaker: audio.speakerOn, microphone: false) }
        Task { @MainActor in
            let granted = await ClientAudio.requestMicrophonePermission()
            guard gen == micRequestGeneration else { return }
            if granted {
                setAudio(speaker: audio.speakerOn, microphone: true)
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
        } else {
            // Nobody receives the frames now: invalidate any pending permission prompt and stop capturing.
            cameraRequestGeneration &+= 1
            camera.stop()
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

@main
struct WiredDisplayClientApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(app: app, connection: app.connection)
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
                        if let warpStart {
                            WarpTunnel(start: warpStart, origin: warpOrigin)
                        }
                        StatusScreen(info: statusInfo, onReconnect: { app.reconnect() },
                                     departing: departing,
                                     onHeroIconCenter: { heroIconCenter = $0 })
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
                .modifier(DesktopEmerge(shown: videoShown, fromWarp: emergeFromWarp, anchor: warpOrigin, reduceMotion: reduceMotion))
            #if targetEnvironment(simulator)
            if demoConnected {
                DemoMacDesktop()
                    .modifier(DesktopEmerge(shown: videoShown, fromWarp: emergeFromWarp, anchor: warpOrigin, reduceMotion: reduceMotion))
            }
            #endif
            Color.clear.frame(width: 0, height: 0)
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
            // Simulator check for the warp (P1-172): `-wdDemoWarp` replays the real sequence with
            // no Mac attached: Connected for the reading time, then the warp. Never compiled for a device.
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-wdDemoWarp") else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    withAnimation(Motion.statusSwap) { demoConnected = true }
                    try? await Task.sleep(for: Motion.connectedReadTime)
                    // Same steps as the real reveal: warp, then the desktop fades in under it.
                    emergeFromWarp = true
                    departing = true
                    warpStart = Date()
                    try? await Task.sleep(for: Motion.warpRevealAt)
                    videoRevealed = true
                    try? await Task.sleep(for: Motion.emergeTime)
                    warpStart = nil
                    departing = false
                    try? await Task.sleep(for: .seconds(3))
                    videoRevealed = false
                    emergeFromWarp = false
                    demoConnected = false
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
                        videoRevealed = true   // DesktopEmerge owns the curves.
                        if useWarp {
                            // Keep the streaks behind the growing desktop until it fills the screen.
                            try? await Task.sleep(for: Motion.emergeTime)
                            guard !Task.isCancelled else { return }
                            warpStart = nil
                            departing = false   // hidden under the full-screen desktop
                        }
                    }
                } else {
                    #if targetEnvironment(simulator)
                    if demoConnected { return }   // the demo has no Mac; ignore listener errors
                    #endif
                    if videoRevealed { lastVideoHiddenAt = Date() }
                    videoRevealed = false
                    warpStart = nil
                    departing = false
                }
            }

            if showStatsHUD, connection.phase == .streaming, connection.liveFPS > 0 {
                StatsHUD(fps: connection.liveFPS,
                         latencyMs: connection.liveLatencyMs,
                         codec: connection.streamConfig.map { $0.codec == .hevc ? "HEVC" : "H.264" })
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 16).padding(.leading, 16)
                    .transition(.opacity)
                    .allowsHitTesting(false)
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
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// The button can be dragged anywhere and settles on the nearer side edge, so it can
    /// sit where it covers nothing the user is working on. A tap still opens the panel.
    private func movableControls(in space: CGSize) -> some View {
        let button = ControlsButton.footprint
        let range = CGSize(width: max(space.width - button, 0), height: max(space.height - button, 0))
        let origin = CGPoint(x: controlsX * range.width + controlsDrag.width, y: controlsY * range.height + controlsDrag.height)
        return ZStack(alignment: .topLeading) {
            if showControls {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { showControls = false }
                    .accessibilityHidden(true)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)),
                                            removal: .opacity.animation(.easeIn(duration: 0.15))))
                controlsPanel(in: space, buttonY: origin.y)
            }
            ControlsButton(streaming: connection.phase == .streaming, resting: controlsResting) {
                controlsTouched += 1
                showControls.toggle()
            }
            .onHover { hovering in
                if hovering {
                    controlsResting = false
                    controlsTouched += 1
                }
            }
            .offset(x: origin.x, y: origin.y)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : (showControls ? Motion.touchOpen : Motion.dismiss), value: showControls)
        .onChange(of: showControls) { _, open in
            if !open { app.videoView.becomeFirstResponder() }
        }
    }

    /// The panel opens beside the button on regular widths, or centered with safe margins on
    /// compact widths (Slide Over), and respects Reduce Transparency & Increase Contrast.
    private func controlsPanel(in space: CGSize, buttonY: CGFloat) -> some View {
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
        let anchor = UnitPoint(x: isCompact ? 0.5 : (onRight ? 1 : 0),
                               y: height > 0 ? min(max((buttonY + button / 2 - y) / height, 0), 1) : 0.5)
        return ControlsPanel(app: app, connection: connection, close: { showControls = false })
            .frame(width: width, height: height)
            .modifier(ControlsPanelGlassModifier(shape: shape, reduceTransparency: reduceTransparency, contrast: contrast))
            .background {
                // Escape on a hardware keyboard closes the panel.
                Button("Close") { showControls = false }
                    .keyboardShortcut(.cancelAction)
                    .hidden()
            }
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { showControls = false }
            .offset(x: x, y: y)
            .transition(reduceMotion ? .opacity : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: anchor)),
                removal: .opacity.combined(with: .scale(scale: 0.97, anchor: anchor))))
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
            brightness: Binding(
                get: { Double(connection.screenBrightness) },
                set: { app.setScreenBrightness(Float($0)) }),
            showStatsHUD: $showStatsHUD,
            speaker: Binding(get: { connection.speakerOn },
                             set: { app.setAudio(speaker: $0, microphone: connection.microphoneOn) }),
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
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        if #available(iOS 26.0, *), !reduceTransparency {
            Group {
                if isDark {
                    content
                        .glassEffect(
                            .regular.tint(Color(red: 0.05, green: 0.08, blue: 0.14).opacity(0.45)),
                            in: shape
                        )
                } else {
                    content
                        .glassEffect(.regular, in: shape)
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
    /// A dragged control settles on an edge.
    static let settle: Animation = .spring(duration: 0.35, bounce: 0.15)
    /// Status text swaps (title, pill) when the stage changes.
    static let statusSwap: Animation = .easeOut(duration: 0.25)

    /// Reading time for the Connected screen: the green ✓ and one word are recognised at a
    /// glance; 1.0 s felt like a wait on the owner's iPad (P1-172).
    static let connectedReadTime: Duration = .milliseconds(600)
    /// Upper bound when no picture is reported (renderer off, Simulator): reveal anyway.
    static let connectedMaxWait: CFTimeInterval = 2.5

    /// Warp into the Mac (P1-172). One clock from the moment the Connected screen starts to
    /// clear; the stages themselves are in `WarpTunnel`. The desktop starts growing from the
    /// collapsed icon 0.74 s in, 0.3 s after the jump.
    static let warpRevealAt: Duration = .milliseconds(740)   // = WarpTunnel.emergeFrom
    static let emergeTime: Duration = .milliseconds(550)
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
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let grow = fromWarp && !reduceMotion
        content
            .opacity(shown ? 1 : 0)
            .animation(reduceMotion ? nil : (grow ? Motion.emergeFade : Motion.reveal), value: shown)
            // Radius in unscaled points: ~10 pt on screen while small, square once full screen.
            .clipShape(RoundedRectangle(cornerRadius: shown || !grow ? 0 : 160, style: .continuous))
            // Arrival: a green glow along the desktop's edges as it lands, then gone.
            .overlay {
                if grow {
                    Color.clear.keyframeAnimator(initialValue: 0.0, trigger: shown) { view, glow in
                        view.overlay(RoundedRectangle(cornerRadius: 0)
                            .strokeBorder(BackdropMood.connected.primaryGlow, lineWidth: 10)
                            .blur(radius: 14)
                            .opacity(glow))
                    } keyframes: { _ in
                        KeyframeTrack {
                            LinearKeyframe(0.0, duration: shown ? 0.36 : 0.001)
                            CubicKeyframe(shown ? 0.85 : 0.0, duration: shown ? 0.2 : 0.001)
                            CubicKeyframe(0.0, duration: shown ? 0.45 : 0.001)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .scaleEffect(shown || !grow ? 1 : 0.06, anchor: anchor)
            .animation(grow ? Motion.emerge : nil, value: shown)
            .allowsHitTesting(shown)
            .ignoresSafeArea()
    }
}

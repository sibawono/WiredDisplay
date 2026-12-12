import AppKit
import SwiftUI
@preconcurrency import UserNotifications
import WDHostCore
import WDTransport

// The menu bar panel (popover): an icon tab bar over cards, in the style of
// modern menu bar utilities. Pure views over a snapshot, so it can be
// rendered without a session (`--render-panel`).

struct PanelSnapshot {
    struct Paired: Identifiable, Equatable {
        var id: String { key }
        var name: String
        var model: String?
        var key: String
        /// "iPad Air 13-inch (M2) · Key 0d7238ca"; the key alone when the
        /// model was never read (paired before it was recorded).
        var detail: String { [model, "Key \(key)"].compactMap { $0 }.joined(separator: " · ") }
    }

    struct AndroidUSBDevice: Identifiable, Equatable {
        var id: String { serial }
        var serial: String
        var name: String
        var inAccessoryMode: Bool
        var approved: Bool
    }

    enum ConnectionVisualState: Equatable {
        case connected, waiting, disconnected
    }

    var stateText = "Waiting for the iPad"
    var stateColor: Color = .orange
    var connectionVisual: ConnectionVisualState = .waiting
    var connectedFor: String?
    /// Other iPads streaming at the same time (D-041).
    var otherIPads: [String] = []
    var looksLike: String?
    var displaySpace: VirtualDisplayController.Space?
    var canChangeDisplaySpace = false
    var displaySpaceError = false
    var isExtendedDisplay = false
    var displayPosition: DisplayPosition?
    var iPadBatteryLevel: Int?
    var iPadBatteryCharging = false
    var transportLabel: String?
    var transportDetail: String?
    var liveFPS: Double = 0
    var liveEncodeP50Ms: Double = 0
    var liveRTTMs: Double?
    var liveBitrateMbps: Int?
    var videoDropped = 0
    var fileTransferStatus: String?
    var fileTransferProgress: Double?
    var lastReceivedFileURL: URL?
    var pixels: String?
    var encoding: String?
    var liveTelemetry: String?
    var limitNote: String?
    var canResetDecodeLimits = false
    var brightness: Float?
    var quality: QualityPreset?
    /// Streaming over Wi-Fi with a 4:4:4 preset, which is sent as 4:2:0 there.
    var qualityLimitedByWiFi = false
    var inputEnabled = false
    var accessibility = false
    var screenRecording = false
    var speaker = false
    var microphone = false
    var audioDriver = AudioDriverSetup(installed: false, loaded: false, matchesBundled: nil)
    var microphonePermission = true
    var macOutputIsIPad = false
    var cameraEnabled = false
    var cameraCenterStage = true
    var cameraAvailability: CameraBridge.Availability = .notInstalled
    var cameraFPS = 0
    var cameraError: String?
    var cameraConnected = false
    var cameraExtensionBundled = false
    var cameraExtensionEnabledInSystem = false
    var cameraExtensionStatus: String?
    var autoSwitchAudio = true
    var matchRefresh = true
    var localCursor = true
    var proBitrate = false
    var usbSuperSpeed = false
    var displayP3 = false
    var hideIPadControlsButton = false
    var clipboardSyncEnabled = true
    var autoSwitchMicrophone = true
    var bothSpeakers = false
    var bothSpeakersDelayMs: Double = 45
    var bothSpeakersBalance: Double = 1.0
    var bothSpeakersPlacement: SpeakerPlacement = .standard
    var paired: [Paired] = []
    var connectionCode: String?
    var touchID = TouchIDSetup(sudoModule: false, lockScreenPlugin: false, installedKey: nil, iPadKey: nil)
    /// Admin Touch ID is paused after repeated requests (HostFleet's loop guard).
    var adminTouchIDPaused = false
    var pamAllowWiFi = false
    var pamEnrolledKeyFingerprint: String?
    var localAuthAutofillEnabled = false
    var localAuthAutofillStatus: LocalAuthAutofill.Status = .disabled
    var localAuthHasPassword = false
    var sshAgentEnabled = false
    var sshAgentListening = false
    var sshAgentFingerprint: String?
    var openAtLogin = false
    var keepDisplayAwake = true
    var keepMacAwake = false
    var transportMode: TransportMode = .usbOnly
    var androidUSBDevices: [AndroidUSBDevice] = []
    var loginNeedsApproval = false
    var version = "0.0"
    var updateCheckEnabled = true
    /// False for a development build, which has no version to compare.
    var updateCanCheck = true
    var updateState: UpdateChecker.State = .idle
    var updateLastCheck: Date?
}

struct PanelActions {
    var setDisplaySpace: (VirtualDisplayController.Space) -> Void = { _ in }
    var setDisplayPosition: (DisplayPosition) -> Void = { _ in }
    var sendFileToiPad: () -> Void = {}
    var revealReceivedFile: (URL) -> Void = { _ in }
    var openDownloadsFolder: () -> Void = {}
    var copyDiagnostics: () -> Void = {}
    var setBrightness: (Float) -> Void = { _ in }
    var setQuality: (QualityPreset) -> Void = { _ in }
    var resetDecodeLimits: () -> Void = {}
    var setInput: (Bool) -> Void = { _ in }
    var setOpenAtLogin: (Bool) -> Void = { _ in }
    var setAutoSwitchAudio: (Bool) -> Void = { _ in }
    var setMatchRefresh: (Bool) -> Void = { _ in }
    var setProBitrate: (Bool) -> Void = { _ in }
    var setDisplayP3: (Bool) -> Void = { _ in }
    var setHideIPadControlsButton: (Bool) -> Void = { _ in }
    var setKeepDisplayAwake: (Bool) -> Void = { _ in }
    var setKeepMacAwake: (Bool) -> Void = { _ in }
    var setTransportMode: (TransportMode) -> Void = { _ in }
    var setAndroidAoaApproved: (String, Bool) -> Void = { _, _ in }
    var setLocalCursor: (Bool) -> Void = { _ in }
    var setClipboardSync: (Bool) -> Void = { _ in }
    var setAutoSwitchMicrophone: (Bool) -> Void = { _ in }
    var setBothSpeakers: (Bool) -> Void = { _ in }
    var setBothSpeakersDelayMs: (Double) -> Void = { _ in }
    var setBothSpeakersBalance: (Double) -> Void = { _ in }
    var setBothSpeakersPlacement: (SpeakerPlacement) -> Void = { _ in }
    var playStereoTest: () -> Void = {}
    var allowMicrophone: () -> Void = {}
    var switchOutputToIPad: () -> Void = {}
    var setCamera: (Bool, Bool) -> Void = { _, _ in }
    var installCameraExtension: () -> Void = {}
    var uninstallCameraExtension: () -> Void = {}
    var recheckCameraExtension: () -> Void = {}
    var openDisplaySettings: () -> Void = {}
    var openSoundSettings: () -> Void = {}
    var installAudioDriver: () -> Void = {}
    var uninstallAudioDriver: () -> Void = {}
    var recheckAudioDriver: () -> Void = {}
    var openAccessibility: () -> Void = {}
    var openScreenRecording: () -> Void = {}
    var forgetPaired: () -> Void = {}
    var setPamAllowWiFi: (Bool) -> Void = { _ in }
    var setLocalAuthAutofill: (Bool) -> Void = { _ in }
    var setLocalAuthPassword: () -> Void = {}
    var clearLocalAuthPassword: () -> Void = {}
    var setSSHAgent: (Bool) -> Void = { _ in }
    var copySSHPublicKey: () -> Void = {}
    var copySSHAuthSock: () -> Void = {}
    var recheckTouchIDHealth: () -> Void = {}
    var installTouchID: () -> Void = {}
    var uninstallTouchID: () -> Void = {}
    var openSetupAssistant: () -> Void = {}
    var setUpdateCheck: (Bool) -> Void = { _ in }
    var checkForUpdates: () -> Void = {}
    var installUpdate: () -> Void = {}
    var cancelUpdate: () -> Void = {}
    var openUpdate: () -> Void = {}
    var skipUpdate: () -> Void = {}
    var showLog: () -> Void = {}
    var openSettings: () -> Void = {}
    var openSettingsSection: (SettingsSection) -> Void = { _ in }
    var relaunchHost: () -> Void = {}
    var quit: () -> Void = {}
}

@MainActor
final class PanelModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case display, input, audio, camera, files, security, general
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .display: return "display"
            case .input: return "keyboard"
            case .audio: return "speaker.wave.2"
            case .camera: return "video"
            case .files: return "paperplane"
            case .security: return "touchid"
            case .general: return "gearshape"
            }
        }
        var title: String {
            switch self {
            case .display: return "Display"
            case .input: return "Input"
            case .audio: return "Audio"
            case .camera: return "Camera"
            case .files: return "Files"
            case .security: return "Touch ID & Security"
            case .general: return "General"
            }
        }
    }

    @Published var snapshot = PanelSnapshot()
    @Published var tab: Tab = .display
    /// Clamps popover height to the active screen's visible frame so `ViewThatFits` switches
    /// to a scrollable region instead of clipping in `Larger` display space or small screens.
    @Published var maxPopoverHeight: CGFloat?
    var actions = PanelActions()
}

struct StatusPanelView: View {
    enum LayoutMode {
        case popover
        case window
    }

    @ObservedObject var model: PanelModel
    var layout: LayoutMode = .popover
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredTab: PanelModel.Tab?
    @FocusState private var focusedTab: PanelModel.Tab?
    @State private var showLocalAuthDetails = false
    @State private var copiedSSHKey = false
    @State private var copiedSSHSock = false
    @State private var copiedDiagnostics = false

    private var s: PanelSnapshot { model.snapshot }

    var body: some View {
        quickPopover
    }

    /// Compact Control-Center-style menu bar panel: only the essential daily controls.
    /// Full configuration lives in the native macOS Settings window (`SettingsWindow.swift`).
    private var quickPopover: some View {
        VStack(spacing: 8) {
            header

            if s.looksLike != nil || s.quality != nil || s.brightness != nil {
                Card {
                    if let looksLike = s.looksLike {
                        InfoLine(symbol: "rectangle.on.rectangle", title: "Looks like \(looksLike)", detail: s.pixels)
                        NativeSegmented(
                            segments: VirtualDisplayController.Space.allCases.map { .title($0.title) },
                            selection: Binding(
                                get: { s.displaySpace.flatMap { VirtualDisplayController.Space.allCases.firstIndex(of: $0) } ?? -1 },
                                set: { index in
                                    let spaces = VirtualDisplayController.Space.allCases
                                    guard spaces.indices.contains(index) else { return }
                                    model.actions.setDisplaySpace(spaces[index])
                                }),
                            controlSize: .regular, fontSize: 11, isEnabled: s.canChangeDisplaySpace
                        )
                        .frame(maxWidth: .infinity)
                    }
                    if let quality = s.quality {
                        if s.looksLike != nil { CardDivider() }
                        HStack {
                            Text("Quality").font(.system(size: 11, weight: .semibold))
                            Spacer()
                            if let enc = s.encoding {
                                Text(enc).font(.system(size: 10.5)).foregroundStyle(Color.caption)
                            }
                        }
                        NativeSegmented(
                            segments: QualityPreset.allCases.map { .title($0.shortTitle) },
                            selection: Binding(
                                get: { QualityPreset.allCases.firstIndex(of: quality) ?? 0 },
                                set: { index in
                                    guard QualityPreset.allCases.indices.contains(index) else { return }
                                    model.actions.setQuality(QualityPreset.allCases[index])
                                }),
                            controlSize: .regular, fontSize: 11, isEnabled: true
                        )
                        .frame(maxWidth: .infinity)
                    }
                    if let brightness = s.brightness {
                        if s.looksLike != nil || s.quality != nil { CardDivider() }
                        HStack(spacing: 8) {
                            Image(systemName: "sun.max.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.caption)
                            NativeSlider(
                                value: Binding(
                                    get: { Double(brightness) },
                                    set: { model.snapshot.brightness = Float($0); model.actions.setBrightness(Float($0)) })
                            )
                            .accessibilityLabel("iPad brightness")
                            Text("\(Int((brightness * 100).rounded()))%")
                                .font(.system(size: 11)).foregroundStyle(Color.caption).monospacedDigit()
                                .frame(width: 32, alignment: .trailing)
                        }
                    }
                }
            }

            Card {
                if !s.accessibility {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.point.up.left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Touch, Pencil & Keyboard")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Needs Accessibility permission")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.caption)
                        }
                        Spacer()
                        Button("Allow…", action: model.actions.openAccessibility)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                    }
                } else {
                    ToggleLine(
                        title: "Touch, Pencil & Keyboard",
                        detail: "Control Mac from the iPad screen",
                        isOn: Binding(get: { s.inputEnabled },
                                      set: { model.snapshot.inputEnabled = $0; model.actions.setInput($0) })
                    )
                }
                CardDivider()
                if audioNeedsAttention {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Audio needs setup")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("3 quick steps in Audio Settings")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.caption)
                        }
                        Spacer()
                        Button("Fix…") { model.actions.openSettingsSection(.audio) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                    }
                } else if s.audioDriver.status == .notInstalled {
                    HStack(spacing: 8) {
                        Image(systemName: "hifispeaker.2")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.caption)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("iPad Audio")
                                .font(.system(size: 11.5, weight: .medium))
                            Text("Optional · Set up in Audio Settings")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.caption)
                        }
                        Spacer()
                        Button("Set Up…") { model.actions.openSettingsSection(.audio) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                } else {
                    ToggleLine(
                        title: "Play on Mac speakers too",
                        detail: s.speaker ? "Both Mac & iPad speakers together" : "Turn on Mac Sound on iPad first",
                        isOn: Binding(get: { s.bothSpeakers },
                                      set: { model.snapshot.bothSpeakers = $0; model.actions.setBothSpeakers($0) })
                    )
                }
                CardDivider()
                if s.cameraAvailability == .notInstalled {
                    HStack(spacing: 8) {
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.caption)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("WiredDisplay Camera")
                                .font(.system(size: 11.5, weight: .medium))
                            Text("Optional · Install in Camera Settings")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.caption)
                        }
                        Spacer()
                        Button("Set Up…") { model.actions.openSettingsSection(.camera) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                } else {
                    ToggleLine(
                        title: "Use iPad as Mac Camera",
                        detail: !s.cameraConnected
                            ? "Connect an iPad to use webcam"
                            : (s.cameraEnabled && s.cameraFPS > 0
                                ? "Streaming at \(s.cameraFPS) fps"
                                : "Use iPad webcam in Zoom, Meet, or FaceTime"),
                        isOn: Binding(get: { s.cameraEnabled },
                                      set: { model.snapshot.cameraEnabled = $0; model.actions.setCamera($0, s.cameraCenterStage) })
                    )
                    .disabled(!s.cameraConnected)
                    .opacity(s.cameraConnected ? 1 : 0.55)
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 5) {
                    Text("Connection").font(.system(size: 11, weight: .semibold))
                    NativeSegmented(
                        segments: TransportMode.allCases.map { mode in
                            switch mode {
                            case .usbOnly: return .title("USB-C")
                            case .automatic: return .title("Auto")
                            case .wifiOnly: return .title("Wi-Fi")
                            }
                        },
                        selection: Binding(
                            get: { TransportMode.allCases.firstIndex(of: s.transportMode) ?? 0 },
                            set: { index in
                                guard TransportMode.allCases.indices.contains(index) else { return }
                                let next = TransportMode.allCases[index]
                                model.snapshot.transportMode = next
                                model.actions.setTransportMode(next)
                            }),
                        controlSize: .regular, fontSize: 11, isEnabled: true
                    )
                    .frame(maxWidth: .infinity)
                }
            }

            footer
        }
        .padding(10)
        .frame(width: 320)
        .frame(maxHeight: model.maxPopoverHeight)
    }

    // MARK: Full Settings Window (native macOS NavigationSplitView + Liquid Glass sidebar)

    private var settingsWindowBody: some View {
        NavigationSplitView {
            List(selection: Binding<PanelModel.Tab?>(
                get: { model.tab },
                set: { if let next = $0 { model.tab = next } }
            )) {
                Section {
                    HStack(spacing: 10) {
                        Image(nsImage: headerAppIcon(for: s.connectionVisual))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("WiredDisplay")
                                .font(.system(size: 13, weight: .semibold))
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(s.stateColor)
                                    .frame(width: 6.5, height: 6.5)
                                Text(s.stateText)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowSeparator(.hidden)
                }

                Section("Settings") {
                    ForEach(PanelModel.Tab.allCases, id: \.self) { tab in
                        HStack(spacing: 8) {
                            Label(tab.title, systemImage: tab.symbol)
                            Spacer()
                            if let badgeColor = sidebarBadgeColor(for: tab) {
                                Circle()
                                    .fill(badgeColor)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        .tag(tab)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 224, max: 260)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(Self.windowSubtitle(for: model.tab))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    content
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .navigationTitle(model.tab.title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if let battery = s.iPadBatteryLevel {
                        HStack(spacing: 4) {
                            Image(systemName: Self.batterySymbol(level: battery, charging: s.iPadBatteryCharging))
                                .foregroundStyle(Self.batteryColor(level: battery, charging: s.iPadBatteryCharging))
                            Text("\(battery)%")
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                            if s.liveFPS > 0 {
                                Text("· \(Int(s.liveFPS.rounded())) fps")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                    Button(action: model.actions.openSetupAssistant) {
                        Label("Setup Assistant", systemImage: "wand.and.stars")
                    }
                    .help("Open Setup Assistant")
                    Button(action: model.actions.showLog) {
                        Label("Show Log", systemImage: "doc.text.magnifyingglass")
                    }
                    .help("Open Host Log")
                }
            }
        }
        .frame(minWidth: 720, minHeight: 500)
    }

    private func sidebarBadgeColor(for tab: PanelModel.Tab) -> Color? {
        switch tab {
        case .audio: return audioNeedsSetup ? .orange : (s.speaker ? .green : nil)
        case .display: return s.connectionVisual == .connected ? .green : nil
        case .input: return s.inputEnabled ? .green : nil
        case .camera: return s.cameraEnabled ? .green : nil
        case .security:
            switch s.touchID.status {
            case .installed: return .green
            case .partial, .keyChanged: return .orange
            case .notInstalled: return nil
            }
        default: return nil
        }
    }

    private static func windowSubtitle(for tab: PanelModel.Tab) -> String {
        switch tab {
        case .display: return "Resolution, quality preset, Pro bitrate, Display P3, and brightness."
        case .input: return "Touch, Apple Pencil, keyboard, local cursor, and shared clipboard."
        case .audio: return "Mac sound on iPad, Dual-Speaker acoustic stage, and audio driver."
        case .camera: return "Use your iPad camera as a macOS virtual webcam."
        case .files: return "Send files quickly between your Mac and iPad."
        case .security: return "Approve sudo, Lock Screen, admin dialogs, and SSH with iPad Touch ID / Face ID."
        case .general: return "Connection mode, paired devices, startup, sleep prevention, and updates."
        }
    }

    // MARK: header and tabs

    private static var cachedHeaderIcons: [String: NSImage] = [:]

    private func headerAppIcon(for visual: PanelSnapshot.ConnectionVisualState) -> NSImage {
        let resourceName: String
        switch visual {
        case .connected: resourceName = "StatusIcon-Connected"
        case .waiting: resourceName = "StatusIcon-Waiting"
        case .disconnected: resourceName = "StatusIcon-NoConnection"
        }
        if let cached = Self.cachedHeaderIcons[resourceName] {
            return cached
        }
        if let url = Bundle.main.url(forResource: resourceName, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            Self.cachedHeaderIcons[resourceName] = img
            return img
        }
        return NSApp?.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }

    private static func batterySymbol(level: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case ..<15: return "battery.0percent"
        case ..<35: return "battery.25percent"
        case ..<65: return "battery.50percent"
        case ..<90: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private static func batteryColor(level: Int, charging: Bool) -> Color {
        if charging { return .green }
        if level <= 20 { return .orange }
        return .primary.opacity(0.8)
    }

    private func diagnosticMetric(label: String, value: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Color.caption)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Color.caption)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: headerAppIcon(for: s.connectionVisual))
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: s.connectionVisual)
            VStack(alignment: .leading, spacing: 2) {
                Text("WiredDisplay").font(.system(size: 13.5, weight: .semibold))
                HStack(spacing: 6) {
                    Circle().fill(s.stateColor).frame(width: 7, height: 7)
                    Text(s.stateText)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.caption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                }
                if let connectedFor = s.connectedFor {
                    Text(connectedFor).font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if !s.otherIPads.isEmpty {
                    Text("Also: " + s.otherIPads.joined(separator: ", ") + " · settings apply to all")
                        .font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let level = s.iPadBatteryLevel {
                HStack(spacing: 4) {
                    Image(systemName: Self.batterySymbol(level: level, charging: s.iPadBatteryCharging))
                        .font(.system(size: 13))
                        .foregroundStyle(Self.batteryColor(level: level, charging: s.iPadBatteryCharging))
                    Text("\(level)%")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.caption)
                }
                .help(s.iPadBatteryCharging ? "iPad battery \(level)% (Charging)" : "iPad battery \(level)%")
                .accessibilityLabel(s.iPadBatteryCharging ? "iPad battery \(level) percent, charging" : "iPad battery \(level) percent")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .modifier(HeaderStatusGlass(visual: s.connectionVisual))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: s.connectionVisual)
    }

    /// 6-tab utility panel bar: 48 x 30 pt targets with hover feedback, keyboard focus ring,
    /// and a crisp semantic selection plate (avoiding nested glass-on-glass).
    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(PanelModel.Tab.allCases) { tab in
                let selected = model.tab == tab
                let hovered = hoveredTab == tab
                let focused = focusedTab == tab
                Button { model.tab = tab } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color.primary.opacity(selected ? 1 : (hovered ? 0.9 : 0.7)))
                        .frame(width: 40, height: 30)
                        .background {
                            if selected {
                                GlassPlate()
                            } else if hovered {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            }
                        }
                        .overlay {
                            if focused {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .focused($focusedTab, equals: tab)
                .onHover { isOver in
                    hoveredTab = isOver ? tab : (hoveredTab == tab ? nil : hoveredTab)
                }
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .transaction { $0.animation = nil }
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .display: displayTab
        case .input: inputTab
        case .audio: audioTab
        case .camera: cameraTab
        case .files: filesTab
        case .security: securityTab
        case .general: generalTab
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            FooterButton(title: "Settings…", symbol: "gearshape", action: model.actions.openSettings)
            FooterButton(title: "Quit", symbol: "power", action: model.actions.quit)
        }
    }

    // MARK: tabs

    private var displayTab: some View {
        VStack(spacing: 8) {
            Card {
                if let looksLike = s.looksLike {
                    InfoLine(symbol: "rectangle.on.rectangle", title: "Looks like \(looksLike)", detail: s.pixels)
                    NativeSegmented(
                        segments: VirtualDisplayController.Space.allCases.map { .title($0.title) },
                        selection: Binding(
                            get: { s.displaySpace.flatMap { VirtualDisplayController.Space.allCases.firstIndex(of: $0) } ?? -1 },
                            set: { index in
                                let spaces = VirtualDisplayController.Space.allCases
                                guard spaces.indices.contains(index) else { return }
                                model.actions.setDisplaySpace(spaces[index])
                            }),
                        controlSize: .regular, fontSize: 11, isEnabled: s.canChangeDisplaySpace
                    )
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Display space")
                    if s.displaySpaceError {
                        Text("Couldn’t change display space.").font(.system(size: 11)).foregroundStyle(Color.caption)
                    }
                    if s.isExtendedDisplay {
                        CardDivider()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Position relative to main display")
                                .font(.system(size: 11, weight: .semibold))
                            NativeSegmented(
                                segments: DisplayPosition.allCases.map { .title($0.title) },
                                selection: Binding(
                                    get: { s.displayPosition.flatMap { DisplayPosition.allCases.firstIndex(of: $0) } ?? -1 },
                                    set: { index in
                                        let positions = DisplayPosition.allCases
                                        guard positions.indices.contains(index) else { return }
                                        model.snapshot.displayPosition = positions[index]
                                        model.actions.setDisplayPosition(positions[index])
                                    }),
                                controlSize: .regular, fontSize: 11, isEnabled: true
                            )
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Display position")
                        }
                    }
                    if let encoding = s.encoding {
                        CardDivider()
                        HStack(alignment: .center, spacing: 8) {
                            let detailText = [s.liveTelemetry, s.limitNote].compactMap { $0 }.joined(separator: " · ")
                            InfoLine(symbol: "film", title: encoding, detail: detailText.isEmpty ? nil : detailText)
                            if s.canResetDecodeLimits {
                                Spacer(minLength: 4)
                                Button("Reset") {
                                    model.actions.resetDecodeLimits()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                } else {
                    InfoLine(symbol: "display.trianglebadge.exclamationmark", title: "No iPad display",
                             detail: "Open WiredDisplay on the iPad and connect the cable")
                }
                CardDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Brightness").font(.system(size: 11, weight: .semibold))
                    HStack(spacing: 10) {
                        Image(systemName: "sun.min").foregroundStyle(.secondary)
                        NativeSlider(value: Binding(get: { Double(s.brightness ?? 0.5) },
                                                    set: { model.snapshot.brightness = Float($0); model.actions.setBrightness(Float($0)) }),
                                     isEnabled: s.brightness != nil)
                            .frame(height: NativeSlider.sliderHeight + 2 * NativeSlider.overflow)
                            .padding(.horizontal, -NativeSlider.overflow)
                            .frame(height: NativeSlider.sliderHeight)
                        Image(systemName: "sun.max").foregroundStyle(.secondary)
                    }
                    Text(s.brightness == nil ? "Available while an iPad is connected"
                         : "Real iPad backlight · the brightness keys work too")
                        .font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Card {
                Text("Quality").font(.system(size: 11, weight: .semibold))
                NativeSegmented(segments: QualityPreset.allCases.map { .titled($0.shortTitle, symbol: $0.symbol) },
                                selection: Binding(get: { s.quality.flatMap { QualityPreset.allCases.firstIndex(of: $0) } ?? -1 },
                                                   set: { index in
                                                       guard QualityPreset.allCases.indices.contains(index) else { return }
                                                       let preset = QualityPreset.allCases[index]
                                                       model.snapshot.quality = preset
                                                       model.actions.setQuality(preset)
                                                   }),
                                controlSize: .regular, fontSize: 11)
                    .frame(maxWidth: .infinity)
                if let quality = s.quality {
                    Text("\(quality.formatTitle) · \(quality.detail)").font(.system(size: 10.5)).foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if s.qualityLimitedByWiFi {
                    Label("Over Wi-Fi, the stream uses 4:2:0 to keep motion smooth. Your choice applies again over USB-C.",
                          systemImage: "wifi")
                        .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Card {
                ToggleLine(title: "Match the iPad's refresh rate",
                           detail: s.matchRefresh ? "Follows the iPad's refresh rate, up to its maximum"
                               : "Always 60 Hz (less work for the Mac)",
                           isOn: Binding(get: { s.matchRefresh },
                                         set: { model.snapshot.matchRefresh = $0; model.actions.setMatchRefresh($0) }))
                CardDivider()
                ToggleLine(title: "Draw the cursor on the iPad",
                           detail: s.localCursor ? "The pointer moves at once instead of waiting for the video"
                               : "The cursor is part of the video (as before)",
                           isOn: Binding(get: { s.localCursor },
                                         set: { model.snapshot.localCursor = $0; model.actions.setLocalCursor($0) }))
                CardDivider()
                ToggleLine(title: "Pro bitrate (200 Mb/s)",
                           detail: s.proBitrate
                               ? (s.usbSuperSpeed ? "Active at 200 Mb/s over USB 3 / Thunderbolt"
                                  : "Waiting for USB 3 / Thunderbolt (≥ 5 Gb/s)")
                               : "Higher ceiling for video, color work, and fast motion on USB 3 / Thunderbolt",
                           isOn: Binding(get: { s.proBitrate },
                                         set: { model.snapshot.proBitrate = $0; model.actions.setProBitrate($0) }))
                CardDivider()
                ToggleLine(title: "Wide Color (Display P3)",
                           detail: s.displayP3
                               ? "Streaming in Display P3 wide gamut (matches iPad Air / Pro panels)"
                               : "Standard sRGB color gamut",
                           isOn: Binding(get: { s.displayP3 },
                                         set: { model.snapshot.displayP3 = $0; model.actions.setDisplayP3($0) }))
            }
            if s.looksLike != nil {
                Card {
                    HStack {
                        Label("Live Performance", systemImage: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Button {
                            model.actions.copyDiagnostics()
                            copiedDiagnostics = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedDiagnostics = false
                            }
                        } label: {
                            Label(copiedDiagnostics ? "Copied" : "Copy",
                                  systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    let fpsText = s.liveFPS > 0 ? String(format: "%.1f fps", s.liveFPS) : "--"
                    let encText = s.liveEncodeP50Ms > 0 ? String(format: "%.1f ms", s.liveEncodeP50Ms) : "--"
                    let rttText = s.liveRTTMs.map { String(format: "%.1f ms", $0) } ?? "--"
                    let bitrateText = s.liveBitrateMbps.map { "\($0) Mb/s" } ?? "--"
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .leading), count: 3)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        diagnosticMetric(label: "Transport", value: s.transportLabel ?? "--", subtitle: s.transportDetail)
                        diagnosticMetric(label: "FPS", value: fpsText)
                        diagnosticMetric(label: "Encode", value: encText)
                        diagnosticMetric(label: "RTT", value: rttText)
                        diagnosticMetric(label: "Drops", value: "\(s.videoDropped)")
                        diagnosticMetric(label: "Bitrate", value: bitrateText)
                    }
                }
            }
            LinkRow(title: "Display Settings…", symbol: "arrow.up.forward.app", action: model.actions.openDisplaySettings)
        }
    }

    private var filesTab: some View {
        let connected = s.connectionVisual == .connected
        return VStack(spacing: 8) {
            Card {
                Text("Send to iPad").font(.system(size: 11, weight: .semibold))
                Button {
                    model.actions.sendFileToiPad()
                } label: {
                    Label("Send File to iPad…", systemImage: "paperplane.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!connected)
                if let progress = s.fileTransferProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(s.fileTransferStatus ?? "Transferring…")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.caption)
                                .lineLimit(1)
                            Spacer()
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(Color.caption)
                        }
                        ProgressView(value: progress, total: 1.0)
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                } else if let status = s.fileTransferStatus {
                    let isSuccess = status.hasPrefix("Sent ") || status.hasPrefix("Saved ")
                    Label {
                        Text(status)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: isSuccess ? "checkmark.circle.fill" : "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(isSuccess ? Color.green : Color.secondary)
                    }
                } else {
                    Text(connected
                         ? "Send any file up to 100 MB directly over the encrypted link."
                         : "Connect an iPad to send and receive files.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Card {
                Text("Received from iPad").font(.system(size: 11, weight: .semibold))
                if let url = s.lastReceivedFileURL {
                    HStack(spacing: 8) {
                        InfoLine(symbol: "doc.fill", title: url.lastPathComponent,
                                 detail: "Saved in Downloads/WiredDisplay")
                        Spacer(minLength: 4)
                        Button("Reveal") {
                            model.actions.revealReceivedFile(url)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    InfoLine(symbol: "tray", title: "No files received yet",
                             detail: "Files and photos sent from your iPad save to ~/Downloads/WiredDisplay")
                }
            }
            LinkRow(title: "Open Downloads/WiredDisplay…", symbol: "folder", action: model.actions.openDownloadsFolder)
        }
    }

    private var inputTab: some View {
        VStack(spacing: 8) {
            Card {
                ToggleLine(title: "Allow Input from iPad", detail: "Touch, Magic Keyboard and trackpad",
                           isOn: Binding(get: { s.inputEnabled },
                                         set: { model.snapshot.inputEnabled = $0; model.actions.setInput($0) }))
                if !s.accessibility {
                    CardDivider()
                    WarningLine(text: "Accessibility permission is needed for input.",
                                button: "Grant…", action: model.actions.openAccessibility)
                }
                CardDivider()
                ToggleLine(title: "Shared Clipboard",
                           detail: "Sync plain text between Mac and iPad over WiredDisplay (skips password managers)",
                           isOn: Binding(get: { s.clipboardSyncEnabled },
                                         set: { model.snapshot.clipboardSyncEnabled = $0; model.actions.setClipboardSync($0) }))
            }
            Card {
                Text("Shortcuts on the iPad keyboard").font(.system(size: 11, weight: .semibold))
                ShortcutLine(keys: "⌃ Tab", mac: "⌘ Tab", what: "Switch apps")
                ShortcutLine(keys: "⌃ Space", mac: "⌘ Space", what: "Spotlight")
                ShortcutLine(keys: "⌃ H", mac: "⌘ H", what: "Hide app")
                ShortcutLine(keys: "⌃ ⌥ D", mac: "⌘ ⌥ D", what: "Show / hide Dock")
                ShortcutLine(keys: "⌃ ⌥ ⎋", mac: "⌘ ⌥ ⎋", what: "Force Quit")
                ShortcutLine(keys: "⌃ ⇧ 3 / 4 / 5", mac: "⌘ ⇧ 3 / 4 / 5", what: "Screenshot")
                ShortcutLine(keys: "⌃ ↑  ⌃ ← →", mac: nil, what: "Mission Control · Spaces")
                Text("Pinch and rotate work on the touch screen and the trackpad.")
                    .font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var audioNeedsSetup: Bool {
        s.audioDriver.status != .installed || !s.microphonePermission || (s.speaker && !s.macOutputIsIPad)
    }

    private var audioNeedsAttention: Bool {
        switch s.audioDriver.status {
        case .notLoaded, .outdated:
            return true
        case .installed:
            return !s.microphonePermission || (s.speaker && !s.macOutputIsIPad)
        case .notInstalled:
            return s.speaker
        }
    }

    private func audioStepRow(step: Int, done: Bool, title: String, detail: String,
                              button: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(step).circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(done ? Color.green : Color.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(done ? .secondary : .primary)
                if !done {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    if let button, let action {
                        Button(button, action: action)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .padding(.top, 3)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var audioTab: some View {
        VStack(spacing: 8) {
            if audioNeedsSetup {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Quick Audio Setup (3 steps)")
                            .font(.system(size: 11.5, weight: .semibold))
                        audioStepRow(
                            step: 1,
                            done: s.audioDriver.status == .installed,
                            title: s.audioDriver.status == .installed ? "Audio driver installed" : "Install the Audio Driver",
                            detail: s.audioDriver.status == .notLoaded
                                ? "Driver isn’t active yet. Click Repair to clear macOS quarantine and reload Core Audio."
                                : "Adds “iPad Speaker” and “iPad Microphone” to macOS.",
                            button: s.audioDriver.status == .notLoaded ? "Repair Driver…" : "Install Driver…",
                            action: model.actions.installAudioDriver
                        )
                        CardDivider()
                        audioStepRow(
                            step: 2,
                            done: s.microphonePermission,
                            title: s.microphonePermission ? "Microphone permission allowed" : "Allow Microphone Access",
                            detail: "Required by macOS so Mac audio doesn’t arrive as silence (re-enable after app updates).",
                            button: "Allow Microphone…",
                            action: model.actions.allowMicrophone
                        )
                        CardDivider()
                        audioStepRow(
                            step: 3,
                            done: s.speaker && s.macOutputIsIPad,
                            title: (s.speaker && s.macOutputIsIPad)
                                ? "Playing Mac sound on iPad"
                                : (s.speaker ? "Switch Mac output to “iPad Speaker”" : "Turn on “Mac Sound on iPad” on your iPad"),
                            detail: s.speaker
                                ? "One click routes all Mac sound straight to your iPad."
                                : "On your iPad, tap Controls › Audio › turn on Mac Sound on iPad.",
                            button: s.speaker ? "Switch to iPad Speaker" : nil,
                            action: s.speaker ? model.actions.switchOutputToIPad : nil
                        )
                    }
                }
            }
            Card {
                StatusLine(symbol: s.speaker ? "speaker.wave.2.fill" : "speaker.slash", title: "Mac sound on iPad",
                           detail: "Output device “iPad Speaker”", on: s.speaker)
                CardDivider()
                StatusLine(symbol: s.microphone ? "mic.fill" : "mic.slash", title: "iPad microphone",
                           detail: "Input device “iPad Microphone”", on: s.microphone)
                Text("Turn these on or off in the WiredDisplay app on the iPad (Controls › Audio).")
                    .font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Card {
                ToggleLine(title: "Play on Mac speakers too",
                           detail: s.microphone
                               ? "Paused while the iPad microphone is on to avoid echo"
                               : "Plays Mac sound on both the Mac and the iPad together",
                           isOn: Binding(get: { s.bothSpeakers },
                                         set: { model.snapshot.bothSpeakers = $0; model.actions.setBothSpeakers($0) }))
                if s.bothSpeakers {
                    CardDivider()
                    AcousticPlacementMap(
                        placement: Binding(
                            get: { s.bothSpeakersPlacement },
                            set: { next in
                                model.snapshot.bothSpeakersPlacement = next
                                model.actions.setBothSpeakersPlacement(next)
                            }),
                        canTest: s.speaker,
                        onPlayTest: { model.actions.playStereoTest() }
                    )
                    CardDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("Sync delay").font(.system(size: 11, weight: .semibold))
                            Spacer()
                            Button("USB 45") {
                                let ms = AcousticStageDSP.recommendedSyncDelayMs(isWiFi: false)
                                model.snapshot.bothSpeakersDelayMs = ms
                                model.actions.setBothSpeakersDelayMs(ms)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Button("Wi-Fi 65") {
                                let ms = AcousticStageDSP.recommendedSyncDelayMs(isWiFi: true)
                                model.snapshot.bothSpeakersDelayMs = ms
                                model.actions.setBothSpeakersDelayMs(ms)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Text("\(Int(s.bothSpeakersDelayMs.rounded())) ms")
                                .font(.system(size: 11)).foregroundStyle(Color.caption).monospacedDigit()
                                .frame(minWidth: 36, alignment: .trailing)
                        }
                        NativeSlider(
                            value: Binding(
                                get: { s.bothSpeakersDelayMs / HostController.maxBothSpeakersDelayMs },
                                set: {
                                    let ms = ($0 * HostController.maxBothSpeakersDelayMs).rounded()
                                    model.snapshot.bothSpeakersDelayMs = ms
                                    model.actions.setBothSpeakersDelayMs(ms)
                                }),
                            isEnabled: true)
                            .frame(height: NativeSlider.sliderHeight + 2 * NativeSlider.overflow)
                            .padding(.horizontal, -NativeSlider.overflow)
                            .frame(height: NativeSlider.sliderHeight)
                        Text("Adjust if you hear an echo between the Mac and the iPad.")
                            .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    CardDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Mac speaker level").font(.system(size: 11, weight: .semibold))
                            Spacer()
                            Text("\(Int((s.bothSpeakersBalance * 100).rounded()))%")
                                .font(.system(size: 11)).foregroundStyle(Color.caption).monospacedDigit()
                        }
                        NativeSlider(
                            value: Binding(
                                get: { s.bothSpeakersBalance / HostController.maxBothSpeakersBalance },
                                set: {
                                    let bal = ($0 * HostController.maxBothSpeakersBalance * 20).rounded() / 20
                                    model.snapshot.bothSpeakersBalance = bal
                                    model.actions.setBothSpeakersBalance(bal)
                                }),
                            isEnabled: true)
                            .frame(height: NativeSlider.sliderHeight + 2 * NativeSlider.overflow)
                            .padding(.horizontal, -NativeSlider.overflow)
                            .frame(height: NativeSlider.sliderHeight)
                        Text(s.bothSpeakersBalance > 1.0 ? "Above 100 % the Mac speaker is boosted; very loud sound can distort." : "Balance the Mac speaker against the iPad speaker.")
                            .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Card {
                ToggleLine(title: "Switch to headphones automatically",
                           detail: "AirPods, Bluetooth, USB-C earphones: sound moves to them, and back to the iPad when they disconnect",
                           isOn: Binding(get: { s.autoSwitchAudio },
                                         set: { model.snapshot.autoSwitchAudio = $0; model.actions.setAutoSwitchAudio($0) }))
                if s.autoSwitchAudio {
                    CardDivider()
                    ToggleLine(title: "Use their microphone too",
                               detail: s.autoSwitchMicrophone
                                   ? "Off keeps the iPad microphone, and AirPods keep full sound quality"
                                   : "Output only: the microphone stays on the iPad",
                               isOn: Binding(get: { s.autoSwitchMicrophone },
                                             set: { model.snapshot.autoSwitchMicrophone = $0; model.actions.setAutoSwitchMicrophone($0) }))
                }
            }
            Card {
                Text("Audio driver").font(.system(size: 11, weight: .semibold))
                StatusLine(symbol: s.audioDriver.status == .installed ? "hifispeaker.2.fill" : "hifispeaker.2",
                           title: Self.audioDriverTitle(s.audioDriver.status),
                           detail: "Adds “iPad Speaker” and “iPad Microphone” to macOS Sound settings",
                           on: s.audioDriver.status == .installed,
                           badge: Self.audioDriverBadge(s.audioDriver.status))
                if let note = Self.audioDriverNote(s.audioDriver.status) {
                    Label {
                        Text(note).foregroundStyle(Color.caption)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    switch s.audioDriver.status {
                    case .notInstalled:
                        Button("Install Audio Driver…", action: model.actions.installAudioDriver)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    case .notLoaded, .outdated:
                        Button(s.audioDriver.status == .outdated ? "Update…" : "Install / Repair…",
                               action: model.actions.installAudioDriver)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button("Uninstall…", role: .destructive, action: model.actions.uninstallAudioDriver)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("Re-check", action: model.actions.recheckAudioDriver)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    case .installed:
                        Button("Uninstall…", role: .destructive, action: model.actions.uninstallAudioDriver)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("Re-check", action: model.actions.recheckAudioDriver)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                Text("Install and Uninstall open Terminal and ask for your Mac password once. Mac sound stops for a second while Core Audio restarts.")
                    .font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LinkRow(title: "Sound Settings…", symbol: "arrow.up.forward.app", action: model.actions.openSoundSettings)
        }
    }

    private var cameraTab: some View {
        VStack(spacing: 8) {
            Card {
                switch s.cameraAvailability {
                case .ready(let deviceName):
                    ToggleLine(
                        title: "Use iPad as Mac webcam",
                        detail: s.cameraEnabled
                            ? (s.cameraFPS > 0
                                ? "Live · \(deviceName) (\(s.cameraFPS) fps)"
                                : "Starting · pick “\(deviceName)” in your video app")
                            : (s.cameraConnected
                                ? "Streams the iPad front camera (1080p) to this Mac"
                                : "Connect an iPad to enable the camera"),
                        isOn: Binding(
                            get: { s.cameraEnabled },
                            set: { on in
                                model.snapshot.cameraEnabled = on
                                model.actions.setCamera(on, s.cameraCenterStage)
                            }
                        )
                    )
                    .disabled(!s.cameraConnected && !s.cameraEnabled)
                    if s.cameraEnabled {
                        CardDivider()
                        ToggleLine(
                            title: "Center Stage",
                            detail: "Keeps you centered in the frame as you move",
                            isOn: Binding(
                                get: { s.cameraCenterStage },
                                set: { cs in
                                    model.snapshot.cameraCenterStage = cs
                                    model.actions.setCamera(s.cameraEnabled, cs)
                                }
                            )
                        )
                    }
                    if let err = s.cameraError, !err.isEmpty {
                        CardDivider()
                        // Orange text is 1.76:1 on the light panel; orange stays on the icon only (audit 2026-11-29 #2).
                        Label {
                            Text(err).foregroundStyle(Color.caption)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                case .notInstalled:
                    StatusLine(symbol: "video.slash", title: "WiredDisplay Camera not installed",
                               detail: s.cameraExtensionStatus ?? "Install the native macOS Camera Extension to use your iPad as a webcam.", on: false)
                    Button("Install Camera Extension", action: model.actions.installCameraExtension)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!s.cameraExtensionBundled)
                }
            }
            Card {
                Text("How to use in video calls").font(.system(size: 11, weight: .semibold))
                Text("Pick “WiredDisplay Camera” as the camera in Zoom, Google Meet, FaceTime, or any other Mac video app.")
                    .font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func touchIDTitle(_ status: TouchIDSetup.Status) -> String {
        switch status {
        case .notInstalled: return "Not installed"
        case .partial(let missing): return "Missing: " + missing.map(\.rawValue).joined(separator: ", ")
        case .keyChanged: return "The iPad's key changed: install again"
        case .installed: return "Installed"
        }
    }

    static func audioDriverTitle(_ status: AudioDriverSetup.Status) -> String {
        switch status {
        case .notInstalled: return "Not installed"
        case .notLoaded: return "Installed, not active yet"
        case .outdated: return "Update available"
        case .installed: return "Installed"
        }
    }

    static func audioDriverBadge(_ status: AudioDriverSetup.Status) -> String {
        switch status {
        case .notInstalled: return "Off"
        case .notLoaded: return "Inactive"
        case .outdated: return "Update"
        case .installed: return "Active"
        }
    }

    static func audioDriverNote(_ status: AudioDriverSetup.Status) -> String? {
        switch status {
        case .notLoaded: return "macOS has not loaded the driver. Install / Repair restarts Core Audio, or restart the Mac."
        case .outdated: return "The installed driver is not the one that comes with this app. Update to install this app's version."
        case .notInstalled, .installed: return nil
        }
    }

    private var securityTab: some View {
        VStack(spacing: 8) {
            Card {
                Text("sudo, Lock Screen & Admin Dialogs").font(.system(size: 11, weight: .semibold))
                StatusLine(symbol: s.touchID.status == .installed ? "touchid" : "lock.shield",
                           title: Self.touchIDTitle(s.touchID.status),
                           detail: s.pamEnrolledKeyFingerprint.map {
                               "iPad key \($0) · \(s.pamAllowWiFi ? "USB-C + Wi-Fi" : "USB-C only")"
                           } ?? "Uses your iPad's Secure Enclave only (never stores your Mac password)",
                           on: s.touchID.status == .installed)
                if case .keyChanged = s.touchID.status {
                    Label {
                        Text("Your iPad has a new biometric key (from reinstalling or re-enrolling). Re-install to activate the new key.")
                            .foregroundStyle(Color.caption)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                } else if case .partial(let missing) = s.touchID.status {
                    Label {
                        Text(missing.contains(.sudoConfig) || missing.contains(.screensaverRule)
                             ? "A macOS update or partial uninstall reset your Touch ID configuration. Re-install to repair, or uninstall to remove completely."
                             : "Touch ID setup is incomplete. Install to finish setup, or uninstall to clean up.")
                            .foregroundStyle(Color.caption)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    switch s.touchID.status {
                    case .notInstalled:
                        Button("Install Touch ID…", action: model.actions.installTouchID)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    case .partial, .keyChanged:
                        Button("Install / Repair…", action: model.actions.installTouchID)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button("Uninstall…", role: .destructive, action: model.actions.uninstallTouchID)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("Re-check", action: model.actions.recheckTouchIDHealth)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    case .installed:
                        Button("Uninstall…", role: .destructive, action: model.actions.uninstallTouchID)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("Re-check", action: model.actions.recheckTouchIDHealth)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                if s.adminTouchIDPaused {
                    Label {
                        Text("Admin dialogs asked again and again: Touch ID paused for 30 s. Your Mac password still works.")
                            .foregroundStyle(Color.caption)
                    } icon: {
                        Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                    }
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                }
                CardDivider()
                ToggleLine(title: "Allow Over Encrypted Wi-Fi",
                           detail: s.pamAllowWiFi
                               ? "Approvals work over USB-C and encrypted local Wi-Fi"
                               : "USB-C cable required for sudo, Lock Screen and admin approval",
                           isOn: Binding(get: { s.pamAllowWiFi },
                                         set: { model.snapshot.pamAllowWiFi = $0; model.actions.setPamAllowWiFi($0) }))
            }
            Card {
                Text("Privacy, Settings & Passwords (Opt-In)").font(.system(size: 11, weight: .semibold))
                ToggleLine(
                    title: "Auto-Fill Apple Password Sheets",
                    detail: Self.localAuthDetail(s.localAuthAutofillStatus),
                    isOn: Binding(
                        get: { s.localAuthAutofillEnabled },
                        set: { model.snapshot.localAuthAutofillEnabled = $0; model.actions.setLocalAuthAutofill($0) }
                    )
                )
                if s.localAuthAutofillEnabled {
                    if s.localAuthAutofillStatus == .passwordExpired {
                        Label {
                            Text("Your Mac login password changed. Autofill is paused until you update it.")
                                .foregroundStyle(Color.caption)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    CardDivider()
                    if s.localAuthAutofillStatus == .needsAccessibility {
                        Button("Open Accessibility Settings", action: model.actions.openAccessibility)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        HStack(spacing: 8) {
                            let pwLabel = s.localAuthAutofillStatus == .passwordExpired
                                ? "Update Mac Password…"
                                : (s.localAuthHasPassword ? "Change Mac Password…" : "Set Mac Password…")
                            Button(pwLabel, action: model.actions.setLocalAuthPassword)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            if s.localAuthHasPassword {
                                Button("Remove", role: .destructive, action: model.actions.clearLocalAuthPassword)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                CardDivider()
                DisclosureGroup("Why opt-in & how it works", isExpanded: $showLocalAuthDetails) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("System Settings (Privacy & Security, Users & Groups), Apple Passwords, and Safari Passwords sheets bypass PAM and AuthorizationPlugin.")
                            .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("• Stores your verified Mac login password in this Mac's Keychain (this device only, removable anytime).\n• Requires Accessibility and targets only Apple-signed sheets (never web pages).\n• Prompts your iPad first; fills only after a valid Secure Enclave ECDSA P-256 signature.")
                            .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 4)
                }
                .font(.system(size: 10.5, weight: .semibold))
            }
            Card {
                Text("SSH & Git Signing (Opt-In)").font(.system(size: 11, weight: .semibold))
                ToggleLine(
                    title: "Touch ID ssh-agent",
                    detail: s.sshAgentEnabled
                        ? (s.sshAgentListening ? (s.sshAgentFingerprint ?? "Listening for ssh / git sign") : "Starting ssh-agent socket…")
                        : "Approve ssh, git push, and git commit -S with iPad Touch ID / Face ID",
                    isOn: Binding(
                        get: { s.sshAgentEnabled },
                        set: { model.snapshot.sshAgentEnabled = $0; model.actions.setSSHAgent($0) }
                    )
                )
                if s.sshAgentEnabled {
                    CardDivider()
                    HStack(spacing: 8) {
                        Button(copiedSSHKey ? "Copied ✓" : "Copy Public Key") {
                            model.actions.copySSHPublicKey()
                            copiedSSHKey = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedSSHKey = false }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button(copiedSSHSock ? "Copied ✓" : "Copy SSH_AUTH_SOCK") {
                            model.actions.copySSHAuthSock()
                            copiedSSHSock = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedSSHSock = false }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Text("Uses a dedicated Ed25519 key in this Mac's Keychain; every sign request requires live iPad Touch ID / Face ID approval.")
                        .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let code = s.connectionCode {
                Card {
                    Text("Connection Code").font(.system(size: 11, weight: .semibold))
                    Text(code).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("Matches the code on the iPad: this session is encrypted end to end.")
                        .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Card {
                Text("Paired iPads").font(.system(size: 11, weight: .semibold))
                if s.paired.isEmpty {
                    Text("None yet. The next iPad that connects pairs automatically.")
                        .font(.system(size: 11.5)).foregroundStyle(Color.caption)
                } else {
                    ForEach(s.paired) { peer in
                        InfoLine(symbol: "ipad.landscape", title: peer.name, detail: peer.detail)
                    }
                }
                CardDivider()
                Button(role: .destructive, action: model.actions.forgetPaired) {
                    Label("Forget Paired iPads…", systemImage: "trash")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .foregroundStyle(s.paired.isEmpty ? Color.secondary : Color.destructiveText)
                .disabled(s.paired.isEmpty)
            }
        }
    }

    private static func localAuthDetail(_ status: LocalAuthAutofill.Status) -> String {
        switch status {
        case .disabled: return "Off by default: keep zero-password mode for PAM & Lock Screen only"
        case .needsAccessibility: return "Accessibility permission required to fill Apple password sheets"
        case .needsPassword: return "Set your Mac login password in Keychain to activate"
        case .passwordExpired: return "Paused: stored Keychain password no longer matches your Mac password"
        case .ready: return "Active: verifies iPad Secure Enclave before filling coreautha"
        }
    }

    private var generalTab: some View {
        VStack(spacing: 8) {
            Card {
                Text("Connection").font(.system(size: 11, weight: .semibold))
                Picker("Connection", selection: Binding(
                    get: { s.transportMode },
                    set: { model.snapshot.transportMode = $0; model.actions.setTransportMode($0) }
                )) {
                    Text("USB-C").tag(TransportMode.usbOnly)
                    Text("Auto").tag(TransportMode.automatic)
                    Text("Wi-Fi").tag(TransportMode.wifiOnly)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(transportDetail(s.transportMode))
                    .font(.system(size: 11)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !s.androidUSBDevices.isEmpty {
                Card {
                    Text("Android USB-C Devices").font(.system(size: 11, weight: .semibold))
                    ForEach(s.androidUSBDevices) { device in
                        HStack(spacing: 8) {
                            Image(systemName: "apps.iphone")
                                .font(.system(size: 13))
                                .foregroundStyle(device.inAccessoryMode ? Color.green : Color.caption)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(device.inAccessoryMode ? "Accessory mode" : (device.approved ? "Switching to accessory…" : "File transfer / charging"))
                                    .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                            }
                            Spacer(minLength: 4)
                            if device.approved {
                                Button("Remove") {
                                    model.actions.setAndroidAoaApproved(device.serial, false)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else {
                                Button("Connect") {
                                    model.actions.setAndroidAoaApproved(device.serial, true)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                    }
                    Text("Only approved Android devices are switched to USB accessory mode; others stay in file-transfer or charging mode.")
                        .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Card {
                Text("Permissions").font(.system(size: 11, weight: .semibold))
                PermissionLine(name: "Screen Recording", purpose: "Shows the Mac screen on the iPad",
                               granted: s.screenRecording, action: model.actions.openScreenRecording)
                CardDivider()
                PermissionLine(name: "Accessibility", purpose: "Input from the iPad and the brightness keys",
                               granted: s.accessibility, action: model.actions.openAccessibility)
            }
            Card {
                ToggleLine(title: "Keep the display on",
                           detail: s.keepDisplayAwake ? "The Mac's displays stay on while the iPad is connected"
                               : "The displays may sleep; a touch, click or key on the iPad or the Mac wakes them",
                           isOn: Binding(get: { s.keepDisplayAwake },
                                         set: { model.snapshot.keepDisplayAwake = $0; model.actions.setKeepDisplayAwake($0) }))
                CardDivider()
                ToggleLine(title: "Keep the Mac awake",
                           detail: s.keepMacAwake ? "The Mac does not sleep on its own while the iPad is connected, so the iPad can always wake it. Sleep from the Apple menu still works."
                               : "The Mac follows its own sleep setting. Once asleep, only its own keyboard or mouse wakes it.",
                           isOn: Binding(get: { s.keepMacAwake },
                                         set: { model.snapshot.keepMacAwake = $0; model.actions.setKeepMacAwake($0) }))
            }
            Card {
                ToggleLine(title: "Open at Login",
                           detail: s.loginNeedsApproval ? "Approve WiredDisplay in Login Items" : "The iPad shows the Mac right after a restart",
                           isOn: Binding(get: { s.openAtLogin },
                                         set: { model.snapshot.openAtLogin = $0; model.actions.setOpenAtLogin($0) }))
            }
            updatesCard(s)
            LinkRow(title: "Setup Assistant…", symbol: "checklist", action: model.actions.openSetupAssistant)
        }
    }

    @ViewBuilder
    private func updatesCard(_ s: PanelSnapshot) -> some View {
        Card {
            switch s.updateState {
            case .available(let release):
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WiredDisplay \(release.version) Is Available").font(.system(size: 12, weight: .semibold))
                        Text("Signed and notarized update ready to install. You have \(s.version).")
                            .font(.system(size: 10.5)).foregroundStyle(Color.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 8) {
                    Spacer()
                    Button("Skip", action: model.actions.skipUpdate)
                        .buttonStyle(.bordered).controlSize(.small)
                    if release.dmgURL != nil {
                        Button("Install Update", action: model.actions.installUpdate)
                            .buttonStyle(.borderedProminent).controlSize(.small)
                    } else {
                        Button("Download…", action: model.actions.openUpdate)
                            .buttonStyle(.borderedProminent).controlSize(.small)
                    }
                }
                CardDivider()
            case .downloading(let release, let progress):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Downloading WiredDisplay \(release.version)…")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Text("\(Int(progress * 100))%")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Color.caption)
                    }
                    ProgressView(value: progress)
                    HStack {
                        Spacer()
                        Button("Cancel", action: model.actions.cancelUpdate)
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
                CardDivider()
            case .installing(let release, let status):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Updating to \(release.version)").font(.system(size: 11.5, weight: .medium))
                        Text(status).font(.system(size: 10.5)).foregroundStyle(Color.caption)
                    }
                }
                CardDivider()
            default:
                EmptyView()
            }
            ToggleLine(title: "Check for updates",
                       detail: "Asks GitHub once a day for a newer version. Nothing about this Mac is sent.",
                       isOn: Binding(get: { s.updateCheckEnabled },
                                     set: { model.snapshot.updateCheckEnabled = $0; model.actions.setUpdateCheck($0) }))
            CardDivider()
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WiredDisplay \(s.version)").font(.system(size: 12))
                    Text(updateStatus(s)).font(.system(size: 10.5)).foregroundStyle(Color.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if s.updateCanCheck {
                    if case .checking = s.updateState {
                        ProgressView().controlSize(.small)
                    } else if case .downloading = s.updateState {
                        EmptyView()
                    } else if case .installing = s.updateState {
                        EmptyView()
                    } else {
                        Button("Check Now", action: model.actions.checkForUpdates)
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
    }

    private func updateStatus(_ s: PanelSnapshot) -> String {
        guard s.updateCanCheck else { return "A development build is not checked for updates." }
        switch s.updateState {
        case .checking: return "Checking GitHub…"
        case .available:
            guard let last = s.updateLastCheck else { return "An update is available." }
            return "Checked \(last.formatted(.relative(presentation: .named)))."
        case .downloading(_, let progress):
            return "Downloading update (\(Int(progress * 100))%)…"
        case .installing(_, let status):
            return status
        case .failed(let reason): return "Last update check failed. \(reason)"
        case .upToDate(let date):
            let when = date.formatted(.relative(presentation: .named))
            return "Up to date. Checked \(when)."
        case .idle:
            return s.updateCheckEnabled ? "Not checked yet." : "Automatic checks are off."
        }
    }

    private func transportDetail(_ mode: TransportMode) -> String {
        switch mode {
        case .usbOnly: return "Streams strictly over a USB-C cable."
        case .automatic: return "Prefers USB-C when plugged in; falls back to encrypted local Wi-Fi."
        case .wifiOnly: return "Streams over encrypted local Wi-Fi (Bonjour)."
        }
    }
}

// MARK: building blocks

extension Color {
    /// Secondary text on the section cards: measured at least 4.5:1 in light and dark.
    static let caption = Color.primary.opacity(0.82)
    /// WCAG AA destructive text on bordered buttons (4.81:1 light, 4.94:1 dark).
    static let destructiveText = Color(nsColor: NSColor(name: nil) { appearance in
        switch appearance.bestMatch(from: [.aqua, .darkAqua]) {
        case .darkAqua?: return NSColor(red: 1.0, green: 0.412, blue: 0.380, alpha: 1)    // #ff6961
        default:         return NSColor(red: 0.784, green: 0.118, blue: 0.118, alpha: 1) // #c81e1e
        }
    })
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) { content }
            .padding(.horizontal, 11).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .groupBox()
    }
}

private struct CardDivider: View {
    var body: some View { Divider().opacity(0.6) }
}

private struct InfoLine: View {
    let symbol: String
    let title: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12))
                if let detail { Text(detail).font(.system(size: 10.5)).foregroundStyle(Color.caption).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct StatusLine: View {
    let symbol: String
    let title: String
    let detail: String
    let on: Bool
    /// The capsule's text; "On" / "Off" unless given.
    var badge: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(on ? Color.accentColor : .secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12))
                Text(detail).font(.system(size: 10.5)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            // Primary text with a green dot: green text on its tint was 1.9:1 in light mode.
            HStack(spacing: 4) {
                if on { Circle().fill(Color.green).frame(width: 6, height: 6) }
                Text(badge ?? (on ? "On" : "Off"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(on ? Color.primary : .secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(on ? Color.green.opacity(0.18) : Color(nsColor: .quaternarySystemFill)))
        }
    }
}

private struct ToggleLine: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12))
                Text(detail).font(.system(size: 10.5)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true) // always wraps, never truncates
            }
            Spacer(minLength: 8)
            // Laid out at the switch's own size; the lens room around it is
            // drawn outside that frame (frames do not clip) (user report: the
            // negative padding truncated the text beside it).
            // SwiftUI's own switch at the regular size: the size that gets
            // the macOS 27 glass lens while pressed (self-check: an NSSwitch
            // hosted in SwiftUI toggled without ever showing the lens).
            KitSwitch(isOn: $isOn)
        }
    }
}

private struct PermissionLine: View {
    let name: String
    let purpose: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? Color.green : .orange).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 12))
                Text(purpose).font(.system(size: 10.5)).foregroundStyle(Color.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !granted {
                Button("Grant…", action: action).controlSize(.small).buttonStyle(.bordered)
            }
        }
    }
}

private struct WarningLine: View {
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).frame(width: 18)
            Text(text).font(.system(size: 12)).foregroundStyle(Color.caption)
            Spacer(minLength: 8)
            Button(button, action: action).controlSize(.small).buttonStyle(.bordered)
        }
    }
}

private struct ShortcutLine: View {
    let keys: String
    let mac: String?
    let what: String

    var body: some View {
        HStack(spacing: 8) {
            Text(keys)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: .tertiarySystemFill)))
            if let mac {
                Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(Color.caption)
                Text(mac).font(.system(size: 11, design: .rounded)).foregroundStyle(Color.caption)
            }
            Spacer(minLength: 8)
            Text(what).font(.system(size: 12)).foregroundStyle(Color.caption)
        }
    }
}

/// Utility panel action row: uses the same frosted section surface as Card so it blends
/// naturally in both Light and Dark Mode instead of flashing as a bright pill.
private struct LinkRow: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .groupBox()
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

extension QualityPreset {
    var symbol: String {
        switch self {
        case .balanced: return "circle.lefthalf.filled"
        case .pro: return "bolt.fill" // lowest latency
        case .ultra: return "square.grid.3x3.fill" // every pixel keeps its own colour sample
        }
    }
    var shortTitle: String { title }
    var formatTitle: String {
        switch self {
        case .balanced: return "Hybrid · 10-bit"
        case .pro: return "4:2:0 · 10-bit"
        case .ultra: return "4:4:4 · 10-bit"
        }
    }
}

// MARK: macOS 27 kit surfaces

/// macOS 27 kit "Toggles - Switches" (medium): 54 x 24 track, a 32 x 20
/// white knob; while pressed the knob becomes a 50 x 31 Liquid Glass lens
/// that overflows the track and follows the finger. Supports Full Keyboard
/// Access, Reduce Motion, Reduce Transparency, and Increase Contrast.
private struct KitSwitch: View {
    @Binding var isOn: Bool
    @State private var pressed = false
    @State private var dragX: CGFloat? // knob centre while dragging
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private let track = CGSize(width: 54, height: 24)
    private let knob = CGSize(width: 32, height: 20)
    private let lens = CGSize(width: 50, height: 31)

    var body: some View {
        let restX = isOn ? track.width - 2 - knob.width / 2 : 2 + knob.width / 2
        let x = min(max(dragX ?? restX, knob.width / 2), track.width - knob.width / 2)
        let showLens = pressed && !reduceMotion && !reduceTransparency
        ZStack(alignment: .leading) {
            Capsule()
                .fill(isOn ? Color(nsColor: .controlAccentColor) : Color.primary.opacity(contrast == .increased ? 0.18 : 0.1))
                // The off track needs a 3:1 edge against the panel (WCAG 1.4.11).
                .overlay(Capsule().strokeBorder(Color.primary.opacity(isOn ? (contrast == .increased ? 0.35 : 0) : (contrast == .increased ? 0.75 : 0.5)), lineWidth: 1))
                .frame(width: track.width, height: track.height)
            knobView(showLens: showLens)
                .frame(width: showLens ? lens.width : knob.width, height: showLens ? lens.height : knob.height)
                .position(x: x, y: track.height / 2)
        }
        .frame(width: track.width, height: track.height)
        .overlay {
            if isFocused {
                Capsule()
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                    .padding(-3)
            }
        }
        .opacity(enabled ? 1 : 0.5)
        .contentShape(Rectangle())
        .focusable(enabled, interactions: .activate)
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.space) {
            guard enabled else { return .ignored }
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.75)) { isOn.toggle() }
            return .handled
        }
        .onKeyPress(.return) {
            guard enabled else { return .ignored }
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.75)) { isOn.toggle() }
            return .handled
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard enabled else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7)) { pressed = true }
                if abs(value.translation.width) > 2 { dragX = restX + value.translation.width }
            }
            .onEnded { value in
                guard enabled else { return }
                let moved = abs(value.translation.width) > 2
                let newValue = moved ? (restX + value.translation.width) > track.width / 2 : !isOn
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75)) {
                    pressed = false
                    dragX = nil
                    if newValue != isOn { isOn = newValue }
                }
            })
        .accessibilityElement()
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAction { isOn.toggle() }
    }

    @ViewBuilder private func knobView(showLens: Bool) -> some View {
        if showLens, #available(macOS 26.0, *) {
            Color.clear.glassEffect(.clear.interactive(), in: Capsule())
        } else {
            Capsule().fill(Color.white).shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        }
    }
}

/// Selected utility-panel tab plate: crisp semantic fill so it never stacks glass-on-glass
/// inside the popover's NSGlassEffectView, and stays legible under Increase Contrast.
private struct GlassPlate: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        shape
            .fill(reduceTransparency ? Color(nsColor: .controlAccentColor).opacity(0.22) : Color(nsColor: .quaternarySystemFill))
            .overlay(shape.strokeBorder(
                Color(nsColor: contrast == .increased ? .labelColor : .separatorColor).opacity(contrast == .increased ? 0.5 : 0.8),
                lineWidth: contrast == .increased ? 1 : 0.5
            ))
    }
}

private extension View {
    /// A section: a frosted, lighter layer on the clear glass panel (user
    /// request, like the system display menu's top section), 12 pt corners.
    func groupBox() -> some View { modifier(SectionBackground()) }
}

private struct HeaderStatusGlass: ViewModifier {
    let visual: PanelSnapshot.ConnectionVisualState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var tintColor: Color {
        switch visual {
        case .connected:
            return Color(red: 0.44, green: 0.78, blue: 0.16)   // matches lime-green Connected icon
        case .waiting:
            return Color(red: 0.96, green: 0.62, blue: 0.08)   // matches warm amber Waiting icon
        case .disconnected:
            return Color(red: 0.24, green: 0.38, blue: 0.46)   // matches slate-teal No Connection icon
        }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let isDark = colorScheme == .dark
        let tintOpacity: Double = {
            switch visual {
            case .connected: return isDark ? 0.24 : 0.17
            case .waiting: return isDark ? 0.24 : 0.17
            case .disconnected: return isDark ? 0.24 : 0.13
            }
        }()

        if #available(macOS 26.0, *), !reduceTransparency {
            content
                .glassEffect(.regular.tint(tintColor.opacity(tintOpacity)), in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(contrast == .increased ? 0.55 : (isDark ? 0.24 : 0.65)),
                                tintColor.opacity(contrast == .increased ? 0.50 : 0.28)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: contrast == .increased ? 1 : 0.5
                    )
                )
        } else {
            let baseOpacity: Double = reduceTransparency ? 1.0 : (contrast == .increased ? 0.92 : 0.72)
            content.background {
                ZStack {
                    shape.fill(Color(nsColor: .windowBackgroundColor).opacity(baseOpacity))
                    shape.fill(tintColor.opacity(reduceTransparency ? 0.14 : tintOpacity))
                }
                .overlay(
                    shape.strokeBorder(
                        (contrast == .increased ? Color.primary : tintColor).opacity(contrast == .increased ? 0.45 : 0.30),
                        lineWidth: contrast == .increased ? 1 : 0.5
                    )
                )
            }
        }
    }
}

private struct SectionBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let fillOpacity: Double = reduceTransparency ? 1.0 : (contrast == .increased ? 0.92 : 0.75)
        let borderOpacity: Double = contrast == .increased
            ? (colorScheme == .dark ? 0.42 : 0.55)
            : (colorScheme == .dark ? 0.12 : 0.6)
        content.background {
            shape.fill(Color(nsColor: .windowBackgroundColor).opacity(fillOpacity))
                .overlay(shape.strokeBorder(
                    (contrast == .increased ? Color.primary : Color.white).opacity(borderOpacity),
                    lineWidth: contrast == .increased ? 1 : 0.5
                ))
        }
    }
}

/// Native macOS Notification Center presenter for Quick File Send completion & errors.
@MainActor
final class FileTransferNotifier: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated static let receivedCategoryID = "WD_FILE_RECEIVED"
    private nonisolated static let revealActionID = "WD_REVEAL_FILE"
    private var configured = false

    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func prepare() {
        guard isAppBundle, !configured else { return }
        configured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let reveal = UNNotificationAction(identifier: Self.revealActionID, title: "Reveal in Finder", options: [.foreground])
        let category = UNNotificationCategory(identifier: Self.receivedCategoryID, actions: [reveal], intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
    }

    func notify(title: String, detail: String?, progress: Double?, url: URL?) {
        // Live progress is shown inside the Files tab; only post native Notification Center banners on completion/error.
        guard progress == nil, isAppBundle else { return }
        prepare()
        let center = UNUserNotificationCenter.current()
        let cleanTitle = title.replacingOccurrences(of: " ✓", with: "")
        let bodyText = detail ?? (url != nil ? "Saved to Downloads/WiredDisplay" : "")
        let filePath = url?.path
        let categoryID = Self.receivedCategoryID
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = cleanTitle
            content.body = bodyText
            content.sound = .default
            if let filePath {
                content.userInfo = ["filePath": filePath]
                content.categoryIdentifier = categoryID
            }
            let req = UNNotificationRequest(identifier: "wd-file-\(UUID().uuidString)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let path = response.notification.request.content.userInfo["filePath"] as? String {
            let url = URL(fileURLWithPath: path)
            DispatchQueue.main.async {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        completionHandler()
    }
}

/// Mini interactive desk map for Dual-Speaker Acoustic Placement (Tab Audio).
/// Users can click any magnetic slot or drag the iPad tile to Above, Left, or Right of the Mac.
struct AcousticPlacementMap: View {
    @Binding var placement: SpeakerPlacement
    var canTest: Bool
    var onPlayTest: () -> Void
    var compact: Bool = true
    @State private var dragPoint: CGPoint?

    private static let spatialSlots: [SpeakerPlacement] = [.aboveMac, .leftOfMac, .rightOfMac]

    private var tileW: CGFloat { compact ? 68 : 104 }
    private var tileH: CGFloat { compact ? 34 : 44 }
    private var mapH: CGFloat { compact ? 108 : 136 }
    private var spreadX: CGFloat { compact ? 86 : 132 }
    private var topY: CGFloat { compact ? 27 : 34 }
    private var bottomY: CGFloat { compact ? 75 : 96 }

    private func slotCenter(_ slot: SpeakerPlacement, width: CGFloat) -> CGPoint {
        let midX = width / 2
        let padX = tileW / 2 + 12
        switch slot {
        case .aboveMac: return CGPoint(x: midX, y: topY)
        case .leftOfMac: return CGPoint(x: max(padX, midX - spreadX), y: bottomY)
        case .rightOfMac: return CGPoint(x: min(width - padX, midX + spreadX), y: bottomY)
        case .standard: return CGPoint(x: midX, y: topY)
        }
    }

    private func nearestSlot(to point: CGPoint, width: CGFloat) -> SpeakerPlacement {
        Self.spatialSlots.min { a, b in
            let pa = slotCenter(a, width: width)
            let pb = slotCenter(b, width: width)
            return hypot(pa.x - point.x, pa.y - point.y) < hypot(pb.x - point.x, pb.y - point.y)
        } ?? .aboveMac
    }

    /// Auto-detects the current Mac hardware family via CoreTypes UTType so the Desk Map
    /// shows the right SF Symbol on both Intel and all Apple Silicon generations.
    private static let macDeviceIcon: String = MacSpeakerProfile.currentMacSFSymbol()

    private var macRoleBadge: (text: String, tint: Color) {
        switch placement {
        case .standard: return ("L+R", .secondary)
        case .aboveMac: return ("Warm Body", .orange)
        case .leftOfMac: return ("R", .accentColor)
        case .rightOfMac: return ("L", .accentColor)
        }
    }

    private var iPadRoleBadge: String {
        switch placement {
        case .standard: return "L+R"
        case .aboveMac: return "Wide Stereo"
        case .leftOfMac: return "L"
        case .rightOfMac: return "R"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Acoustic placement")
                    .font(.system(size: compact ? 11 : 13, weight: compact ? .semibold : .medium))
                Spacer()
                Button {
                    onPlayTest()
                } label: {
                    Label("Test", systemImage: "speaker.wave.2")
                }
                .buttonStyle(.bordered)
                .controlSize(compact ? .mini : .regular)
                .disabled(!canTest)
                .help("Play a brief Left · Center · Right test chime on Mac + iPad")

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        placement = .standard
                    }
                } label: {
                    Label("Standard", systemImage: placement == .standard ? "checkmark" : "arrow.counterclockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(compact ? .mini : .regular)
                .disabled(placement == .standard)
                .help("Reset to identical stereo on both speakers")
            }

            GeometryReader { geo in
                let width = geo.size.width
                let macPos = CGPoint(x: width / 2, y: bottomY)
                let hoveredSlot = dragPoint.map { nearestSlot(to: $0, width: width) }

                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )

                    // Magnetic drop slots (Above / Left / Right of Mac)
                    ForEach(Self.spatialSlots, id: \.self) { slot in
                        let center = slotCenter(slot, width: width)
                        let isHighlighted = hoveredSlot == slot
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                                placement = slot
                            }
                        } label: {
                            VStack(spacing: 1) {
                                Text(slot.title)
                                    .font(.system(size: compact ? 9.5 : 11, weight: .medium))
                                    .foregroundStyle(isHighlighted ? Color.accentColor : Color.secondary.opacity(0.75))
                            }
                            .frame(width: tileW, height: tileH)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isHighlighted ? Color.accentColor.opacity(0.12) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(
                                        isHighlighted ? Color.accentColor : Color.primary.opacity(0.16),
                                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .position(center)
                    }

                    // Fixed Mac anchor in the middle-bottom
                    VStack(spacing: 2) {
                        HStack(spacing: 4) {
                            Image(systemName: Self.macDeviceIcon)
                                .font(.system(size: compact ? 10 : 11.5, weight: .semibold))
                            Text("Mac")
                                .font(.system(size: compact ? 10 : 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        Text(macRoleBadge.text)
                            .font(.system(size: compact ? 8.5 : 10, weight: .semibold))
                            .foregroundStyle(macRoleBadge.tint)
                    }
                    .frame(width: tileW, height: tileH)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                            )
                    )
                    .position(macPos)

                    // Draggable iPad tile when a spatial placement is active
                    if placement != .standard {
                        let activeCenter = dragPoint ?? slotCenter(placement, width: width)
                        VStack(spacing: 2) {
                            HStack(spacing: 4) {
                                Image(systemName: "ipad.landscape")
                                    .font(.system(size: compact ? 10 : 11.5, weight: .semibold))
                                Text("iPad")
                                    .font(.system(size: compact ? 10 : 11.5, weight: .semibold))
                            }
                            Text(iPadRoleBadge)
                                .font(.system(size: compact ? 8.5 : 10, weight: .semibold))
                                .opacity(0.92)
                        }
                        .foregroundStyle(.white)
                        .frame(width: tileW, height: tileH)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.accentColor)
                                .shadow(color: Color.accentColor.opacity(0.28), radius: 4, y: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named("deskMap"))
                                .onChanged { value in
                                    dragPoint = CGPoint(
                                        x: min(max(value.location.x, tileW / 2 + 4), width - tileW / 2 - 4),
                                        y: min(max(value.location.y, tileH / 2 + 4), mapH - tileH / 2 - 4)
                                    )
                                }
                                .onEnded { value in
                                    let target = nearestSlot(to: value.location, width: width)
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                        placement = target
                                        dragPoint = nil
                                    }
                                }
                        )
                        .position(activeCenter)
                    }
                }
            }
            .coordinateSpace(name: "deskMap")
            .frame(height: mapH)

            Text(placement == .standard
                 ? "Tap Above, Left, or Right to place your iPad around the Mac (or drag it anytime)."
                 : placement.detail)
                .font(.system(size: compact ? 10.5 : 11.5))
                .foregroundStyle(Color.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

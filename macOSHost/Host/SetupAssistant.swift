import AppKit
import SwiftUI
import WDHostCore
import WDTransport

/// Semantic colors for the native macOS Setup Assistant.
/// Surfaces and primary typography come from AppKit system colors so the window
/// adapts naturally to Light Mode, Dark Mode, Increase Contrast, and inactive states.
private enum SetupPalette {
    private static func adaptive(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua]) {
            case .darkAqua?: return dark
            default:         return light
            }
        })
    }

    static let windowBackground = Color(nsColor: .windowBackgroundColor)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let separator = Color(nsColor: .separatorColor)

    /// WCAG AA status colors (normal text >= 4.5:1 in both Light and Dark).
    static let ok = adaptive(
        dark: NSColor(red: 0.30, green: 0.85, blue: 0.45, alpha: 1),
        light: NSColor(red: 0.08, green: 0.50, blue: 0.19, alpha: 1)
    )
    static let warn = adaptive(
        dark: NSColor(red: 1.0, green: 0.70, blue: 0.25, alpha: 1),
        light: NSColor(red: 0.60, green: 0.33, blue: 0.0, alpha: 1)
    )
    static let tagForeground = adaptive(
        dark: NSColor(red: 0.45, green: 0.78, blue: 1.0, alpha: 1),
        light: NSColor(red: 0.00, green: 0.30, blue: 0.57, alpha: 1)
    )
    static let tagBackground = adaptive(
        dark: NSColor(red: 0.22, green: 0.58, blue: 0.96, alpha: 0.20),
        light: NSColor(red: 0.00, green: 0.43, blue: 0.82, alpha: 0.12)
    )
}

struct SetupActions {
    var setTransportMode: (TransportMode) -> Void = { _ in }
    var allowScreenRecording: () -> Void = {}
    var allowAccessibility: () -> Void = {}
    var allowMicrophone: () -> Void = {}
    var installAudioDriver: () -> Void = {}
    var installTouchID: () -> Void = {}
    var getOBS: () -> Void = {}
    var openOBS: () -> Void = {}
    var finish: () -> Void = {}
}

@MainActor
final class SetupAssistantModel: ObservableObject {
    @Published var step: SetupStep = .welcome
    @Published var readiness: SetupReadiness
    @Published var transportMode: TransportMode
    var actions = SetupActions()

    init(readiness: SetupReadiness, transportMode: TransportMode) {
        self.readiness = readiness
        self.transportMode = transportMode
    }
}

/// Shows the assistant in its own native macOS window and keeps its status current.
@MainActor
final class SetupAssistantWindow: NSObject, NSWindowDelegate {
    static let seenVersionKey = "setupAssistant.seenVersion"
    static var seenVersion: Int { UserDefaults.standard.integer(forKey: seenVersionKey) }

    private var window: NSWindow?
    private var timer: Timer?
    private var model: SetupAssistantModel?

    var isOpen: Bool { window != nil }

    func show(readiness: @escaping @MainActor () -> SetupReadiness, transportMode: TransportMode, actions: SetupActions) {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let model = SetupAssistantModel(readiness: readiness(), transportMode: transportMode)
        var actions = actions
        actions.finish = { [weak self] in self?.window?.performClose(nil) }
        model.actions = actions
        let window = Self.makeWindow(model: model)
        window.delegate = self
        self.window = window
        self.model = model
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak model] _ in
            MainActor.assumeIsolated {
                guard let model else { return }
                let fresh = readiness()
                if fresh != model.readiness { model.readiness = fresh }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    static func makeWindow(model: SetupAssistantModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SetupAssistantView.size),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "WiredDisplay Setup"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: SetupAssistantView(model: model))
        hosting.safeAreaRegions = []
        hosting.sizingOptions = []
        window.contentView = hosting
        return window
    }

    /// Finished or closed: it does not open by itself again (the General tab reopens it).
    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(SetupAssistantLaunch.currentVersion, forKey: Self.seenVersionKey)
        timer?.invalidate()
        timer = nil
        window = nil
        model = nil
    }
}

// MARK: - Views

struct SetupAssistantView: View {
    static let size = CGSize(width: 760, height: 520)
    @ObservedObject var model: SetupAssistantModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if model.step == .welcome {
                SetupWelcomePage(onContinue: { go(.connection) })
                    .transition(.opacity)
            } else {
                SetupSplitPage(model: model, go: go)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: Self.size.width, maxWidth: .infinity, minHeight: Self.size.height, maxHeight: .infinity)
        .background(SetupPalette.windowBackground)
        .ignoresSafeArea()
    }

    private func go(_ step: SetupStep) {
        if reduceMotion {
            model.step = step
        } else {
            withAnimation(.easeInOut(duration: 0.18)) { model.step = step }
        }
    }
}

/// Native AppKit sidebar vibrancy behind the step list.
private struct SidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Welcome screen: hero photo fading cleanly into the native window background,
/// with standard macOS bottom action bar.
private struct SetupWelcomePage: View {
    let onContinue: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                if let image = Self.hero {
                    GeometryReader { geo in
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                    .accessibilityHidden(true)
                }

                LinearGradient(
                    stops: [
                        .init(color: SetupPalette.windowBackground.opacity(0.0), location: 0.18),
                        .init(color: SetupPalette.windowBackground.opacity(0.65), location: 0.50),
                        .init(color: SetupPalette.windowBackground.opacity(0.96), location: 0.72),
                        .init(color: SetupPalette.windowBackground, location: 0.84)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        AppIconTile(size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Welcome to WiredDisplay")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.primary)
                                .accessibilityAddTraits(.isHeader)
                            Text("Turn your iPad into a wired USB-C or local Wi-Fi display for this Mac.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                            .accessibilityHidden(true)
                        Text("Screen, audio, and input travel directly over USB-C or encrypted local Wi-Fi (AES-256-GCM). Nothing is sent to external servers; the only internet request is an optional daily GitHub update check.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 24)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Spacer()
                GlassActionButton(title: "Continue", prominent: true, action: onContinue)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(SetupPalette.windowBackground)
        }
        .onAppear {
            if reduceMotion { appeared = true }
            else { withAnimation(.easeOut(duration: 0.25)) { appeared = true } }
        }
    }

    static let hero: NSImage? = Bundle.main.url(forResource: "WelcomeHero", withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
}

/// Native macOS two-column setup assistant:
/// Left sidebar with interactive step list; right detail pane with system grouped rows
/// and a standard macOS bottom navigation bar.
private struct SetupSplitPage: View {
    @ObservedObject var model: SetupAssistantModel
    let go: (SetupStep) -> Void

    private var step: SetupStep { model.step }
    private var r: SetupReadiness { model.readiness }

    private static let sidebarSteps: [SetupStep] = [
        .connection, .permissions, .audioDriver, .touchID, .camera, .done
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 216)
                .frame(maxHeight: .infinity)
                .modifier(FloatingGlassSidebar())
                .padding(.leading, 12)
                .padding(.top, 38) // sits cleanly below macOS traffic lights with zero overlap
                .padding(.bottom, 12)

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(title)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.primary)
                                .accessibilityAddTraits(.isHeader)
                            Text(subtitle)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        content
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 38)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)

                actionBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SetupPalette.windowBackground)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                AppIconTile(size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text("WiredDisplay")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Setup Assistant")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 16)

            VStack(spacing: 2) {
                ForEach(Self.sidebarSteps, id: \.self) { item in
                    SidebarStepRow(
                        title: Self.sidebarTitle(item),
                        selected: item == step,
                        completed: isStepCompleted(item)
                    ) {
                        go(item)
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer()
        }
    }

    private func isStepCompleted(_ item: SetupStep) -> Bool {
        switch item {
        case .welcome: return true
        case .connection: return step.rawValue > SetupStep.connection.rawValue
        case .permissions: return r.permissionsReady
        case .audioDriver: return r.audioDriverReady
        case .touchID: return r.touchIDReady
        case .camera: return r.cameraReady
        case .done: return r.everythingReady
        }
    }

    private static func sidebarTitle(_ item: SetupStep) -> String {
        switch item {
        case .welcome: return "Welcome"
        case .connection: return "Connection"
        case .permissions: return "Permissions"
        case .audioDriver: return "Audio Driver"
        case .touchID: return "Touch ID & Face ID"
        case .camera: return "iPad Camera"
        case .done: return "Summary"
        }
    }

    // MARK: Copy

    private var title: String {
        switch step {
        case .connection: return "Choose Connection"
        case .permissions: return "Allow Access"
        case .audioDriver: return "Audio Driver"
        case .touchID: return "Touch ID & Face ID"
        case .camera: return "iPad Camera"
        case .done: return r.everythingReady ? "You’re All Set" : "Setup Summary"
        case .welcome: return ""
        }
    }

    private var subtitle: String {
        switch step {
        case .connection:
            return "You can change this later in the menu bar under WiredDisplay › General."
        case .permissions:
            return "macOS asks once for each permission. WiredDisplay uses them only while an iPad is connected."
        case .audioDriver:
            return "Adds “iPad Speaker” and “iPad Microphone” to macOS Sound settings."
        case .touchID:
            return "Approve sudo, the Lock Screen, and admin dialogs on this Mac using your iPad."
        case .camera:
            return "Use your iPad’s front camera in Mac video apps via “OBS Virtual Camera” (requires free OBS Studio)."
        case .done:
            return "Connect your iPad and open WiredDisplay on it. Anything skipped stays available in the menu bar."
        case .welcome:
            return ""
        }
    }

    // MARK: Step Content

    @ViewBuilder private var content: some View {
        switch step {
        case .connection: connectionContent
        case .permissions: permissionsContent
        case .audioDriver: audioContent
        case .touchID: touchIDContent
        case .camera: cameraContent
        case .done: doneContent
        case .welcome: EmptyView()
        }
    }

    private var connectionContent: some View {
        InsetGroup {
            ForEach(Array(TransportMode.allCases.enumerated()), id: \.element) { index, mode in
                if index > 0 { GroupDivider() }
                ChoiceRow(
                    symbol: Self.symbol(mode),
                    title: Self.title(mode),
                    tag: mode == .usbOnly ? "Recommended" : nil,
                    detail: Self.detail(mode),
                    selected: model.transportMode == mode
                ) {
                    model.transportMode = mode
                    model.actions.setTransportMode(mode)
                }
            }
        }
    }

    private static func symbol(_ mode: TransportMode) -> String {
        switch mode {
        case .usbOnly: return "cable.connector"
        case .automatic: return "arrow.triangle.branch"
        case .wifiOnly: return "wifi"
        }
    }

    private static func title(_ mode: TransportMode) -> String {
        switch mode {
        case .usbOnly: return "USB-C"
        case .automatic: return "Auto"
        case .wifiOnly: return "Wi-Fi"
        }
    }

    private static func detail(_ mode: TransportMode) -> String {
        switch mode {
        case .usbOnly: return "Sharpest picture and lowest delay. The cable also charges the iPad."
        case .automatic: return "USB-C when plugged in, encrypted local Wi-Fi when unplugged."
        case .wifiOnly: return "Wireless over encrypted local Wi-Fi. Higher delay depending on the network."
        }
    }

    private var permissionsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            InsetGroup {
                PermissionRow(symbol: "rectangle.dashed.badge.record", name: "Screen Recording", tag: "Required",
                              purpose: "Shows the Mac screen on the iPad.",
                              granted: r.screenRecording, action: model.actions.allowScreenRecording)
                GroupDivider()
                PermissionRow(symbol: "accessibility", name: "Accessibility", tag: nil,
                              purpose: "Lets iPad touch, Apple Pencil, and keyboard control the Mac.",
                              granted: r.accessibility, action: model.actions.allowAccessibility)
                GroupDivider()
                PermissionRow(symbol: "mic", name: "Microphone", tag: nil,
                              purpose: "Routes Mac sound to the iPad via “iPad Speaker”.",
                              granted: r.microphone, action: model.actions.allowMicrophone)
            }
            Text("If System Settings opens, enable WiredDisplay there and return here. Status updates automatically.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !r.screenRecording {
                Label("Without Screen Recording, the iPad shows no picture.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SetupPalette.warn)
            }
        }
    }

    private var audioContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            InsetGroup {
                StatusRow(symbol: "hifispeaker.2", title: audioTitle, detail: audioDetail,
                          state: r.audioDriverReady ? .ok : (r.audioDriver == .notInstalled ? .off : .attention))
                if !r.audioDriverReady {
                    GroupDivider()
                    ActionRow(button: audioButton, enabled: true, action: model.actions.installAudioDriver,
                              note: "Opens Terminal and asks for your Mac password once. Mac sound pauses briefly while Core Audio restarts.")
                }
                if !r.microphone {
                    GroupDivider()
                    PermissionRow(symbol: "mic.slash.fill", name: "Microphone", tag: "Required for audio",
                                  purpose: "macOS needs Microphone access to read “iPad Speaker”. Without it, Mac audio arrives as silence.",
                                  granted: false, action: model.actions.allowMicrophone)
                }
            }
            if r.audioDriverReady && r.microphone {
                Text("Step 3: On your iPad, tap Controls › Audio › turn on “Mac Sound on iPad”, then pick “iPad Speaker” in Sound settings (or click Switch to iPad Speaker in the Audio tab).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Optional. Follow the 3-step checklist anytime in WiredDisplay › Audio.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var audioTitle: String {
        switch r.audioDriver {
        case .notInstalled: return "Not installed"
        case .notLoaded: return "Installed, not active yet"
        case .outdated: return "Update available"
        case .installed: return "Installed"
        }
    }

    private var audioDetail: String {
        switch r.audioDriver {
        case .notInstalled: return "Without it, sound stays on the Mac."
        case .notLoaded: return "macOS has not loaded the driver yet. Installing again restarts Core Audio."
        case .outdated: return "The installed driver does not match this version of WiredDisplay."
        case .installed: return "“iPad Speaker” and “iPad Microphone” are available in Sound settings."
        }
    }

    private var audioButton: String {
        switch r.audioDriver {
        case .notInstalled, .installed: return "Install Audio Driver…"
        case .notLoaded: return "Install Again…"
        case .outdated: return "Update Audio Driver…"
        }
    }

    private var touchIDContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            InsetGroup {
                StatusRow(symbol: "key",
                          title: r.touchIDKeyEnrolled ? "iPad key enrolled" : "iPad key not enrolled yet",
                          detail: r.touchIDKeyEnrolled
                              ? "The iPad shared its Touch ID / Face ID public key with this Mac."
                              : "Connect the iPad, then open Controls › More › Enroll Touch ID / Face ID Key.",
                          state: r.touchIDKeyEnrolled ? .ok : .attention)
                GroupDivider()
                StatusRow(symbol: "touchid", title: touchIDTitle, detail: touchIDDetail,
                          state: r.touchIDReady ? .ok : (r.touchID == .notInstalled ? .off : .attention))
                if !r.touchIDReady {
                    GroupDivider()
                    ActionRow(button: touchIDButton, enabled: r.canInstallTouchID, action: model.actions.installTouchID,
                              note: r.canInstallTouchID
                                  ? "Opens Terminal and asks for your Mac password once."
                                  : "Available after the iPad’s biometric key is enrolled.")
                }
            }
            if !r.touchIDReady {
                Text("Optional. You can set up Touch ID & Face ID anytime in WiredDisplay › Touch ID & Security.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var touchIDTitle: String {
        switch r.touchID {
        case .notInstalled: return "Not installed"
        case .partial: return "Partly installed"
        case .keyChanged: return "iPad key changed"
        case .installed: return "Installed"
        }
    }

    private var touchIDDetail: String {
        switch r.touchID {
        case .notInstalled: return "sudo, Lock Screen, and admin dialogs currently use your Mac password."
        case .partial(let missing): return "Missing: \(missing.map(\.rawValue).joined(separator: ", ")). Install again to repair."
        case .keyChanged: return "The iPad was re-enrolled. Install again to trust its new key."
        case .installed: return "sudo, Lock Screen, and admin dialogs can prompt your iPad."
        }
    }

    private var touchIDButton: String {
        switch r.touchID {
        case .notInstalled, .installed: return "Install Touch ID…"
        case .partial: return "Repair Touch ID…"
        case .keyChanged: return "Install Again…"
        }
    }

    private var cameraContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            InsetGroup {
                switch r.camera {
                case .ready:
                    StatusRow(symbol: "video", title: "OBS Virtual Camera is ready",
                              detail: "Pick “OBS Virtual Camera” in your video app. OBS Studio does not need to stay open.", state: .ok)
                case .obsInstalled:
                    StatusRow(symbol: "video.slash", title: "Start OBS Virtual Camera once",
                              detail: "Open OBS Studio, click Start Virtual Camera once, then quit OBS.", state: .attention)
                    GroupDivider()
                    ActionRow(button: "Open OBS Studio", enabled: true, action: model.actions.openOBS, note: nil)
                case .obsMissing:
                    StatusRow(symbol: "video.slash", title: "OBS Studio is not installed",
                              detail: "Download it from obsproject.com, open it, and click Start Virtual Camera once.", state: .off)
                    GroupDivider()
                    ActionRow(button: "Get OBS Studio…", enabled: true, action: model.actions.getOBS,
                              note: "Opens obsproject.com in your browser.")
                }
            }
            if !r.cameraReady {
                Text("Optional. You can configure iPad Camera anytime in WiredDisplay › Camera.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var doneContent: some View {
        InsetGroup {
            SummaryRow(title: "Connection", ready: true, detail: Self.title(model.transportMode),
                       later: nil, onSelect: { go(.connection) })
            GroupDivider()
            SummaryRow(title: "Permissions", ready: r.permissionsReady, detail: "All allowed",
                       later: "General", missing: "Not all allowed", onSelect: { go(.permissions) })
            GroupDivider()
            SummaryRow(title: "Audio Driver", ready: r.audioDriverReady, detail: "Installed",
                       later: "Audio", onSelect: { go(.audioDriver) })
            GroupDivider()
            SummaryRow(title: "Touch ID & Face ID", ready: r.touchIDReady, detail: "Installed",
                       later: "Touch ID & Security", onSelect: { go(.touchID) })
            GroupDivider()
            SummaryRow(title: "iPad Camera", ready: r.cameraReady, detail: "Ready",
                       later: "Camera", onSelect: { go(.camera) })
        }
    }

    // MARK: Bottom Action Bar (Liquid Glass functional layer)

    private var actionBar: some View {
        HStack(spacing: 10) {
            if let previous = step.previous {
                GlassActionButton(title: "Back", prominent: false) { go(previous) }
                    .keyboardShortcut("[", modifiers: .command)
            }

            Spacer()

            if step == .done {
                GlassActionButton(title: "Done", prominent: true, action: model.actions.finish)
                    .keyboardShortcut(.defaultAction)
            } else if step.isSkippable && !r.isReady(step) {
                GlassActionButton(title: "Skip for Now", prominent: false) { if let next = step.next { go(next) } }
            } else {
                GlassActionButton(title: "Continue", prominent: true) { if let next = step.next { go(next) } }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 18)
    }
}

// MARK: - Liquid Glass Helpers

/// Floating Liquid Glass sidebar on macOS 26+, falling back to system sidebar vibrancy
/// when Reduce Transparency is active or on older macOS versions.
private struct FloatingGlassSidebar: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if #available(macOS 26.0, *), !reduceTransparency {
            content
                .glassEffect(.regular, in: shape)
                .overlay(
                    shape.strokeBorder(SetupPalette.separator.opacity(contrast == .increased ? 0.85 : 0.25),
                                       lineWidth: contrast == .increased ? 1 : 0.5)
                )
        } else {
            content
                .background(SidebarBackground())
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(SetupPalette.separator.opacity(contrast == .increased ? 0.9 : 0.4),
                                       lineWidth: contrast == .increased ? 1 : 0.5)
                )
        }
    }
}

/// Consistent macOS Liquid Glass capsule navigation button so Back, Skip for Now,
/// Continue, and Done always share the exact same capsule geometry, height, and refraction.
private struct GlassActionButton: View {
    let title: String
    let prominent: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: prominent ? .semibold : .medium))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .padding(.horizontal, 18)
                .frame(minWidth: 92, minHeight: 32)
                .modifier(GlassCapsuleSurface(prominent: prominent,
                                              reduceTransparency: reduceTransparency,
                                              increasedContrast: contrast == .increased))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct GlassCapsuleSurface: ViewModifier {
    let prominent: Bool
    let reduceTransparency: Bool
    let increasedContrast: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(
                prominent ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(),
                in: Capsule()
            )
        } else {
            content
                .background(
                    Capsule().fill(prominent ? Color.accentColor : SetupPalette.cardBackground)
                )
                .overlay(
                    Capsule().strokeBorder(
                        prominent ? Color.clear : SetupPalette.separator.opacity(increasedContrast ? 0.9 : 0.55),
                        lineWidth: increasedContrast ? 1 : 0.5
                    )
                )
        }
    }
}

// MARK: - Native macOS Building Blocks

private struct AppIconTile: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage ?? NSImage())
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct SidebarStepRow: View {
    let title: String
    let selected: Bool
    let completed: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: completed ? "checkmark.circle.fill" : (selected ? "circle.inset.filled" : "circle"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(completed ? SetupPalette.ok : (selected ? Color.accentColor : Color.secondary))
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected
                          ? Color.primary.opacity(0.10)
                          : (hovered ? Color.primary.opacity(0.05) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// System Settings–style inset grouped container: flat semantic background, crisp 0.5 pt border, no drop shadow.
private struct InsetGroup<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SetupPalette.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SetupPalette.separator.opacity(contrast == .increased ? 0.9 : 0.45),
                                  lineWidth: contrast == .increased ? 1 : 0.5)
            )
    }
}

private struct GroupDivider: View {
    var body: some View {
        Divider().padding(.leading, 48)
    }
}

private struct InlineTag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(SetupPalette.tagForeground)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(SetupPalette.tagBackground, in: Capsule())
    }
}

private struct ChoiceRow: View {
    let symbol: String
    let title: String
    let tag: String?
    let detail: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        if let tag { InlineTag(text: tag) }
                    }
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.6))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(hovered ? Color.primary.opacity(0.03) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct PermissionRow: View {
    let symbol: String
    let name: String
    let tag: String?
    let purpose: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let tag { InlineTag(text: tag) }
                }
                Text(purpose)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SetupPalette.ok)
            } else {
                Button("Allow…", action: action)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .accessibilityLabel("Allow \(name)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

private enum RowState { case ok, attention, off }

private struct StatusRow: View {
    let symbol: String
    let title: String
    let detail: String
    let state: RowState

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            switch state {
            case .ok:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(SetupPalette.ok)
                    .accessibilityLabel("Done")
            case .attention:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(SetupPalette.warn)
                    .accessibilityLabel("Needs attention")
            case .off:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

private struct ActionRow: View {
    let button: String
    let enabled: Bool
    let action: () -> Void
    let note: String?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(button, action: action)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
                .disabled(!enabled)
            if let note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 48)
        .padding(.trailing, 14)
        .padding(.vertical, 11)
    }
}

private struct SummaryRow: View {
    let title: String
    let ready: Bool
    let detail: String
    let later: String?
    var missing = "Skipped"
    var onSelect: (() -> Void)? = nil
    @State private var hovered = false

    var body: some View {
        let row = HStack(spacing: 12) {
            Image(systemName: ready ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 15))
                .foregroundStyle(ready ? SetupPalette.ok : Color.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(ready ? detail : "\(missing) · \(later ?? "")")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
            if !ready, onSelect != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hovered && !ready ? Color.primary.opacity(0.03) : Color.clear)
        .contentShape(Rectangle())

        if let onSelect, !ready {
            Button(action: onSelect) { row }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the \(title) step")
        } else {
            row.accessibilityElement(children: .combine)
        }
    }
}

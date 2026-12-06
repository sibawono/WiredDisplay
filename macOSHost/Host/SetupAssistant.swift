import AppKit
import SwiftUI
import WDHostCore
import WDTransport

// The first-launch Setup Assistant. It uses the iPad app's welcome design
// (`OnboardingView` in ClientUI.swift): the same full-bleed WelcomeHero photo
// with a fade into the page, the icon-and-name lockup, the cobalt/cyan brand
// palette, and a centred Liquid Glass capsule for the main action.

/// The iPad app's `Brand` palette, as AppKit dynamic colours (light, dark, and
/// Increase Contrast).
enum SetupBrand {
    private static func adaptive(dark: NSColor, light: NSColor, darkHigh: NSColor? = nil, lightHigh: NSColor? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua?: return dark
            case .accessibilityHighContrastDarkAqua?: return darkHigh ?? dark
            case .accessibilityHighContrastAqua?: return lightHigh ?? light
            default: return light
            }
        })
    }

    static let bg = adaptive(dark: NSColor(red: 0.027, green: 0.039, blue: 0.063, alpha: 1),     // #070a10
                             light: NSColor(red: 0.949, green: 0.965, blue: 0.984, alpha: 1))    // #f2f6fb
    /// The welcome photo fades into this: white in light mode, as on the iPad.
    static let photoFade = adaptive(dark: NSColor(red: 0.027, green: 0.039, blue: 0.063, alpha: 1),
                                    light: .white)
    static let tile = adaptive(dark: NSColor(red: 0.067, green: 0.086, blue: 0.122, alpha: 0.92), // #11161f
                               light: NSColor(white: 1, alpha: 0.88))
    static let hair = adaptive(dark: NSColor(white: 1, alpha: 0.10),
                               light: NSColor(red: 0.05, green: 0.14, blue: 0.28, alpha: 0.09),
                               darkHigh: NSColor(white: 1, alpha: 0.36),
                               lightHigh: NSColor(red: 0.05, green: 0.14, blue: 0.28, alpha: 0.36))
    static let text = adaptive(dark: NSColor(red: 0.953, green: 0.965, blue: 0.980, alpha: 1),   // #f3f6fa
                               light: NSColor(red: 0.051, green: 0.071, blue: 0.106, alpha: 1))  // #0d121b
    static let muted = adaptive(dark: NSColor(red: 0.608, green: 0.659, blue: 0.729, alpha: 1),  // #9ba8ba
                                light: NSColor(red: 0.310, green: 0.361, blue: 0.431, alpha: 1), // #4f5c6e
                                darkHigh: NSColor(red: 0.80, green: 0.85, blue: 0.91, alpha: 1),
                                lightHigh: NSColor(red: 0.18, green: 0.23, blue: 0.30, alpha: 1))
    static let blue = Color(red: 0.000, green: 0.431, blue: 0.816)                               // #006ed0
    static let deepBlue = Color(red: 0.000, green: 0.300, blue: 0.568)                           // #004c91
    static let cyan = adaptive(dark: NSColor(red: 0.220, green: 0.784, blue: 1.0, alpha: 1),     // #38c8ff
                               light: NSColor(red: 0.000, green: 0.533, blue: 0.910, alpha: 1))  // #0088e8
    static let ok = adaptive(dark: NSColor(red: 0.30, green: 0.85, blue: 0.45, alpha: 1),
                             light: NSColor(red: 0.10, green: 0.55, blue: 0.22, alpha: 1))
    static let warn = adaptive(dark: NSColor(red: 1.0, green: 0.70, blue: 0.25, alpha: 1),
                               light: NSColor(red: 0.70, green: 0.40, blue: 0.0, alpha: 1))
    static let iconGradient = LinearGradient(colors: [cyan, blue], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let tileGradient = LinearGradient(colors: [Color(red: 0.20, green: 0.74, blue: 1.0), blue, deepBlue],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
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

/// Shows the assistant in its own window and keeps its status current.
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
        window.contentView = NSHostingView(rootView: SetupAssistantView(model: model))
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
    static let size = CGSize(width: 760, height: 600)
    @ObservedObject var model: SetupAssistantModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if model.step == .welcome {
                SetupWelcomePage(onContinue: { go(.connection) })
                    .transition(.opacity)
            } else {
                SetupStepPage(model: model, go: go)
                    .transition(.opacity)
            }
        }
        .frame(minWidth: Self.size.width, maxWidth: .infinity, minHeight: Self.size.height, maxHeight: .infinity)
        .background(SetupBrand.bg)
        .ignoresSafeArea() // the photo and the pages run under the transparent title bar
    }

    private func go(_ step: SetupStep) {
        if reduceMotion { model.step = step } else { withAnimation(.easeInOut(duration: 0.22)) { model.step = step } }
    }
}

/// The iPad's Welcome screen, on the Mac.
private struct SetupWelcomePage: View {
    let onContinue: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack(alignment: .bottom) {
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
            LinearGradient(stops: [
                .init(color: SetupBrand.photoFade.opacity(0.0), location: 0.30),
                .init(color: SetupBrand.photoFade.opacity(0.55), location: 0.52),
                .init(color: SetupBrand.photoFade.opacity(0.94), location: 0.68),
                .init(color: SetupBrand.photoFade, location: 0.80)
            ], startPoint: .top, endPoint: .bottom)

            VStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            AppIconTile(size: 20)
                            Text("WiredDisplay")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(SetupBrand.text.opacity(0.85))
                        }
                        Text("Welcome to WiredDisplay")
                            .font(.system(size: 30, weight: .bold))
                            .tracking(-0.6)
                            .foregroundStyle(SetupBrand.text)
                            .accessibilityAddTraits(.isHeader)
                        Text("Use your iPad as a display for this Mac. A few steps set up the connection, the permissions, and the optional audio, Touch ID and camera extras.")
                            .font(.system(size: 13))
                            .foregroundStyle(SetupBrand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(SetupBrand.iconGradient)
                            .accessibilityHidden(true)
                        Text("Your screen, audio, and input travel directly over your USB-C cable or encrypted local Wi-Fi (AES-256-GCM). They never reach a server. The only internet request is a daily update check with GitHub, which you can turn off in General.")
                            .font(.system(size: 12))
                            .foregroundStyle(SetupBrand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)

                CapsuleButton(title: "Continue", prominent: true, action: onContinue)
            }
            .padding(.horizontal, 48)
            .padding(.bottom, 40)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)
        }
        .onAppear {
            if reduceMotion { appeared = true } else { withAnimation(.spring(response: 0.6, dampingFraction: 0.88)) { appeared = true } }
        }
    }

    static let hero: NSImage? = Bundle.main.url(forResource: "WelcomeHero", withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
}

/// Every step after Welcome: icon, title, content, one footer action.
private struct SetupStepPage: View {
    @ObservedObject var model: SetupAssistantModel
    let go: (SetupStep) -> Void

    private var step: SetupStep { model.step }
    private var r: SetupReadiness { model.readiness }
    /// Connection … Camera are counted; Done is not a step to do.
    private static let counted: [SetupStep] = [.connection, .permissions, .audioDriver, .touchID, .camera]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let previous = step.previous {
                    Button { go(previous) } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("[", modifiers: .command)
                }
                Spacer()
                if let index = Self.counted.firstIndex(of: step) {
                    Text("Step \(index + 1) of \(Self.counted.count)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(SetupBrand.muted)
                }
            }
            .frame(height: 22)
            .padding(.top, 34) // below the window buttons
            .padding(.horizontal, 32)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        Text(title)
                            .font(.system(size: 26, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(SetupBrand.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(SetupBrand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    content
                }
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)

            footer
                .padding(.top, 10)
                .padding(.bottom, 30)
        }
        .background(alignment: .top) {
            // The iPad's studio light: a faint cyan glow behind the icon.
            RadialGradient(colors: [SetupBrand.cyan.opacity(0.16), .clear], center: .top, startRadius: 0, endRadius: 380)
                .frame(height: 380)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var header: some View {
        if step == .done {
            AppIconTile(size: 56)
        } else {
            SymbolTile(symbol: symbol, size: 56)
        }
    }

    private var symbol: String {
        switch step {
        case .connection: return "cable.connector"
        case .permissions: return "hand.raised.fill"
        case .audioDriver: return "hifispeaker.2.fill"
        case .touchID: return "touchid"
        case .camera: return "video.fill"
        case .welcome, .done: return "checkmark"
        }
    }

    private var title: String {
        switch step {
        case .connection: return "Choose How the iPad Connects"
        case .permissions: return "Allow Access"
        case .audioDriver: return "Install the Audio Driver"
        case .touchID: return "Use Touch ID or Face ID from the iPad"
        case .camera: return "Use the iPad Camera on the Mac"
        case .done: return r.everythingReady ? "You’re All Set" : "Setup Is Done"
        case .welcome: return ""
        }
    }

    private var subtitle: String {
        switch step {
        case .connection:
            return "You can change this later in the menu bar: WiredDisplay › General."
        case .permissions:
            return "macOS asks you once for each. WiredDisplay uses them only while an iPad is connected."
        case .audioDriver:
            return "Adds “iPad Speaker” and “iPad Microphone” to the Mac, so Mac sound plays on the iPad and Mac apps can use the iPad's microphone."
        case .touchID:
            return "Approve sudo, the Lock Screen and admin dialogs on the Mac with the iPad's Touch ID or Face ID."
        case .camera:
            return "Video apps such as Google Meet see the iPad's camera as “OBS Virtual Camera”. This needs OBS Studio, a free app."
        case .done:
            return "Connect your iPad with a USB-C cable and open WiredDisplay on it. Anything you skipped stays in the menu bar."
        case .welcome:
            return ""
        }
    }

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

    // MARK: Connection

    private var connectionContent: some View {
        SetupCard {
            ForEach(Array(TransportMode.allCases.enumerated()), id: \.element) { index, mode in
                if index > 0 { CardHairline() }
                ChoiceRow(symbol: Self.symbol(mode), title: Self.title(mode), tag: mode == .usbOnly ? "Recommended" : nil,
                          detail: Self.detail(mode), selected: model.transportMode == mode) {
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
        case .usbOnly: return "The sharpest picture and the lowest delay. The cable also charges the iPad."
        case .automatic: return "USB-C while the cable is plugged in, encrypted local Wi-Fi when it is not."
        case .wifiOnly: return "No cable, over encrypted local Wi-Fi. More delay, and the picture depends on the network."
        }
    }

    // MARK: Permissions

    private var permissionsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupCard {
                PermissionRow(symbol: "rectangle.dashed.badge.record", name: "Screen Recording", tag: "Required",
                              purpose: "Shows the Mac's screen on the iPad.",
                              granted: r.screenRecording, action: model.actions.allowScreenRecording)
                CardHairline()
                PermissionRow(symbol: "accessibility", name: "Accessibility", tag: nil,
                              purpose: "Lets the iPad's touch, Apple Pencil and keyboard control the Mac.",
                              granted: r.accessibility, action: model.actions.allowAccessibility)
                CardHairline()
                PermissionRow(symbol: "mic.fill", name: "Microphone", tag: nil,
                              purpose: "Sends the Mac's sound to the iPad. WiredDisplay records only its own “iPad Speaker”.",
                              granted: r.microphone, action: model.actions.allowMicrophone)
            }
            Text("If System Settings opens, turn WiredDisplay on there, then come back. This window updates by itself.")
                .font(.system(size: 11))
                .foregroundStyle(SetupBrand.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Audio driver

    private var audioContent: some View {
        SetupCard {
            StatusRow(symbol: "hifispeaker.2.fill", title: audioTitle, detail: audioDetail,
                      state: r.audioDriverReady ? .ok : (r.audioDriver == .notInstalled ? .off : .attention))
            if !r.audioDriverReady {
                CardHairline()
                InstallRow(button: audioButton, enabled: true, action: model.actions.installAudioDriver,
                           note: "Opens Terminal and asks for your Mac password once. Mac sound stops for a second while Core Audio restarts.")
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
        case .notLoaded: return "macOS has not loaded the driver. Installing again restarts Core Audio."
        case .outdated: return "The installed driver is not the one that comes with this app."
        case .installed: return "“iPad Speaker” and “iPad Microphone” are in Sound settings."
        }
    }

    private var audioButton: String {
        switch r.audioDriver {
        case .notInstalled, .installed: return "Install Audio Driver…"
        case .notLoaded: return "Install Again…"
        case .outdated: return "Update Audio Driver…"
        }
    }

    // MARK: Touch ID

    private var touchIDContent: some View {
        SetupCard {
            StatusRow(symbol: "key.fill",
                      title: r.touchIDKeyEnrolled ? "iPad key enrolled" : "iPad key not enrolled yet",
                      detail: r.touchIDKeyEnrolled ? "The iPad sent its Touch ID / Face ID key to this Mac."
                          : "Connect the iPad, then on the iPad open Controls › More › Enroll Touch ID / Face ID Key.",
                      state: r.touchIDKeyEnrolled ? .ok : .attention)
            CardHairline()
            StatusRow(symbol: "touchid", title: touchIDTitle, detail: touchIDDetail,
                      state: r.touchIDReady ? .ok : (r.touchID == .notInstalled ? .off : .attention))
            if !r.touchIDReady {
                CardHairline()
                InstallRow(button: touchIDButton, enabled: r.canInstallTouchID, action: model.actions.installTouchID,
                           note: r.canInstallTouchID
                               ? "Opens Terminal and asks for your Mac password once."
                               : "Available after the iPad's key is enrolled.")
            }
        }
    }

    private var touchIDTitle: String {
        switch r.touchID {
        case .notInstalled: return "Not installed"
        case .partial: return "Partly installed"
        case .keyChanged: return "The iPad's key changed"
        case .installed: return "Installed"
        }
    }

    private var touchIDDetail: String {
        switch r.touchID {
        case .notInstalled: return "sudo, the Lock Screen and admin dialogs still use the Mac password."
        case .partial(let missing): return "Missing: \(missing.map(\.rawValue).joined(separator: ", ")). Install again to repair."
        case .keyChanged: return "The iPad was enrolled again. Install again to use its new key."
        case .installed: return "sudo, the Lock Screen and admin dialogs can ask the iPad."
        }
    }

    private var touchIDButton: String {
        switch r.touchID {
        case .notInstalled, .installed: return "Install Touch ID…"
        case .partial: return "Repair Touch ID…"
        case .keyChanged: return "Install Again…"
        }
    }

    // MARK: Camera

    private var cameraContent: some View {
        SetupCard {
            switch r.camera {
            case .ready:
                StatusRow(symbol: "video.fill", title: "OBS Virtual Camera is ready",
                          detail: "Pick “OBS Virtual Camera” in your video app. OBS Studio does not need to stay open.", state: .ok)
            case .obsInstalled:
                StatusRow(symbol: "video.slash", title: "Start OBS Virtual Camera once",
                          detail: "Open OBS Studio, click Start Virtual Camera once, then quit OBS.", state: .attention)
                CardHairline()
                InstallRow(button: "Open OBS Studio", enabled: true, action: model.actions.openOBS, note: nil)
            case .obsMissing:
                StatusRow(symbol: "video.slash", title: "OBS Studio is not installed",
                          detail: "Download it from obsproject.com, open it, and click Start Virtual Camera once.", state: .off)
                CardHairline()
                InstallRow(button: "Get OBS Studio…", enabled: true, action: model.actions.getOBS,
                           note: "Opens obsproject.com in your browser.")
            }
        }
    }

    // MARK: Done

    private var doneContent: some View {
        SetupCard {
            SummaryRow(title: "Connection", ready: true, detail: Self.title(model.transportMode), later: nil)
            CardHairline()
            SummaryRow(title: "Permissions", ready: r.permissionsReady, detail: "All allowed",
                       later: "WiredDisplay › General", missing: "Not all allowed")
            CardHairline()
            SummaryRow(title: "Audio driver", ready: r.audioDriverReady, detail: "Installed", later: "WiredDisplay › Audio")
            CardHairline()
            SummaryRow(title: "Touch ID & Face ID", ready: r.touchIDReady, detail: "Installed",
                       later: "WiredDisplay › Touch ID & Security")
            CardHairline()
            SummaryRow(title: "iPad camera", ready: r.cameraReady, detail: "Ready", later: "WiredDisplay › Camera")
        }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        VStack(spacing: 10) {
            if step == .done {
                CapsuleButton(title: "Done", prominent: true, action: model.actions.finish)
            } else if step.isSkippable && !r.isReady(step) {
                CapsuleButton(title: "Skip for Now", prominent: false) { if let next = step.next { go(next) } }
                Text("You can install it later in the menu bar: \(laterPlace).")
                    .font(.system(size: 11))
                    .foregroundStyle(SetupBrand.muted)
            } else {
                CapsuleButton(title: "Continue", prominent: true) { if let next = step.next { go(next) } }
                if step == .permissions && !r.screenRecording {
                    Text("Without Screen Recording the iPad shows no picture.")
                        .font(.system(size: 11))
                        .foregroundStyle(SetupBrand.warn)
                }
            }
        }
        .frame(minHeight: 70, alignment: .top)
    }

    private var laterPlace: String {
        switch step {
        case .audioDriver: return "WiredDisplay › Audio"
        case .touchID: return "WiredDisplay › Touch ID & Security"
        default: return "WiredDisplay › Camera"
        }
    }
}

// MARK: - Building blocks (the iPad's onboarding cards, sized for the Mac)

/// The app icon, like the iPad's `IconTile()`.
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

/// The iPad's `IconTile(symbol:)`: a white symbol on the cobalt gradient.
private struct SymbolTile: View {
    let symbol: String
    let size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(SetupBrand.tileGradient)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.44, weight: .medium)).foregroundStyle(.white))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(.white.opacity(0.1)))
            .frame(width: size, height: size)
            .shadow(color: SetupBrand.blue.opacity(0.25), radius: 14, y: 6)
            .accessibilityHidden(true)
    }
}

/// The iPad's tinted icon medallion from `OnboardingFeatureCard`.
private struct Medallion: View {
    let symbol: String
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(colors: [SetupBrand.cyan.opacity(dark ? 0.22 : 0.14), SetupBrand.blue.opacity(dark ? 0.14 : 0.08)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SetupBrand.cyan.opacity(dark ? 0.28 : 0.20), lineWidth: 0.5))
            .overlay(Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(SetupBrand.iconGradient))
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
    }
}

private struct SetupCard<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SetupBrand.tile, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(SetupBrand.hair, lineWidth: contrast == .increased ? 1.25 : 0.5))
            .shadow(color: colorScheme == .dark ? .black.opacity(0.28) : Color(red: 0.04, green: 0.14, blue: 0.30).opacity(0.06),
                    radius: 14, y: 6)
    }
}

private struct CardHairline: View {
    var body: some View { Rectangle().fill(SetupBrand.hair).frame(height: 0.5).padding(.leading, 44) }
}

private struct Tag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(SetupBrand.blue)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(SetupBrand.cyan.opacity(0.14), in: Capsule())
    }
}

private struct ChoiceRow: View {
    let symbol: String
    let title: String
    let tag: String?
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                Medallion(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(SetupBrand.text)
                        if let tag { Tag(text: tag) }
                    }
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(SetupBrand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(selected ? SetupBrand.blue : SetupBrand.muted.opacity(0.6))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            Medallion(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(SetupBrand.text)
                    if let tag { Tag(text: tag) }
                }
                Text(purpose).font(.system(size: 11.5)).foregroundStyle(SetupBrand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SetupBrand.ok)
            } else {
                Button("Allow…", action: action)
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Allow \(name)")
            }
        }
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
            Medallion(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(SetupBrand.text)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(SetupBrand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            switch state {
            case .ok:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(SetupBrand.ok)
                    .accessibilityLabel("Done")
            case .attention:
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 18)).foregroundStyle(SetupBrand.warn)
                    .accessibilityLabel("Needs attention")
            case .off:
                EmptyView()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct InstallRow: View {
    let button: String
    let enabled: Bool
    let action: () -> Void
    let note: String?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(button, action: action)
                .buttonStyle(.borderedProminent)
                .tint(SetupBrand.blue)
                .controlSize(.large)
                .disabled(!enabled)
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(SetupBrand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 44)
    }
}

private struct SummaryRow: View {
    let title: String
    let ready: Bool
    let detail: String
    let later: String?
    var missing = "Skipped"

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: ready ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 16))
                .foregroundStyle(ready ? SetupBrand.ok : SetupBrand.muted)
                .frame(width: 32)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(SetupBrand.text)
            Spacer(minLength: 8)
            Text(ready ? detail : "\(missing) · \(later ?? "")")
                .font(.system(size: 11.5))
                .foregroundStyle(SetupBrand.muted)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The iPad's centred Continue pill: Liquid Glass tinted cobalt, or neutral glass.
private struct CapsuleButton: View {
    let title: String
    let prominent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : SetupBrand.text)
                .padding(.horizontal, 32)
                .frame(minWidth: 240, minHeight: 44)
                .modifier(CapsuleFill(prominent: prominent))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        // Return continues; it never skips an install (HIG: the default is the recommended choice).
        .keyboardShortcut(prominent ? .defaultAction : nil)
    }
}

private struct CapsuleFill: ViewModifier {
    let prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(prominent ? .regular.tint(SetupBrand.blue).interactive() : .regular.interactive(), in: Capsule())
        } else {
            content
                .background(Capsule().fill(prominent ? SetupBrand.blue : SetupBrand.tile))
                .overlay(Capsule().strokeBorder(prominent ? Color.clear : SetupBrand.hair, lineWidth: 0.5))
        }
    }
}

private struct PressScale: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

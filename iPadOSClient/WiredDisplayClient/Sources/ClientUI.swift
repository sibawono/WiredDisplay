import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// Presentation for the iPad app. SwiftUI on plain values (UIKit only for font metrics, no
// session objects), so every state can be rendered and reviewed on its own.

extension Font {
    /// A design size that follows Dynamic Type up to 200 % (Apple HIG Accessibility › Vision).
    /// At the default text size it is exactly `size`.
    static func wd(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: min(UIFontMetrics.default.scaledValue(for: size), size * 2.0), weight: weight, design: design)
    }
}

enum Brand {
    private static func adaptive(dark: UIColor, light: UIColor, darkHigh: UIColor? = nil, lightHigh: UIColor? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return high ? (darkHigh ?? dark) : dark
            } else {
                return high ? (lightHigh ?? light) : light
            }
        })
    }

    // Adaptive studio palette harmonized with the Ocean-Cobalt / Sky-Cyan Liquid Glass App Icon,
    // with higher-contrast borders & muted labels when Increase Contrast is active.
    static let bg = adaptive(
        dark: UIColor(red: 0.027, green: 0.039, blue: 0.063, alpha: 1),        // #070a10
        light: UIColor(red: 0.949, green: 0.965, blue: 0.984, alpha: 1)        // #f2f6fb
    )
    static let tile = adaptive(
        dark: UIColor(red: 0.067, green: 0.086, blue: 0.122, alpha: 0.92),     // #11161f
        light: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.88)           // crisp translucent white
    )
    static let tileElevated = adaptive(
        dark: UIColor(red: 0.102, green: 0.129, blue: 0.180, alpha: 0.92),     // #1a212e
        light: UIColor(red: 0.925, green: 0.949, blue: 0.976, alpha: 0.90)     // #ecf2f9
    )
    static let hair = adaptive(
        dark: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.10),
        light: UIColor(red: 0.05, green: 0.14, blue: 0.28, alpha: 0.09),
        darkHigh: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.36),
        lightHigh: UIColor(red: 0.05, green: 0.14, blue: 0.28, alpha: 0.36)
    )
    static let text = adaptive(
        dark: UIColor(red: 0.953, green: 0.965, blue: 0.980, alpha: 1),        // #f3f6fa
        light: UIColor(red: 0.051, green: 0.071, blue: 0.106, alpha: 1)        // #0d121b
    )
    static let muted = adaptive(
        dark: UIColor(red: 0.608, green: 0.659, blue: 0.729, alpha: 1),        // #9ba8ba
        light: UIColor(red: 0.310, green: 0.361, blue: 0.431, alpha: 1),       // #4f5c6e
        darkHigh: UIColor(red: 0.80, green: 0.85, blue: 0.91, alpha: 1),
        lightHigh: UIColor(red: 0.18, green: 0.23, blue: 0.30, alpha: 1)
    )
    static let soft = adaptive(
        dark: UIColor(red: 0.725, green: 0.773, blue: 0.835, alpha: 1),        // #b9c5d5
        light: UIColor(red: 0.200, green: 0.251, blue: 0.329, alpha: 1)        // #334054
    )

    static let blue = Color(red: 0.000, green: 0.431, blue: 0.816)             // #006ed0 (App Icon cobalt)
    static let deepBlue = Color(red: 0.000, green: 0.300, blue: 0.568)         // #004c91 (App Icon deep)
    static let cyan = adaptive(
        dark: UIColor(red: 0.220, green: 0.784, blue: 1.0, alpha: 1),          // #38c8ff
        light: UIColor(red: 0.000, green: 0.533, blue: 0.910, alpha: 1)        // #0088e8
    )
    static let signal = adaptive(
        dark: UIColor(red: 0.259, green: 0.741, blue: 1.0, alpha: 1),          // #42bdff
        light: UIColor(red: 0.000, green: 0.431, blue: 0.816, alpha: 1)        // #006ed0
    )
    static let warn = adaptive(
        dark: UIColor(red: 1.0, green: 0.702, blue: 0.251, alpha: 1),          // #ffb340 (10.16:1 on #11161f)
        light: UIColor(red: 0.600, green: 0.329, blue: 0.000, alpha: 1)        // #995400 (5.34:1 on #f2f6fb)
    )
    static let laneAudio = Color(red: 0.749, green: 0.353, blue: 0.949)
    static let laneInput = Color(red: 0.188, green: 0.820, blue: 0.345)
    static let secondaryText = muted
    static let action = blue
    static let iconGradient = LinearGradient(
        colors: [cyan, blue],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let tileGradient = LinearGradient(
        colors: [Color(red: 0.20, green: 0.74, blue: 1.0), blue, deepBlue],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

/// Ambient color mood for `Backdrop`, synchronized with the active status icon.
enum BackdropMood: Equatable {
    case brand, waiting, connected, disconnected

    var primaryGlow: Color {
        switch self {
        case .brand:        return Brand.cyan
        case .waiting:      return Color(red: 0.98, green: 0.68, blue: 0.14)
        case .connected:    return Color(red: 0.46, green: 0.82, blue: 0.18)
        case .disconnected: return Color(red: 0.28, green: 0.44, blue: 0.54)
        }
    }

    /// Icon and border colour for content on the status screen (P1-173). The darker
    /// secondary hue in Light Mode keeps glyphs at least 3:1 against the light tiles.
    func accent(dark: Bool) -> Color { dark ? primaryGlow : secondaryGlow }

    var secondaryGlow: Color {
        switch self {
        case .brand:        return Brand.blue
        case .waiting:      return Color(red: 0.94, green: 0.46, blue: 0.06)
        case .connected:    return Color(red: 0.14, green: 0.66, blue: 0.36)
        case .disconnected: return Color(red: 0.16, green: 0.28, blue: 0.38)
        }
    }
}

/// Studio ambient canvas that gives Liquid Glass surfaces subtle light and depth to refract,
/// smoothly shifting its gradient tint to match the active connection status icon.
struct Backdrop: View {
    var mood: BackdropMood = .brand
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var primaryGlow: Color { mood.primaryGlow }
    private var secondaryGlow: Color { mood.secondaryGlow }

    var body: some View {
        ZStack {
            Brand.bg
            if !reduceTransparency {
                GeometryReader { geo in
                    let isDark = colorScheme == .dark
                    ZStack {
                        RadialGradient(
                            colors: [
                                primaryGlow.opacity(isDark ? 0.22 : 0.15),
                                secondaryGlow.opacity(isDark ? 0.10 : 0.06),
                                .clear
                            ],
                            center: UnitPoint(x: 0.5, y: 0.16),
                            startRadius: 20,
                            endRadius: max(geo.size.width, geo.size.height) * 0.64
                        )
                        RadialGradient(
                            colors: [
                                secondaryGlow.opacity(isDark ? 0.12 : 0.07),
                                .clear
                            ],
                            center: UnitPoint(x: 0.88, y: 0.88),
                            startRadius: 10,
                            endRadius: max(geo.size.width, geo.size.height) * 0.46
                        )
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: mood)
        .ignoresSafeArea()
    }
}

// MARK: - Native Liquid Glass Helpers (iPadOS 26/27 with graceful fallback)

private struct IPadHeaderStatusGlass: ViewModifier {
    let tintColor: Color
    var cornerRadius: CGFloat = 16
    /// Surfaces with body text (status cards, hint) take a lighter tint and a dark scrim
    /// inside the glass so 14 pt grey text keeps 4.5:1 (P1-173).
    var textSurface: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        let tintOpacity: Double = (isDark ? 0.24 : 0.17) * (textSurface ? 0.45 : 1)
        if #available(iOS 26.0, *), !reduceTransparency {
            content
                .background(textSurface ? (isDark ? Color.black.opacity(0.38) : Color.white.opacity(0.45)) : .clear, in: shape)
                .glassEffect(.regular.tint(tintColor.opacity(tintOpacity)), in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(contrast == .increased ? 0.50 : (isDark ? 0.24 : 0.65)),
                                tintColor.opacity(contrast == .increased ? 0.55 : 0.30)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: contrast == .increased ? 1.25 : 0.5
                    )
                )
        } else {
            content
                .background(
                    ZStack {
                        shape.fill(
                            isDark
                                ? Color(red: 0.08, green: 0.11, blue: 0.16).opacity(reduceTransparency ? 1.0 : 0.78)
                                : Color.white.opacity(reduceTransparency ? 1.0 : 0.78)
                        )
                        shape.fill(tintColor.opacity(reduceTransparency ? 0.16 : tintOpacity))
                    }
                )
                .overlay(
                    shape.strokeBorder(
                        tintColor.opacity(contrast == .increased ? 0.55 : 0.30),
                        lineWidth: contrast == .increased ? 1.25 : 0.5
                    )
                )
        }
    }
}

private struct GlassCapsuleModifier: ViewModifier {
    var tint: Color? = nil
    var interactive: Bool = false
    var fallbackFill: Color
    var fallbackStroke: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            if let tint {
                if interactive {
                    content.glassEffect(.regular.tint(tint).interactive(), in: .capsule)
                } else {
                    content.glassEffect(.regular.tint(tint), in: .capsule)
                }
            } else {
                if interactive {
                    content.glassEffect(.regular.interactive(), in: .capsule)
                } else {
                    content.glassEffect(.regular, in: .capsule)
                }
            }
        } else {
            content
                .background(fallbackFill, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        fallbackStroke,
                        lineWidth: contrast == .increased ? 1.25 : 0.5
                    )
                )
        }
    }
}

private extension View {
    func wdGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false,
        fallbackFill: Color = Brand.tileElevated,
        fallbackStroke: Color = Brand.hair
    ) -> some View {
        modifier(GlassCapsuleModifier(
            tint: tint,
            interactive: interactive,
            fallbackFill: fallbackFill,
            fallbackStroke: fallbackStroke
        ))
    }
}

/// App icon tile used on pairing, status, and header surfaces.
struct IconTile: View {
    var symbol: String?
    var assetName: String = "AppIconArt"
    var size: CGFloat = 72

    var body: some View {
        Group {
            if let symbol {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Brand.tileGradient)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.44, weight: .medium))
                            .foregroundStyle(.white)
                    )
            } else {
                Image(assetName)
                    .resizable()
                    .interpolation(.high)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            }
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.white.opacity(0.1)))
    }
}

// MARK: - Connection status

struct StatusInfo: Equatable {
    enum Stage: Equatable { case starting, waitingForMac, connecting, connected, failed(String) }
    var stage: Stage
    var macName: String
    var activeTransport: String? = nil
    var wifiConnected: Bool = false
    var wifiName: String? = nil
    var lastError: String?
    /// The connected Mac's reason for sending no picture yet.
    var hostNotice: String? = nil
}

struct StatusScreen: View {
    let info: StatusInfo
    var onReconnect: () -> Void = {}
    /// Connected and about to warp: everything is drawn into the hero icon, which collapses to
    /// the point the warp bursts out of (P1-172).
    var departing = false
    @State private var heroCenter: CGPoint? = nil
    /// The hero icon's centre in global coordinates: the warp's vanishing point.
    var onHeroIconCenter: (CGPoint) -> Void = { _ in }
    @AppStorage("wd.onboardingDone") private var onboardingDone = false
    @AppStorage("wd.lastSeenWhatsNewVersion") private var lastSeenWhatsNewVersion = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var waitingSince = Date()
    @State private var appeared = false
    @State private var showWhatsNew = false
    static let replugHintDelay: TimeInterval = 20

    private var currentAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.5.9"
    }

    private let iconGradient = Brand.iconGradient

    var body: some View {
        Group {
            if !onboardingDone {
                OnboardingView {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.88)) {
                        onboardingDone = true
                    }
                    if lastSeenWhatsNewVersion != currentAppVersion {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            showWhatsNew = true
                        }
                    }
                }
                .transition(.opacity)
            } else {
                waitingHome
                    .transition(.opacity)
            }
        }
        // Animate when the headline changes, not on every detail (Wi-Fi name, notice text),
        // so the column does not drift while the user is reading it (P1-171).
        .animation(reduceMotion ? nil : Motion.statusSwap, value: heroTitle)
        .onAppear {
            if onboardingDone && lastSeenWhatsNewVersion != currentAppVersion {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    showWhatsNew = true
                }
            }
        }
        .onChange(of: info.stage, initial: true) { _, stage in
            if stage == .waitingForMac { waitingSince = Date() }
        }
        .sheet(isPresented: $showWhatsNew, onDismiss: {
            lastSeenWhatsNewVersion = currentAppVersion
        }) {
            WhatsNewSheet(version: currentAppVersion) {
                lastSeenWhatsNewVersion = currentAppVersion
                showWhatsNew = false
            }
        }
    }

    private var waitingHome: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 760
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 28)

                    VStack(spacing: 24) {
                        // Hero section harmonized with OnboardingView
                        VStack(spacing: 12) {
                            IconTile(assetName: heroStatusAsset, size: wide ? 112 : 96)
                                .shadow(color: heroStatusShadow, radius: 24, y: 10)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: heroStatusAsset)
                                .onGeometryChange(for: CGPoint.self) { proxy in
                                    let f = proxy.frame(in: .global)
                                    return CGPoint(x: f.midX, y: f.midY)
                                } action: { center in
                                    guard !departing else { return }   // fixed while the warp runs
                                    heroCenter = center
                                    onHeroIconCenter(center)
                                }
                                .modifier(HeroIconDeparture(departing: departing))
                                .zIndex(1)
                            Text(heroTitle)
                                .font(.wd(wide ? 36 : 28, weight: .bold))
                                .tracking(-0.7)
                                .foregroundStyle(Brand.text)
                                .multilineTextAlignment(.center)
                                .departs(departing, toward: heroCenter, order: 4)
                            Text(heroSubtitle)
                                .font(.wd(16))
                                .foregroundStyle(Brand.muted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 500)
                                .departs(departing, toward: heroCenter, order: 3)

                            statusPill
                                .padding(.top, 4)
                                .departs(departing, toward: heroCenter, order: 2)
                        }
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 10)

                        // Balanced equal-height studio cards (no empty square void)
                        let cards = statusCards
                        if wide {
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(Array(cards.enumerated()), id: \.offset) { idx, item in
                                    OnboardingFeatureCard(
                                        symbol: item.symbol,
                                        title: item.title,
                                        detail: item.detail,
                                        gradient: iconGradient,
                                        equalHeight: true,
                                        highlighted: item.highlighted,
                                        badge: item.badge,
                                        mood: stateMood
                                    )
                                    .opacity(appeared ? 1 : 0)
                                    .offset(y: appeared ? 0 : 14)
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.35).delay(0.05 + Double(idx) * 0.05), value: appeared)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 820)
                            .departs(departing, toward: heroCenter, order: 1)
                        } else {
                            VStack(spacing: 12) {
                                ForEach(Array(cards.enumerated()), id: \.offset) { idx, item in
                                    OnboardingFeatureCard(
                                        symbol: item.symbol,
                                        title: item.title,
                                        detail: item.detail,
                                        gradient: iconGradient,
                                        equalHeight: false,
                                        highlighted: item.highlighted,
                                        badge: item.badge,
                                        mood: stateMood
                                    )
                                    .opacity(appeared ? 1 : 0)
                                    .offset(y: appeared ? 0 : 12)
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.35).delay(0.05 + Double(idx) * 0.05), value: appeared)
                                }
                            }
                            .frame(maxWidth: 520)
                            .departs(departing, toward: heroCenter, order: 1)
                        }

                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            if info.stage == .waitingForMac,
                               context.date.timeIntervalSince(waitingSince) >= Self.replugHintDelay {
                                ReplugHint(onReconnect: onReconnect, mood: stateMood)
                                    .frame(maxWidth: wide ? 820 : 520)
                                    .transition(reduceMotion ? .opacity.animation(.easeOut(duration: 0.3))
                                                : .opacity.combined(with: .move(edge: .bottom)).animation(.easeOut(duration: 0.3)))
                            }
                        }

                        if case .failed = info.stage {
                            Button(action: onReconnect) {
                                Label("Reconnect", systemImage: "arrow.clockwise")
                                    .font(.wd(15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 26)
                                    .frame(minWidth: 180, minHeight: 46)
                                    .wdGlassCapsule(tint: Brand.blue, interactive: true, fallbackFill: Brand.blue, fallbackStroke: .clear)
                            }
                            .buttonStyle(PressedScaleButtonStyle())
                            .hoverEffect(.lift)
                        }

                        if let note {
                            Text(note)
                                .font(.wd(13))
                                .foregroundStyle(Brand.warn)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 600)
                        }

                        HStack(spacing: 10) {
                            Button {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                                    onboardingDone = false
                                }
                            } label: {
                                Label("Welcome", systemImage: "hand.wave")
                                    .font(.wd(14, weight: .medium))
                                    .foregroundStyle(Brand.soft)
                                    .padding(.horizontal, 18)
                                    .frame(minHeight: 44)
                                    .wdGlassCapsule(interactive: true, fallbackFill: Brand.tile, fallbackStroke: Brand.hair)
                            }
                            .buttonStyle(PressedScaleButtonStyle())
                            .hoverEffect(.lift)

                            Button {
                                showWhatsNew = true
                            } label: {
                                Label("What’s New", systemImage: "list.bullet.rectangle")
                                    .font(.wd(14, weight: .medium))
                                    .foregroundStyle(Brand.soft)
                                    .padding(.horizontal, 18)
                                    .frame(minHeight: 44)
                                    .wdGlassCapsule(interactive: true, fallbackFill: Brand.tile, fallbackStroke: Brand.hair)
                            }
                            .buttonStyle(PressedScaleButtonStyle())
                            .hoverEffect(.lift)
                        }
                        .opacity(appeared ? 1 : 0)
                        .departs(departing, toward: heroCenter, order: 0)
                    }
                    .padding(.horizontal, wide ? 40 : 24)

                    Spacer(minLength: 28)
                }
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear {
            // The staggered entrance introduces the screen once per launch; when a session
            // ends, the screen simply fades back in with its content already in place (P1-171).
            // Also skipped when What's New is about to cover the screen: the sheet is what the user sees.
            let whatsNewPending = lastSeenWhatsNewVersion != currentAppVersion
            if reduceMotion || Self.introduced || whatsNewPending { appeared = true }
            else { withAnimation(.easeOut(duration: 0.35)) { appeared = true } }
            Self.introduced = true
        }
    }

    @MainActor private static var introduced = false

    /// The connection state's colour, the same as the backdrop and the status icon (P1-173).
    private var stateMood: BackdropMood {
        switch info.stage {
        case .starting: return .brand
        case .waitingForMac, .connecting: return .waiting
        case .connected: return .connected
        case .failed: return .disconnected
        }
    }

    @Environment(\.colorScheme) private var statusColorScheme
    private var stateAccent: Color { stateMood.accent(dark: statusColorScheme == .dark) }

    private var isConnectingWiFi: Bool {
        info.stage == .connecting && info.activeTransport == "Wi-Fi"
    }

    private var isConnectingUSB: Bool {
        info.stage == .connecting && info.activeTransport == "USB-C"
    }

    private var wifiLabel: String {
        if let ssid = info.wifiName, !ssid.isEmpty {
            return "Wi-Fi · \(ssid)"
        }
        return info.wifiConnected ? "Wi-Fi" : "Wi-Fi off"
    }

    private var heroStatusAsset: String {
        switch info.stage {
        case .starting:
            return "AppIconArt"
        case .waitingForMac, .connecting:
            return "StatusIconWaiting"
        case .connected:
            return "StatusIconConnected"
        case .failed:
            return "StatusIconNoConnection"
        }
    }

    private var heroStatusShadow: Color {
        switch info.stage {
        case .starting:
            return Brand.blue.opacity(0.28)
        case .waitingForMac, .connecting:
            return Color.orange.opacity(0.28)
        case .connected:
            return Color(red: 0.44, green: 0.78, blue: 0.16).opacity(0.36)
        case .failed:
            return Color.black.opacity(0.24)
        }
    }

    private var heroTitle: String {
        switch info.stage {
        case .starting:
            return "Starting WiredDisplay…"
        case .waitingForMac:
            return "Ready to Connect"
        case .connecting:
            if info.hostNotice != nil {
                return info.macName.isEmpty ? "Waiting for the Mac" : "Waiting for \(info.macName)"
            }
            return info.macName.isEmpty ? "Connecting to Mac…" : "Connecting to \(info.macName)…"
        case .connected:
            return info.macName.isEmpty ? "Connected" : "Connected to \(info.macName)"
        case .failed:
            return "Unable to Start"
        }
    }

    private var heroSubtitle: String {
        switch info.stage {
        case .starting:
            return "Preparing USB-C and encrypted local Wi-Fi listeners."
        case .waitingForMac:
            return "Connect over USB-C or local Wi-Fi."
        case .connecting:
            if let notice = info.hostNotice { return notice }
            if isConnectingWiFi {
                if let ssid = info.wifiName, !ssid.isEmpty {
                    return "Establishing encrypted local Wi-Fi session on “\(ssid)”."
                }
                return "Establishing encrypted local Wi-Fi session with your Mac."
            } else if isConnectingUSB {
                return "Establishing encrypted USB-C session with your Mac."
            }
            return "Establishing encrypted session with your Mac."
        case .connected:
            return "Opening your Mac display…"
        case .failed(let reason):
            return reason
        }
    }

    private var statusPillTint: Color {
        switch info.stage {
        case .starting:
            return Brand.blue.opacity(0.18)
        case .waitingForMac, .connecting:
            return Color(red: 0.96, green: 0.62, blue: 0.08).opacity(0.20)
        case .connected:
            return Color(red: 0.44, green: 0.78, blue: 0.16).opacity(0.24)
        case .failed:
            return Color(red: 0.24, green: 0.38, blue: 0.46).opacity(0.24)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 8) {
            switch info.stage {
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.wd(12))
                    .foregroundStyle(.red)
            case .connected:
                Image(systemName: "checkmark.circle.fill")
                    .font(.wd(13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.36, green: 0.78, blue: 0.18))
            case .connecting, .starting:
                ProgressView().controlSize(.mini).tint(stateAccent)
            case .waitingForMac:
                WaitingDot(color: stateAccent)
            }

            if info.stage == .connected {
                let transport = info.activeTransport ?? "USB-C"
                Text("Connected via \(transport)")
                    .font(.wd(13, weight: .semibold))
                    .foregroundStyle(Brand.text)
            } else if info.stage == .connecting {
                Image(systemName: isConnectingWiFi ? "wifi" : "cable.connector")
                    .font(.wd(12, weight: .semibold))
                    .foregroundStyle(stateAccent)
                Text(connectingPillText)
                    .font(.wd(13, weight: .medium))
                    .foregroundStyle(Brand.text)
            } else if info.stage == .waitingForMac {
                Text("Listening:")
                    .font(.wd(13, weight: .regular))
                    .foregroundStyle(Brand.muted)
                Image(systemName: "cable.connector")
                    .font(.wd(11, weight: .semibold))
                    .foregroundStyle(stateAccent)
                Text("USB-C")
                    .font(.wd(13, weight: .medium))
                    .foregroundStyle(Brand.text)
                Text("·")
                    .foregroundStyle(Brand.muted)
                Image(systemName: info.wifiConnected ? "wifi" : "wifi.slash")
                    .font(.wd(11, weight: .semibold))
                    .foregroundStyle(info.wifiConnected ? stateAccent : Brand.muted)
                Text(wifiLabel)
                    .font(.wd(13, weight: .medium))
                    .foregroundStyle(info.wifiConnected ? Brand.text : Brand.muted)
            } else if info.stage == .starting {
                Text("Starting listeners…")
                    .font(.wd(13, weight: .medium))
                    .foregroundStyle(Brand.muted)
            } else {
                Text("Listener stopped")
                    .font(.wd(13, weight: .medium))
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .wdGlassCapsule(
            tint: statusPillTint,
            interactive: false,
            fallbackFill: Brand.tileElevated,
            fallbackStroke: info.stage == .connecting ? Brand.signal.opacity(0.6)
                : (info.stage == .waitingForMac ? Color.orange.opacity(0.45) : .red.opacity(0.45))
        )
    }

    private var connectingPillText: String {
        if isConnectingWiFi {
            if let ssid = info.wifiName, !ssid.isEmpty {
                return "Connecting via Wi-Fi · \(ssid)"
            }
            return "Connecting via Wi-Fi"
        }
        if isConnectingUSB {
            return "Connecting via USB-C"
        }
        return "Connecting…"
    }

    private struct StatusCardItem {
        let symbol: String
        let title: String
        let detail: String
        let highlighted: Bool
        let badge: String?
    }

    private var statusCards: [StatusCardItem] {
        let connectSymbol: String
        let connectTitle: String
        let connectDetail: String
        let connectBadge: String?

        if isConnectingUSB {
            connectSymbol = "cable.connector"
            connectTitle = "Connecting via USB-C"
            connectDetail = "Wired USB-C link active for lowest latency and full Retina clarity."
            connectBadge = "USB-C"
        } else if isConnectingWiFi {
            connectSymbol = "wifi"
            connectTitle = "Connecting via Wi-Fi"
            if let ssid = info.wifiName, !ssid.isEmpty {
                connectDetail = "Connected to “\(ssid)”. Streaming over encrypted local Wi-Fi."
                connectBadge = "Wi-Fi · \(ssid)"
            } else {
                connectDetail = "Local Wi-Fi link active. Streaming over encrypted local network."
                connectBadge = "Wi-Fi"
            }
        } else {
            connectSymbol = "display.2"
            connectTitle = "USB-C or Wi-Fi"
            connectDetail = "Plug in USB-C for instant response, or use the same local Wi-Fi as your Mac."
            connectBadge = info.wifiConnected ? "USB-C · \(wifiLabel)" : "USB-C ready"
        }

        return [
            StatusCardItem(
                symbol: connectSymbol,
                title: connectTitle,
                detail: connectDetail,
                highlighted: info.stage == .connecting,
                badge: connectBadge
            ),
            StatusCardItem(
                symbol: "menubar.rectangle",
                title: "Mac Menu Bar",
                detail: "Open WiredDisplay on your Mac and pick USB-C, Auto, or Wi-Fi in the General tab.",
                highlighted: false,
                badge: "USB-C · Auto · Wi-Fi"
            ),
            StatusCardItem(
                symbol: "lock.shield",
                title: "Pair Once",
                detail: "Pair over the USB-C cable once and confirm the 6-digit code; Wi-Fi then works for that Mac. Video, audio, and input stay encrypted with AES-256-GCM.",
                highlighted: false,
                badge: "AES-256-GCM"
            ),
        ]
    }

    private var note: String? {
        if case .failed = info.stage { return nil }
        guard info.stage == .waitingForMac, let error = info.lastError, !error.isEmpty else { return nil }
        return "Last session: \(error)"
    }
}

// MARK: - Onboarding (Apple editorial full-bleed Welcome screen)

private struct OnboardingView: View {
    let onFinish: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        let isDark = colorScheme == .dark
        let surface: Color = isDark ? Brand.bg : Color.white

        GeometryReader { geo in
            let wide = geo.size.width >= 760
            ZStack(alignment: .bottom) {
                // Full-bleed monochrome studio photo with selective-color WiredDisplay iPad
                Image("WelcomeHero")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .ignoresSafeArea()

                // Bottom fade scrim for legibility over the hero photo
                LinearGradient(
                    stops: [
                        .init(color: surface.opacity(0.0), location: 0.32),
                        .init(color: surface.opacity(0.55), location: 0.56),
                        .init(color: surface.opacity(0.94), location: 0.72),
                        .init(color: surface, location: 0.84)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                // Bottom editorial lockup + centered Liquid Glass Continue pill
                VStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                IconTile(size: 20)
                                Text("WiredDisplay")
                                    .font(.wd(15, weight: .semibold))
                                    .foregroundStyle(Brand.text.opacity(0.85))
                            }
                            Text("Welcome to WiredDisplay")
                                .font(.wd(wide ? 32 : 26, weight: .bold))
                                .tracking(-0.6)
                                .foregroundStyle(Brand.text)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Brand.iconGradient)
                            Text("Your screen, audio, and input travel directly over your USB-C cable or encrypted local Wi-Fi (AES-256-GCM). Nothing is sent to external servers.")
                                .font(.wd(13))
                                .lineSpacing(2)
                                .foregroundStyle(Brand.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: wide ? 640 : 480, alignment: .leading)

                    Button(action: onFinish) {
                        Text("Continue")
                            .font(.wd(16, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 36)
                            .frame(minWidth: 260, minHeight: 50)
                            .wdGlassCapsule(tint: Brand.blue, interactive: true, fallbackFill: Brand.blue, fallbackStroke: .clear)
                    }
                    .buttonStyle(PressedScaleButtonStyle())
                    .hoverEffect(.lift)
                }
                .padding(.horizontal, wide ? 48 : 28)
                .padding(.bottom, max(geo.safeAreaInsets.bottom, 28) + 12)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 12)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            if reduceMotion { appeared = true }
            else { withAnimation(.spring(response: 0.6, dampingFraction: 0.88)) { appeared = true } }
        }
    }
}

// MARK: - What's New Sheet

struct WhatsNewSheet: View {
    let version: String
    let onContinue: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private struct FeatureItem: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
    }

    private let items: [FeatureItem] = [
        FeatureItem(
            id: "glass",
            symbol: "square.stack.3d.up",
            title: "Liquid Glass & Live Status Icons",
            detail: "Native Liquid Glass controls and custom status icons that reflect your live Mac connection."
        ),
        FeatureItem(
            id: "biometric",
            symbol: "touchid",
            title: "Touch ID & Face ID for Mac",
            detail: "Approve sudo, Mac Lock Screen, and admin dialogs directly from your iPad’s Secure Enclave."
        ),
        FeatureItem(
            id: "wifi",
            symbol: "wifi",
            title: "USB-C & Encrypted Local Wi-Fi",
            detail: "Plug in USB-C for instant response, or switch to encrypted local Wi-Fi after pairing once."
        ),
        FeatureItem(
            id: "audio",
            symbol: "speaker.wave.2",
            title: "Synced Speakers & Apple Pencil",
            detail: "Play Mac and iPad speakers together in sync with 240 Hz Apple Pencil, touch, and keyboard."
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    IconTile(size: 76)
                        .shadow(color: Brand.blue.opacity(colorScheme == .dark ? 0.34 : 0.22), radius: 18, y: 6)
                        .padding(.top, 28)

                    VStack(alignment: .leading, spacing: 24) {
                        Text("What’s New in WiredDisplay")
                            .font(.wd(26, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(Brand.text)

                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(items) { item in
                                HStack(alignment: .top, spacing: 16) {
                                    Image(systemName: item.symbol)
                                        .font(.system(size: 24, weight: .medium))
                                        .foregroundStyle(Brand.iconGradient)
                                        .frame(width: 34, height: 34, alignment: .center)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.wd(15, weight: .semibold))
                                            .foregroundStyle(Brand.text)
                                        Text(item.detail)
                                            .font(.wd(14))
                                            .lineSpacing(2)
                                            .foregroundStyle(Brand.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }

                        Text("Version \(version) · All features run locally over USB-C or local Wi-Fi.")
                            .font(.wd(12.5))
                            .foregroundStyle(Brand.muted.opacity(0.85))
                            .padding(.top, 2)
                    }
                    .frame(maxWidth: 440, alignment: .leading)
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)

            Button(action: onContinue) {
                Text("Continue")
                    .font(.wd(16, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 36)
                    .frame(minWidth: 260, minHeight: 50)
                    .wdGlassCapsule(tint: Brand.blue, interactive: true, fallbackFill: Brand.blue, fallbackStroke: .clear)
            }
            .buttonStyle(PressedScaleButtonStyle())
            .hoverEffect(.lift)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Brand.bg : Color(uiColor: .systemBackground))
        .presentationCornerRadius(32)
    }
}

private struct OnboardingFeatureCard: View {
    let symbol: String
    let title: String
    let detail: String
    let gradient: LinearGradient
    let equalHeight: Bool
    var highlighted: Bool = false
    var badge: String? = nil
    /// Connection state colour on the status screen (orange waiting, green connected);
    /// nil keeps the brand blue used in onboarding.
    var mood: BackdropMood? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let isDark = colorScheme == .dark
        let hue = mood?.primaryGlow ?? Brand.cyan
        let accent = mood?.accent(dark: isDark) ?? Brand.signal
        VStack(alignment: .leading, spacing: 14) {
            // Native SF Symbol, hierarchical, in the connection state's colour (P1-173).
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(accent)
                .frame(height: 30, alignment: .leading)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.wd(17, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(Brand.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.wd(14, weight: .regular))
                    .lineSpacing(3)
                    .foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if equalHeight { Spacer(minLength: 4) }

            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.wd(11.5, weight: .medium))
                    .foregroundStyle(highlighted ? Brand.signal : Brand.soft)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        highlighted ? Brand.signal.opacity(0.14) : Brand.tileElevated,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            highlighted ? Brand.signal.opacity(0.45) : Brand.hair,
                            lineWidth: contrast == .increased ? 1.25 : 0.5
                        )
                    )
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: equalHeight ? .infinity : nil, alignment: .topLeading)
        // Liquid Glass tinted with the connection state; solid fallback for Reduce Transparency.
        .modifier(IPadHeaderStatusGlass(tintColor: hue, cornerRadius: 22, textSurface: true))
        .overlay {
            if highlighted {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Brand.signal.opacity(0.65), lineWidth: 1.25)
            }
        }
    }
}

/// Shown after a while without a Mac: covers both USB-C replug and Wi-Fi mode check, with a direct Reconnect action.
private struct ReplugHint: View {
    var onReconnect: () -> Void = {}
    var mood: BackdropMood = .waiting
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "cable.connector")
                .font(.system(size: 22, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(mood.accent(dark: isDark))
                .frame(width: 30)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Not connecting yet?")
                    .font(.wd(14, weight: .semibold))
                    .foregroundStyle(Brand.text)
                Text("Replug USB-C, or pick Auto/Wi-Fi in the Mac menu bar.")
                    .font(.wd(13))
                    .foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: onReconnect) {
                Label("Reconnect", systemImage: "arrow.clockwise")
                    .font(.wd(13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .wdGlassCapsule(tint: Brand.blue, interactive: true, fallbackFill: Brand.blue, fallbackStroke: .clear)
            }
            .buttonStyle(PressedScaleButtonStyle())
            .hoverEffect(.lift)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .modifier(IPadHeaderStatusGlass(tintColor: mood.primaryGlow, cornerRadius: 20, textSurface: true))
    }
}

private struct WaitingDot: View {
    var color: Color = Brand.signal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(color)
            .opacity(dim ? 0.35 : 1.0)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    dim = true
                }
            }
    }
}

// MARK: - Pairing

struct PairingScreen: View {
    let macName: String
    let code: String
    let answer: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                IconTile(symbol: "lock.shield.fill", size: 84)
                VStack(spacing: 8) {
                    Text("Pair with \(macName.isEmpty ? "this Mac" : "“\(macName)”")?")
                        .font(.wd(30, weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.text)
                        .multilineTextAlignment(.center)
                    Text("Check that the WiredDisplay menu on the Mac shows the same code.")
                        .font(.body)
                        .foregroundStyle(Brand.muted)
                        .multilineTextAlignment(.center)
                }
                CodeView(code: code)
                Label("A paired Mac shows its screen here and receives this iPad’s touch, keyboard and microphone input.",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Brand.muted)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 440)
                HStack(spacing: 14) {
                    Button { answer(false) } label: {
                        Text("Don’t Pair").foregroundStyle(Brand.text).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FilledButtonStyle(fill: Brand.tileElevated))
                    Button { answer(true) } label: {
                        Text("Pair").fontWeight(.semibold).foregroundStyle(.white).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FilledButtonStyle(fill: Brand.action))
                    .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: 440)
            }
            .padding(44)
            .frame(maxWidth: 600)
            .background(Brand.tile, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(Brand.hair))
            .padding(32)
            .frame(maxWidth: .infinity, minHeight: 500)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// "123 456" as two groups of digit cells.
private struct CodeView: View {
    let code: String

    var body: some View {
        let groups = code.split(separator: " ").map(String.init)
        HStack(spacing: 22) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                HStack(spacing: 8) {
                    ForEach(Array(group.enumerated()), id: \.offset) { _, digit in
                        Text(String(digit))
                            .font(.wd(44, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Brand.text)
                            .frame(width: 56, height: 72)
                            .background(Brand.tileElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Brand.blue.opacity(0.5)))
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code \(code)")
    }
}

// MARK: - Controls panel

struct SessionSummary: Equatable {
    var macName: String
    var streaming: Bool
    var activeTransport: String = "USB-C"
    var logicalSize: String?   // "1788 × 1340"
    var detail: String?        // "3180 × 2384 px · 60 Hz · HEVC"
    var framesShown: Int
    var framesDropped: Int
    var liveFPS: Int = 0
    var liveLatencyMs: Double? = nil
    var lastError: String? = nil
}

struct PairedMacRow: Identifiable, Equatable {
    var id: String { fingerprint }
    var name: String
    var fingerprint: String
}

/// What this iPad reports to the Mac (D-031), shown under "This iPad".
struct DeviceInfo: Equatable {
    var model: String
    var panel: String
    var pixelsPerInch: Int
    var maxRefreshHz: Int
    var hevcHardware: Bool
}

/// One-tap macOS shortcuts sent from the iPad Input tab (works without a hardware keyboard).
enum QuickAction: String, CaseIterable, Identifiable {
    case spotlight, missionControl, appSwitch, screenshot, dock, lockMac
    var id: String { rawValue }

    var title: String {
        switch self {
        case .spotlight: return "Spotlight"
        case .missionControl: return "Mission Control"
        case .appSwitch: return "Switch App"
        case .screenshot: return "Screenshot"
        case .dock: return "Show Dock"
        case .lockMac: return "Lock Mac"
        }
    }

    var symbol: String {
        switch self {
        case .spotlight: return "magnifyingglass"
        case .missionControl: return "rectangle.3.group"
        case .appSwitch: return "square.on.square"
        case .screenshot: return "camera.viewfinder"
        case .dock: return "dock.rectangle"
        case .lockMac: return "lock.fill"
        }
    }

    /// USB HID keyboard usages (page 0x07), pressed in order and released in reverse.
    var usages: [UInt16] {
        switch self {
        case .spotlight: return [0xE3, 0x2C]         // ⌘ Space
        case .missionControl: return [0xE0, 0x52]    // ⌃ ↑
        case .appSwitch: return [0xE3, 0x2B]         // ⌘ Tab
        case .screenshot: return [0xE3, 0xE1, 0x22]  // ⌘ ⇧ 5
        case .dock: return [0xE3, 0xE2, 0x07]        // ⌘ ⌥ D
        case .lockMac: return [0xE0, 0xE3, 0x14]     // ⌃ ⌘ Q
        }
    }
}

/// File-backed `Transferable` for `PhotosPicker` so large photos/videos stream from disk
/// instead of materializing 100+ MB into RAM (`Data.self`) and risking Jetsam OOM.
private struct PickedMediaFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let ext = received.file.pathExtension
            let name = ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)"
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("wd-pick-\(name)")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

struct ControlsContent: View {
    enum Tab: String, CaseIterable, Identifiable {
        case display, audio, camera, input, files, more
        var id: String { rawValue }
        var title: String {
            switch self {
            case .display: return "Display"
            case .audio: return "Audio"
            case .camera: return "Camera"
            case .input: return "Input"
            case .files: return "Files"
            case .more: return "More"
            }
        }
        var symbol: String {
            switch self {
            case .display: return "display"
            case .audio: return "speaker.wave.2"
            case .camera: return "video"
            case .input: return "pencil.and.scribble"
            case .files: return "paperplane"
            case .more: return "gearshape"
            }
        }
    }

    let summary: SessionSummary
    @Binding var displaySpace: Int
    @Binding var qualityPreset: Int
    @Binding var brightness: Double
    @Binding var showStatsHUD: Bool
    @Binding var speaker: Bool
    @Binding var microphone: Bool
    @Binding var camera: Bool
    @Binding var cameraCenterStage: Bool
    var cameraCenterStageSupported: Bool = false
    @Binding var macVolume: Double
    @Binding var macMuted: Bool
    @Binding var smoothGradients: Bool
    @Binding var remapControlShortcuts: Bool
    var metalRenderer: Binding<Bool>? = nil
    @Binding var pencilAction: PencilAction
    var quickAction: (QuickAction) -> Void = { _ in }
    var showKeyboard: () -> Void = {}
    var sleepMac: () -> Void = {}
    let pairedMacs: [PairedMacRow]
    let forgetPaired: () -> Void
    var onBiometricKeyChanged: ([UInt8]) -> Void = { _ in }
    var fileTransferStatus: String? = nil
    var fileTransferProgress: Double? = nil
    var lastReceivedFileURL: URL? = nil
    var onSendFile: (URL) -> Void = { _ in }
    var onSendTempFile: (URL, String) -> Void = { _, _ in }
    var onFileError: (String) -> Void = { _ in }
    let reconnect: () -> Void
    var close: () -> Void = {}
    var device: DeviceInfo? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var tab: Tab = .display

    private var isDark: Bool { colorScheme == .dark }
    private var panelDivider: Color { Color.primary.opacity(isDark ? 0.10 : 0.09) }
    @State private var confirmForget = false
    @State private var confirmSleep = false
    @State private var confirmRemoveBiometric = false
    @State private var showGestures = false
    @State private var showShortcuts = false
    @State private var showFileImporter = false
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var biometricFingerprint: String? = BiometricAuthKey.publicKey().map(BiometricAuthKey.fingerprint(of:))
    @State private var biometricError: String? = nil

    private static let photoDateFormatter = ISO8601DateFormatter()
    private static let qualityTitles = ["Balanced", "Pro", "Ultra"]
    private static let qualityDetails = [
        "4:2:0 while moving, 4:4:4 when still · 10-bit",
        "Lowest latency 4:2:0, zero lane switches · 10-bit",
        "1:1 4:4:4 colour on every frame · 10-bit",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 10)
            tabBar
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            Divider().overlay(panelDivider)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch tab {
                    case .display: displayTab
                    case .audio: audioTab
                    case .camera: cameraTab
                    case .input: inputTab
                    case .files: filesTab
                    case .more: moreTab
                    }
                }
                .padding(16)
            }
            Divider().overlay(panelDivider)
            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
    }

    // MARK: header, tabs, footer

    private var headerStatusTint: Color {
        if summary.streaming {
            return Color(red: 0.44, green: 0.78, blue: 0.16)   // matches lime-green Connected icon
        }
        if let err = summary.lastError, !err.isEmpty {
            return Color(red: 0.24, green: 0.38, blue: 0.46)   // matches slate-teal No Connection icon
        }
        return Color(red: 0.96, green: 0.62, blue: 0.08)       // matches warm amber Waiting icon
    }

    private var headerStatusAsset: String {
        if summary.streaming { return "StatusIconConnected" }
        if let err = summary.lastError, !err.isEmpty { return "StatusIconNoConnection" }
        return "StatusIconWaiting"
    }

    private var header: some View {
        HStack(spacing: 12) {
            IconTile(assetName: headerStatusAsset, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(summary.macName.isEmpty ? "WiredDisplay" : summary.macName)
                    .font(.headline)
                    .lineLimit(1)
                StatusPill(streaming: summary.streaming, transport: summary.activeTransport)
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.wd(12, weight: .bold))
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(isDark ? 0.14 : 0.08), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressedScaleButtonStyle())
            .hoverEffect(.highlight)
            .accessibilityLabel("Close controls")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .modifier(IPadHeaderStatusGlass(tintColor: headerStatusTint))
    }

    private var tabBar: some View {
        ViewThatFits(in: .horizontal) {
            tabBarRow(minWidth: 48, flexible: true)
            ScrollView(.horizontal, showsIndicators: false) {
                tabBarRow(minWidth: 54, flexible: false)
            }
        }
    }

    private func tabBarRow(minWidth: CGFloat, flexible: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases) { item in
                let selected = tab == item
                Button { tab = item } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol)
                            .font(.wd(14, weight: selected ? .semibold : .regular))
                        Text(item.title)
                            .font(.wd(11, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(selected ? (isDark ? Color.white : Brand.deepBlue) : Color.primary.opacity(0.68))
                    .frame(minWidth: minWidth, maxWidth: flexible ? .infinity : nil, minHeight: 44)
                    .padding(.horizontal, flexible ? 2 : 6)
                    .padding(.vertical, 6)
                    .background(
                        selected
                            ? Brand.blue.opacity(isDark ? 0.28 : 0.14)
                            : (isDark ? Color.white.opacity(0.05) : Color.white.opacity(0.55)),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                selected ? Brand.blue.opacity(isDark ? 0.60 : 0.38) : Brand.hair,
                                lineWidth: selected ? 1 : 0.5
                            )
                    )
                }
                .buttonStyle(PressedScaleButtonStyle())
                .hoverEffect(.highlight)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var footer: some View {
        Button(action: reconnect) {
            Label("Reconnect", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .wdGlassCapsule(tint: Brand.action, interactive: true, fallbackFill: Brand.action, fallbackStroke: .clear)
        }
        .buttonStyle(PressedScaleButtonStyle())
        .hoverEffect(.lift)
    }

    // MARK: tabs

    private var displayTab: some View {
        Group {
            if let size = summary.logicalSize {
                card {
                    InfoRow(symbol: "rectangle.on.rectangle", title: "Looks like \(size)", value: nil)
                    if let detail = summary.detail {
                        InfoRow(symbol: "dial.medium", title: detail, value: nil, secondary: true)
                    }
                    if summary.streaming {
                        let fpsText = summary.liveFPS > 0 ? "\(summary.liveFPS) fps" : "--"
                        let latText = summary.liveLatencyMs.map { String(format: " · %.1f ms", $0) } ?? ""
                        InfoRow(symbol: "speedometer", title: "Live stream",
                                value: "\(fpsText)\(latText)", secondary: true)
                    }
                }
            }
            card("Display Space") {
                Picker("Display Space", selection: $displaySpace) {
                    Text("Default").tag(0)
                    Text("More").tag(1)
                    Text("Most").tag(2)
                }
                .pickerStyle(.segmented)
                .disabled(!summary.streaming)
                Text("Adjusts macOS UI scaling on this iPad.")
                    .font(.caption).foregroundStyle(Brand.secondaryText)
            }
            card("Quality") {
                Picker("Quality", selection: $qualityPreset) {
                    ForEach(0..<Self.qualityTitles.count, id: \.self) { idx in
                        Text(Self.qualityTitles[idx]).tag(idx)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!summary.streaming)
                if Self.qualityDetails.indices.contains(qualityPreset) {
                    Text(Self.qualityDetails[qualityPreset])
                        .font(.caption).foregroundStyle(Brand.secondaryText)
                }
            }
            card("Brightness") {
                HStack(spacing: 10) {
                    Image(systemName: "sun.min.fill")
                        .font(.caption)
                        .foregroundStyle(Brand.secondaryText)
                    Slider(value: $brightness, in: 0...1)
                        .tint(Brand.blue)
                    Image(systemName: "sun.max.fill")
                        .font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.85))
                    Text("\(Int((brightness * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Brand.secondaryText)
                        .frame(width: 34, alignment: .trailing)
                }
            }
            card("Renderer & HUD") {
                ToggleRow(symbol: "gauge.with.dots.needle.67percent", title: "Live stats HUD",
                          detail: "Show FPS and latency in the corner.", isOn: $showStatsHUD)
                if let metalRenderer {
                    Divider().overlay(panelDivider)
                    ToggleRow(symbol: "bolt.horizontal", title: "Metal renderer",
                              detail: "Lower latency GPU path.", isOn: metalRenderer)
                    if !metalRenderer.wrappedValue {
                        Divider().overlay(panelDivider)
                        ToggleRow(symbol: "circle.lefthalf.filled", title: "Smooth gradients",
                                  detail: "GPU dithering for the system video layer.", isOn: $smoothGradients)
                    }
                } else {
                    Divider().overlay(panelDivider)
                    ToggleRow(symbol: "circle.lefthalf.filled", title: "Smooth gradients",
                              detail: "GPU dithering against banding.", isOn: $smoothGradients)
                }
            }
        }
    }

    private var audioTab: some View {
        Group {
            card("Mac Volume") {
                HStack(spacing: 10) {
                    Button { macMuted.toggle() } label: {
                        Image(systemName: macMuted || macVolume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(macMuted ? Color.orange : Color.primary)
                            .frame(width: 32, height: 32)
                            .background((macMuted ? Color.orange.opacity(0.2) : Color.primary.opacity(isDark ? 0.12 : 0.08)), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressedScaleButtonStyle())
                    .hoverEffect(.highlight)
                    .disabled(!summary.streaming)
                    .accessibilityLabel(macMuted ? "Unmute Mac" : "Mute Mac")
                    Slider(value: $macVolume, in: 0...1)
                        .tint(macMuted ? .secondary : Brand.blue)
                        .disabled(!summary.streaming)
                    Text(macMuted ? "Mute" : "\(Int((macVolume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(macMuted ? Brand.warn : Brand.secondaryText)
                        .frame(width: 36, alignment: .trailing)
                }
            }
            card("iPad Audio") {
                ToggleRow(symbol: "speaker.wave.2.fill", title: "Mac audio on iPad",
                          detail: "Plays Mac sound through this iPad.", isOn: $speaker)
                Divider().overlay(panelDivider)
                ToggleRow(symbol: "mic.fill", title: "iPad microphone to Mac",
                          detail: "Uses echo cancellation while active.", isOn: $microphone)
                if microphone {
                    Label("Mic on: select “iPad Microphone” in macOS Sound settings", systemImage: "waveform")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Brand.secondaryText)
                        .padding(.leading, 34)
                }
                if let error = summary.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Brand.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            card {
                Label("Tip: turn on “Play on Mac speakers too” in the Mac menu bar to use both speakers together with sync & balance.",
                      systemImage: "hifispeaker.2")
                    .font(.caption)
                    .foregroundStyle(Brand.secondaryText)
            }
        }
    }

    private var cameraTab: some View {
        Group {
            card("iPad Camera") {
                ToggleRow(symbol: "video.fill", title: "iPad camera to Mac",
                          detail: "Sends front camera (1080p) as a Mac webcam.", isOn: $camera)
                if camera {
                    // The iPad cannot see whether the Mac receives frames, so this is an instruction, not "Live" (audit 2026-11-29 #5).
                    Label("Camera on: select “OBS Virtual Camera” in your Mac video app", systemImage: "camera.metering.center.weighted")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Brand.secondaryText)
                        .padding(.leading, 34)
                    if cameraCenterStageSupported {
                        Divider().overlay(panelDivider)
                        ToggleRow(symbol: "person.and.background.dotted", title: "Center Stage",
                                  detail: "Keeps you centered in the frame as you move", isOn: $cameraCenterStage)
                    }
                }
                if let error = summary.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Brand.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            card {
                Label("On the Mac, pick “OBS Virtual Camera” as the camera in your video app, such as Google Meet. OBS Studio does not need to stay open.",
                      systemImage: "video.badge.checkmark")
                    .font(.caption)
                    .foregroundStyle(Brand.secondaryText)
            }
        }
    }

    private var inputTab: some View {
        Group {
            card("On-Screen Keyboard") {
                Button(action: showKeyboard) {
                    Label("Show Keyboard", systemImage: "keyboard.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? Color.white : Brand.deepBlue)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Brand.blue.opacity(isDark ? 0.28 : 0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Brand.blue.opacity(isDark ? 0.60 : 0.35), lineWidth: 0.75))
                }
                .buttonStyle(PressedScaleButtonStyle())
                .disabled(!summary.streaming)
                .opacity(summary.streaming ? 1 : 0.45)
                Text("Includes Esc, Tab, and arrow keys for typing without a hardware keyboard.")
                    .font(.caption).foregroundStyle(Brand.secondaryText)
            }
            card("Quick Actions") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(QuickAction.allCases) { action in
                        Button { quickAction(action) } label: {
                            VStack(spacing: 5) {
                                Image(systemName: action.symbol)
                                    .font(.wd(15, weight: .medium))
                                Text(action.title)
                                    .font(.wd(11, weight: .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                            }
                            .foregroundStyle(Color.primary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                            .background(Color.primary.opacity(isDark ? 0.08 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Brand.hair, lineWidth: 0.5))
                        }
                        .buttonStyle(PressedScaleButtonStyle())
                        .hoverEffect(.highlight)
                        .disabled(!summary.streaming)
                        .opacity(summary.streaming ? 1 : 0.45)
                    }
                }
                Divider().overlay(panelDivider)
                Button { confirmSleep = true } label: {
                    Label("Sleep Mac", systemImage: "moon.zzz.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDark ? Color.white : Color.indigo)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.indigo.opacity(isDark ? 0.32 : 0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.indigo.opacity(isDark ? 0.65 : 0.35), lineWidth: 0.75))
                }
                .buttonStyle(PressedScaleButtonStyle())
                .disabled(!summary.streaming)
                .opacity(summary.streaming ? 1 : 0.45)
                .confirmationDialog("Put Mac to sleep?", isPresented: $confirmSleep) {
                    Button("Sleep Mac", role: .destructive, action: sleepMac)
                } message: {
                    Text("USB display will disconnect until the Mac is woken from a keyboard, power button, or Wake-on-LAN.")
                }
            }
            card("Apple Pencil") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Double-tap / Squeeze")
                        .font(.subheadline.weight(.medium))
                    Picker("Apple Pencil action", selection: $pencilAction) {
                        ForEach(PencilAction.allCases, id: \.self) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Direct click, drag, hover, pressure sensitivity, and palm rejection are always active.")
                        .font(.caption).foregroundStyle(Brand.secondaryText)
                }
            }
            card {
                ToggleRow(symbol: "command", title: "Control as Command shortcuts",
                          detail: "Remaps ⌃Tab, ⌃Space, and ⌃H to ⌘. Turn off for raw Control in Terminal or IDEs.",
                          isOn: $remapControlShortcuts)
                Divider().overlay(panelDivider)
                DisclosureGroup(isExpanded: $showShortcuts) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Use Control instead of Command for shortcuts iPadOS reserves:")
                            .font(.caption).foregroundStyle(Brand.secondaryText)
                        ShortcutRow(keys: "⌃ Tab", mac: "⌘ Tab", action: "Switch apps")
                        ShortcutRow(keys: "⌃ `", mac: "⌘ `", action: "App windows")
                        ShortcutRow(keys: "⌃ Space", mac: "⌘ Space", action: "Spotlight")
                        ShortcutRow(keys: "⌃ H", mac: "⌘ H", action: "Hide app")
                        ShortcutRow(keys: "⌃ ⌥ D", mac: "⌘ ⌥ D", action: "Dock")
                        ShortcutRow(keys: "⌃ ⌥ ⎋", mac: "⌘ ⌥ ⎋", action: "Force Quit")
                        ShortcutRow(keys: "⌃ ⇧ 3/4/5", mac: "⌘ ⇧ 3/4/5", action: "Screenshot")
                    }
                    .padding(.top, 8)
                } label: {
                    Label("Keyboard shortcuts", systemImage: "keyboard").font(.subheadline.weight(.medium))
                }
                .tint(.primary)
                Divider().overlay(panelDivider)
                DisclosureGroup(isExpanded: $showGestures) {
                    VStack(alignment: .leading, spacing: 8) {
                        GestureRow(symbol: "hand.tap", gesture: "Tap", action: "Click")
                        GestureRow(symbol: "hand.draw", gesture: "Drag", action: "Scroll")
                        GestureRow(symbol: "hand.point.up.left", gesture: "Hold, then drag", action: "Select · move")
                        GestureRow(symbol: "hand.tap", gesture: "Two-finger tap", action: "Right click")
                        GestureRow(symbol: "arrow.up.left.and.arrow.down.right", gesture: "Pinch / Rotate", action: "Zoom · rotate")
                        GestureRow(symbol: "hand.pinch", gesture: "Three-finger pinch", action: "Copy · paste")
                        GestureRow(symbol: "arrow.uturn.backward", gesture: "Three-finger swipe", action: "Undo · redo")
                    }
                    .padding(.top, 8)
                } label: {
                    Label("Touch gestures", systemImage: "hand.raised.fingers.spread").font(.subheadline.weight(.medium))
                }
                .tint(.primary)
            }
            Text("Requires “Allow Input from iPad” in the Mac menu bar.")
                .font(.caption).foregroundStyle(Brand.secondaryText)
                .padding(.horizontal, 4)
        }
    }

    private var filesTab: some View {
        Group {
            card("Send to Mac") {
                HStack(spacing: 10) {
                    Button { showFileImporter = true } label: {
                        Label("File…", systemImage: "doc.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDark ? Color.white : Brand.deepBlue)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Brand.blue.opacity(isDark ? 0.28 : 0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Brand.blue.opacity(isDark ? 0.60 : 0.35), lineWidth: 0.75))
                    }
                    .buttonStyle(PressedScaleButtonStyle())
                    .disabled(!summary.streaming)
                    .opacity(summary.streaming ? 1 : 0.45)
                    .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
                        if case .success(let url) = result {
                            onSendFile(url)
                        }
                    }

                    PhotosPicker(selection: $selectedPhoto, matching: .any(of: [.images, .videos])) {
                        Label("Photos…", systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDark ? Color.white : Brand.deepBlue)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Brand.blue.opacity(isDark ? 0.28 : 0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Brand.blue.opacity(isDark ? 0.60 : 0.35), lineWidth: 0.75))
                    }
                    .buttonStyle(PressedScaleButtonStyle())
                    .disabled(!summary.streaming)
                    .opacity(summary.streaming ? 1 : 0.45)
                    .onChange(of: selectedPhoto) { _, item in
                        guard let item else { return }
                        Task {
                            defer { selectedPhoto = nil }
                            do {
                                guard let picked = try await item.loadTransferable(type: PickedMediaFile.self) else {
                                    onFileError("Could not load selected photo or video.")
                                    return
                                }
                                let ext = picked.url.pathExtension.isEmpty
                                    ? (item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
                                    : picked.url.pathExtension
                                let stamp = Self.photoDateFormatter.string(from: Date())
                                    .replacingOccurrences(of: ":", with: "-")
                                    .replacingOccurrences(of: "T", with: "_")
                                    .replacingOccurrences(of: "Z", with: "")
                                let isVideo = item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) })
                                let prefix = isVideo ? "Video" : "Photo"
                                onSendTempFile(picked.url, "\(prefix)-\(stamp).\(ext)")
                            } catch {
                                onFileError(error.localizedDescription)
                            }
                        }
                    }
                }
                if let progress = fileTransferProgress {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(fileTransferStatus ?? "Transferring…")
                                .font(.caption)
                                .foregroundStyle(Brand.secondaryText)
                                .lineLimit(1)
                            Spacer()
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(Brand.secondaryText)
                        }
                        ProgressView(value: progress, total: 1.0)
                            .progressViewStyle(.linear)
                            .tint(Brand.blue)
                    }
                } else if let status = fileTransferStatus {
                    let isSuccess = status.hasPrefix("Sent ") || status.hasPrefix("Received ")
                    Label {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(Brand.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: isSuccess ? "checkmark.circle.fill" : "info.circle")
                            .font(.caption)
                            .foregroundStyle(isSuccess ? Color.green : Brand.secondaryText)
                    }
                } else {
                    Text("Send files, photos, or videos up to 100 MB directly to ~/Downloads/WiredDisplay on your Mac.")
                        .font(.caption)
                        .foregroundStyle(Brand.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            card("Received from Mac") {
                if let url = lastReceivedFileURL {
                    InfoRow(symbol: "doc.fill", title: url.lastPathComponent, value: "Ready")
                    Divider().overlay(panelDivider)
                    ShareLink(item: url) {
                        Label("Save / Share \(url.lastPathComponent)", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 38)
                    }
                } else {
                    Text("Files sent from your Mac will appear here so you can open or save them immediately.")
                        .font(.caption)
                        .foregroundStyle(Brand.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var moreTab: some View {
        let bioKind = BiometricAuthKey.biometryKind
        return Group {
            card("Mac \(bioKind.label) Auth") {
                if let fp = biometricFingerprint {
                    InfoRow(symbol: bioKind.symbol, title: "\(bioKind.label) enrolled", value: String(fp.prefix(8)))
                    Text("Approve sudo or Mac Lock Screen using \(bioKind.label). Open Touch ID & Security in the Mac menu bar and click Install / Repair… to link this key.")
                        .font(.caption).foregroundStyle(Brand.secondaryText)
                    Divider().overlay(panelDivider)
                    HStack(spacing: 12) {
                        Button("Re-enroll Key") {
                            do {
                                let pub = try BiometricAuthKey.enroll()
                                biometricFingerprint = BiometricAuthKey.fingerprint(of: pub)
                                biometricError = nil
                                onBiometricKeyChanged(pub)
                            } catch {
                                biometricError = error.localizedDescription
                            }
                        }
                        .font(.subheadline)
                        Spacer()
                        Button("Remove…", role: .destructive) {
                            confirmRemoveBiometric = true
                        }
                        .font(.subheadline)
                        .confirmationDialog("Remove \(bioKind.label) key?", isPresented: $confirmRemoveBiometric) {
                            Button("Remove Key", role: .destructive) {
                                BiometricAuthKey.delete()
                                biometricFingerprint = nil
                                biometricError = nil
                            }
                        } message: {
                            Text("sudo and Lock Screen approval from this iPad will stop working until you enroll a new key and re-install on the Mac.")
                        }
                    }
                } else {
                    Text("Use this iPad’s \(bioKind.label) (Secure Enclave) to approve sudo and unlock your Mac without storing your Mac password.")
                        .font(.caption).foregroundStyle(Brand.secondaryText)
                    Button {
                        do {
                            let pub = try BiometricAuthKey.enroll()
                            biometricFingerprint = BiometricAuthKey.fingerprint(of: pub)
                            biometricError = nil
                            onBiometricKeyChanged(pub)
                        } catch {
                            biometricError = error.localizedDescription
                        }
                    } label: {
                        Label("Enroll \(bioKind.label) Key", systemImage: bioKind.symbol)
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(bioKind == .unavailable)
                }
                if let err = biometricError {
                    Text(err).font(.caption).foregroundStyle(Brand.warn)
                }
            }
            card("Paired Macs") {
                if pairedMacs.isEmpty {
                    InfoRow(symbol: "lock.open", title: "No paired Mac", value: nil, secondary: true)
                } else {
                    ForEach(pairedMacs) { mac in
                        InfoRow(symbol: "lock.shield.fill", title: mac.name, value: String(mac.fingerprint.prefix(8)))
                    }
                    Divider().overlay(panelDivider)
                    Button("Forget Paired Macs…", role: .destructive) { confirmForget = true }
                        .font(.subheadline)
                        .confirmationDialog("Forget all paired Macs?", isPresented: $confirmForget) {
                            Button("Forget", role: .destructive, action: forgetPaired)
                        } message: {
                            Text("The next Mac that connects must be paired again with a code.")
                        }
                }
            }
            if let device {
                card("This iPad") {
                    InfoRow(symbol: "ipad.landscape", title: "Model", value: device.model, secondary: true)
                    InfoRow(symbol: "square.resize", title: "Panel", value: device.panel, secondary: true)
                    InfoRow(symbol: "circle.grid.3x3", title: "Density", value: "\(device.pixelsPerInch) ppi", secondary: true)
                    InfoRow(symbol: "gauge.with.dots.needle.67percent", title: "Max refresh", value: "\(device.maxRefreshHz) Hz", secondary: true)
                    InfoRow(symbol: "film", title: "HEVC hardware", value: device.hevcHardware ? "Yes" : "No", secondary: true)
                }
            }
        }
    }

    private func card<Content: View>(_ title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.secondaryText)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isDark ? Color.white.opacity(0.06) : Color.white.opacity(0.68),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isDark ? Color.white.opacity(0.09) : Brand.hair, lineWidth: 0.5)
                )
        }
    }
}

private struct StatusPill: View {
    let streaming: Bool
    let transport: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(streaming ? Color.green : Color.secondary).frame(width: 6, height: 6)
            Text(streaming ? "Streaming over \(transport)" : "Not connected")
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background((streaming ? Color.green : Color.secondary).opacity(0.16), in: Capsule())
        .foregroundStyle(streaming ? Color.primary : Color.secondary)
    }
}

private struct InfoRow: View {
    let symbol: String
    let title: String
    let value: String?
    var secondary = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(secondary ? Brand.secondaryText : Color.primary)
                .frame(width: 22)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(secondary ? Brand.secondaryText : Color.primary)
            Spacer(minLength: 8)
            if let value {
                Text(value).font(.caption.monospacedDigit()).foregroundStyle(Brand.secondaryText)
            }
        }
    }
}

private struct ToggleRow: View {
    let symbol: String
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Brand.secondaryText) }
                }
            }
        }
        .toggleStyle(.switch)
        .tint(Brand.blue)
    }
}

private struct GestureRow: View {
    let symbol: String
    let gesture: String
    let action: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(Color.primary.opacity(0.85))
                .frame(width: 20)
            Text(gesture).font(.caption)
            Spacer(minLength: 8)
            Text(action).font(.caption.weight(.medium)).foregroundStyle(Brand.secondaryText)
        }
    }
}

private struct ShortcutRow: View {
    let keys: String
    let mac: String
    let action: String

    var body: some View {
        HStack(spacing: 8) {
            Text(keys).font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Brand.secondaryText)
            Text(mac).font(.caption.monospaced()).foregroundStyle(Brand.secondaryText)
            Spacer(minLength: 6)
            Text(action).font(.caption.weight(.medium))
        }
    }
}

/// Compact optional live stream stats pill (FPS, latency, codec).
struct StatsHUD: View {
    let fps: Int
    let latencyMs: Double?
    let codec: String?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(Color.green).frame(width: 6, height: 6)
            Text("\(fps) fps")
                .font(.caption.monospacedDigit().weight(.semibold))
            if let latencyMs {
                Text(String(format: "· %.1f ms", latencyMs))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
            if let codec {
                Text("· \(codec)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .wdGlassCapsule(
            tint: Color(red: 0.06, green: 0.09, blue: 0.14).opacity(0.35),
            interactive: false,
            fallbackFill: reduceTransparency ? Color(red: 0.11, green: 0.13, blue: 0.17) : Color.black.opacity(0.55),
            fallbackStroke: .white.opacity(contrast == .increased ? 0.45 : 0.12)
        )
        .environment(\.colorScheme, .dark)
    }
}

/// Brief indicator when the Mac changes the iPad's brightness (D-033).
struct BrightnessHUD: View {
    let value: Float
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: value < 0.5 ? "sun.min.fill" : "sun.max.fill")
                .foregroundStyle(.white)
            GeometryReader { proxy in
                Capsule().fill(.white.opacity(0.24))
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white).frame(width: proxy.size.width * CGFloat(value))
                    }
            }
            .frame(width: 180, height: 6)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .wdGlassCapsule(
            tint: Color(red: 0.06, green: 0.09, blue: 0.14).opacity(0.35),
            interactive: false,
            fallbackFill: reduceTransparency ? Color(red: 0.11, green: 0.13, blue: 0.17) : Color.black.opacity(0.55),
            fallbackStroke: .white.opacity(contrast == .increased ? 0.45 : 0.12)
        )
        .environment(\.colorScheme, .dark)
    }
}

/// Floating Liquid Glass controls button; adapts to Light/Dark home screens and dims subtly while streaming.
struct ControlsButton: View {
    /// The button with its padding, for placing it.
    static let footprint: CGFloat = 76
    let streaming: Bool
    /// Untouched for a while during streaming: subtle yet still discoverable and tappable.
    var resting = false
    let action: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let restOpacity: Double = (reduceTransparency || contrast == .increased) ? 0.70 : 0.30
        Button(action: action) {
            let glyph = Image(systemName: "slider.horizontal.3")
                .font(.wd(17, weight: .semibold))
                .foregroundStyle(streaming ? AnyShapeStyle(.white) : AnyShapeStyle(Brand.text))
                .frame(width: 46, height: 46)

            Group {
                if #available(iOS 26.0, *), !reduceTransparency {
                    if streaming {
                        glyph.glassEffect(.clear.interactive(), in: .circle)
                    } else {
                        glyph.glassEffect(.regular.interactive(), in: .circle)
                    }
                } else {
                    glyph
                        .background(
                            streaming
                                ? (reduceTransparency ? Color(red: 0.11, green: 0.13, blue: 0.17) : .black.opacity(0.45))
                                : Brand.tile,
                            in: Circle()
                        )
                        .overlay(
                            Circle().strokeBorder(
                                streaming ? .white.opacity(contrast == .increased ? 0.55 : 0.20) : Brand.hair,
                                lineWidth: contrast == .increased ? 1.25 : 0.5
                            )
                        )
                }
            }
            .opacity(!streaming ? 1 : resting ? restOpacity : 0.72)
        }
        .buttonStyle(PressedScaleButtonStyle())
        .hoverEffect(.lift)
        .padding(15)
        .accessibilityLabel("Session controls")
    }
}

/// Subtle tactile press feedback for custom SwiftUI buttons (HIG Buttons › Best practices),
/// honoring Reduce Motion.
struct PressedScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            // Down follows the finger at once; release springs back (P1-171).
            .animation(reduceMotion ? nil : (configuration.isPressed ? .spring(duration: 0.12, bounce: 0)
                                                                      : .spring(duration: 0.3, bounce: 0.25)),
                       value: configuration.isPressed)
    }
}

/// Solid, full-width capsule button with white text; the same on every
/// platform and appearance (system prominent styles can render grey).
struct FilledButtonStyle: ButtonStyle {
    let fill: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Warp into the Mac (P1-172)

/// Hyperspace jump into the Mac, in the Connected backdrop's greens: hundreds of thin
/// streaks seen in perspective (short and dim near the dark centre, long and bright toward
/// the edges), a few "hot" streaks with a white core and a coloured bloom, additive light
/// on a near-black field. Runs once per fresh connection, after the Connected text has been
/// read and the Mac's first picture is ready. Never shown with Reduce Motion.
struct WarpTunnel: View {
    /// When the Connected screen started to clear: one clock drives the whole hand-off.
    let start: Date
    /// Vanishing point: the hero icon everything is drawn into, the warp bursts out of, and the
    /// desktop grows from.
    var origin: UnitPoint = .center

    private struct Streak {
        let angle: Double, lateral: Double, z0: Double, speed: Double
        let hot: Bool, colour: Int
    }
    private struct Mote {
        let angle: Double, radius: Double, delay: Double, colour: Int
    }

    private static let palette: [Color] = [
        Color(red: 0.70, green: 1.00, blue: 0.80),   // mint
        BackdropMood.connected.primaryGlow,           // connected green
        BackdropMood.connected.secondaryGlow,         // emerald
        Color(red: 0.22, green: 0.86, blue: 0.74),   // teal
        Color(red: 0.86, green: 1.00, blue: 0.90),   // pale
    ]
    private static let field = Color(red: 0.008, green: 0.035, blue: 0.028)

    private static func generator(_ seed0: UInt64) -> () -> Double {
        var seed = seed0
        return {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
    }

    /// Fixed pseudo-random fields: every warp looks the same and nothing is allocated per frame.
    private static let streaks: [Streak] = {
        let next = generator(0x5EED_CAFE)
        return (0..<640).map { _ in
            Streak(angle: next() * 2 * .pi,
                   lateral: 0.06 + pow(next(), 0.7) * 1.1,
                   z0: 0.5 + next() * 4.0,
                   speed: 0.8 + next() * 0.6,
                   hot: next() < 0.07,
                   colour: Int(next() * 5) % 5)
        }
    }()
    private static let motes: [Mote] = {
        let next = generator(0xD157_A11)
        return (0..<170).map { _ in
            Mote(angle: next() * 2 * .pi, radius: 0.3 + next() * 0.75,
                 delay: next() * 0.12, colour: Int(next() * 5) % 5)
        }
    }()

    // Choreography, seconds from `start` (P1-172).
    private static let intakeStart = 0.03, intakeLength = 0.21
    private static let fieldFrom = 0.25
    private static let starsFrom = 0.32
    static let jump = 0.44
    static let end = 1.30
    static let emergeFrom = 0.74, emergeLength = 0.55

    /// `timingCurve(0.6, 0, 0.15, 1)`, the desktop's growth, evaluated here so the zoom trails
    /// sit exactly where the desktop was a few frames ago.
    static func emergeScale(at e: Double) -> Double {
        let x = min(max((e - emergeFrom) / emergeLength, 0), 1)
        func bez(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
        }
        var t = x
        for _ in 0..<8 {   // solve bez_x(t) = x
            let f = bez(t, 0.6, 0.15) - x
            let d = 3 * (1 - t) * (1 - t) * 0.6 + 6 * (1 - t) * t * (0.15 - 0.6) + 3 * t * t * (1 - 0.15)
            if abs(d) < 1e-6 { break }
            t = min(max(t - f / d, 0), 1)
        }
        return 0.06 + 0.94 * bez(t, 0, 1)
    }

    var body: some View {
        TimelineView(.animation) { context in
            let e = max(context.date.timeIntervalSince(start), 0)
            Canvas { gc, size in
                let center = CGPoint(x: size.width * origin.x, y: size.height * origin.y)
                let reach = max(hypot(center.x, center.y), hypot(size.width - center.x, center.y),
                                hypot(center.x, size.height - center.y),
                                hypot(size.width - center.x, size.height - center.y))
                let focal = 0.42 * hypot(size.width, size.height) / 2
                let fadeOut = e < Self.end - 0.12 ? 1 : max(0, (Self.end - e) / 0.12)

                // The green room darkens into empty space as the last of it is drawn in.
                let fieldIn = min(max((e - Self.fieldFrom) / (Self.jump - Self.fieldFrom), 0), 1)
                gc.fill(Path(CGRect(origin: .zero, size: size)),
                        with: .color(Self.field.opacity(0.94 * fieldIn * fieldIn)))
                gc.blendMode = .plusLighter

                // (2) Intake: motes of the backdrop's light stream into the icon, speeding up,
                // their smear lengthening with speed, gone as they arrive.
                if e < Self.jump {
                    for m in Self.motes {
                        let p = (e - Self.intakeStart - m.delay) / Self.intakeLength
                        guard p > 0, p < 1 else { continue }
                        let q = p * p * p                       // easeIn
                        let r0 = m.radius * reach
                        let head = r0 * (1 - q)
                        let tail = min(r0, head + r0 * (0.04 + 0.5 * p * p))
                        let dx = cos(m.angle), dy = sin(m.angle)
                        let h = CGPoint(x: center.x + dx * head, y: center.y + dy * head)
                        let t = CGPoint(x: center.x + dx * tail, y: center.y + dy * tail)
                        var path = Path(); path.move(to: t); path.addLine(to: h)
                        let a = min(p * 4, 1) * (1 - q) * 0.8
                        let c = Self.palette[m.colour]
                        gc.stroke(path, with: .linearGradient(
                            Gradient(colors: [c.opacity(0), c.opacity(a)]), startPoint: t, endPoint: h),
                                  style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    }
                }

                // (1)+(4) Stars hang still, then stretch into streaks at the jump; the camera
                // speeds up and brakes (velocity ∝ 1 − cos), and the smear follows the speed.
                if e >= Self.starsFrom {
                    let u = min(max((e - Self.jump) / (Self.end - Self.jump), 0), 1)
                    let travel = 2.2 * (u - sin(2 * .pi * u) / (2 * .pi))
                    let speed = (1 - cos(2 * .pi * u)) / 2       // 0 … 1 … 0
                    let blur = 0.004 + 1.25 * speed
                    let starIn = min((e - Self.starsFrom) / 0.06, 1)

                    for s in Self.streaks {
                        let z = s.z0 - travel * s.speed
                        guard z > 0.06 else { continue }           // passed the camera
                        let head = focal * s.lateral / z
                        let tail = head / (1 + blur)
                        guard tail < reach * 1.05 else { continue }
                        let dx = cos(s.angle), dy = sin(s.angle)
                        let tailPt = CGPoint(x: center.x + dx * tail, y: center.y + dy * tail)
                        let headPt = CGPoint(x: center.x + dx * head, y: center.y + dy * head)
                        var path = Path()
                        path.move(to: tailPt)
                        path.addLine(to: headPt)
                        // Bright at the head, fading to nothing at the tail: a smear, not a rod.
                        func smear(_ c: Color, _ a: Double) -> GraphicsContext.Shading {
                            .linearGradient(Gradient(stops: [.init(color: c.opacity(0), location: 0),
                                                             .init(color: c.opacity(a * 0.55), location: 0.6),
                                                             .init(color: c.opacity(a), location: 1)]),
                                            startPoint: tailPt, endPoint: headPt)
                        }
                        let near = min(1.3 / z, 1)                  // far streaks stay dim and thin
                        let alpha = starIn * fadeOut * near
                        let width = min(0.5 + 1.1 / z, 3.2)
                        let colour = Self.palette[s.colour]
                        if s.hot {
                            gc.stroke(path, with: smear(colour, 0.28 * alpha),
                                      style: StrokeStyle(lineWidth: width * 5, lineCap: .round))
                            gc.stroke(path, with: smear(colour, 0.55 * alpha),
                                      style: StrokeStyle(lineWidth: width * 2.2, lineCap: .round))
                            gc.stroke(path, with: smear(Color.white, 0.9 * alpha),
                                      style: StrokeStyle(lineWidth: width * 0.9, lineCap: .round))
                        } else {
                            gc.stroke(path, with: smear(colour, 0.85 * alpha),
                                      style: StrokeStyle(lineWidth: width, lineCap: .round))
                        }
                    }
                }

                // (3) The jump: a flash and a thin shockwave ring from the collapsed icon.
                let j = e - Self.jump
                if j >= 0, j < 0.28 {
                    let f = max(0, 1 - j / 0.18)
                    if f > 0 {
                        let r = 30 + 320 * (j / 0.18)
                        gc.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                                with: .radialGradient(Gradient(colors: [Color.white.opacity(0.95 * f),
                                                                        BackdropMood.connected.primaryGlow.opacity(0.55 * f),
                                                                        .clear]),
                                                      center: center, startRadius: 0, endRadius: r))
                    }
                    let k = j / 0.28
                    let ring = 1 - (1 - k) * (1 - k) * (1 - k)      // easeOut
                    let rr = 20 + ring * reach * 0.75
                    gc.stroke(Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: 2 * rr, height: 2 * rr)),
                              with: .color(Self.palette[0].opacity(0.7 * (1 - k))),
                              lineWidth: 3.5 * (1 - k) + 0.5)
                }

                // Desktop motion blur: where the window was over the last ~80 ms, as soft
                // translucent layers in a blurred pass, so it reads as a zoom smear, not outlines.
                if e > Self.emergeFrom, e < Self.emergeFrom + Self.emergeLength {
                    let now = Self.emergeScale(at: e)
                    gc.drawLayer { layer in
                        layer.addFilter(.blur(radius: 10 + 18 * now))
                        for i in 1...10 {
                            let sc = Self.emergeScale(at: e - Double(i) * 0.008)
                            guard now - sc > 0.003 else { continue }
                            let rect = CGRect(x: center.x - center.x * sc, y: center.y - center.y * sc,
                                              width: size.width * sc, height: size.height * sc)
                            let shape = Path(roundedRect: rect, cornerRadius: 160 * sc, style: .continuous)
                            let a = 0.06 * (1 - Double(i) / 11)
                            layer.fill(shape, with: .color(Self.palette[4].opacity(a)))
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private extension View {
    /// When the warp starts, secondary content is drawn into the hero icon, farthest first.
    func departs(_ departing: Bool, toward target: CGPoint?, order: Int) -> some View {
        modifier(SuckedIn(active: departing, target: target, delay: Double(order) * 0.03))
    }
}

/// Shrinks a view toward a point outside it, which pulls it into that point as it goes.
private struct SuckedIn: ViewModifier {
    let active: Bool
    let target: CGPoint?
    let delay: Double
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        let anchor: UnitPoint = {
            guard let t = target, frame.width > 0, frame.height > 0 else { return .center }
            return UnitPoint(x: (t.x - frame.minX) / frame.width, y: (t.y - frame.minY) / frame.height)
        }()
        content
            // Measured only at rest: re-measuring while shrinking feeds back into the anchor and
            // never settles.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if !active { frame = $0 } }
            .scaleEffect(active ? 0.04 : 1, anchor: anchor)
            .blur(radius: active ? 4 : 0)
            .opacity(active ? 0 : 1)
            .animation(active ? .easeIn(duration: 0.3).delay(delay) : nil, value: active)
    }
}

/// The hero icon's exit: it holds while the rest is drawn in, winds up slightly, then collapses
/// to a bright point.
private struct HeroIconDeparture: ViewModifier {
    let departing: Bool

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 1.0, trigger: departing) { view, scale in
                view.scaleEffect(scale).brightness((1 - scale) * 0.5)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(1.0, duration: departing ? 0.1 : 0.001)
                    CubicKeyframe(departing ? 0.85 : 1.0, duration: departing ? 0.12 : 0.001)
                    CubicKeyframe(departing ? 0.0 : 1.0, duration: departing ? 0.18 : 0.001)
                }
            }
            .opacity(departing ? 0 : 1)
            .animation(departing ? .linear(duration: 0.04).delay(0.38) : nil, value: departing)
    }
}

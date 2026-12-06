import AppKit
import Foundation
@preconcurrency import UserNotifications
import WDHostCore

/// Asks GitHub once a day whether a newer WiredDisplay release is out, shows it
/// in the General tab, and posts one notification per new version. Only
/// GitHub's public "latest release" endpoint is read; nothing about this Mac
/// is sent beyond what any HTTPS request carries.
@MainActor
final class UpdateChecker: NSObject {
    struct Release: Equatable, Sendable {
        var version: String
        var url: URL
    }

    enum State: Equatable, Sendable {
        case idle
        case checking
        case upToDate(Date)
        case available(Release)
        case failed(String)
    }

    static let enabledKey = "updateCheck.enabled"
    private static let lastCheckKey = "updateCheck.lastCheck"
    private static let skippedKey = "updateCheck.skippedVersion"
    private static let lastNotifiedKey = "updateCheck.lastNotifiedVersion"
    /// The latest release tag GitHub gave, so a relaunch still shows the update.
    private static let latestKey = "updateCheck.latestVersion"
    nonisolated private static let repository = "sibawono/WiredDisplay"
    nonisolated private static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!

    let installed: String
    private(set) var state: State = .idle { didSet { if state != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private var timer: Timer?

    init(installed: String) {
        self.installed = installed
        super.init()
        state = restoredState()
    }

    /// What the last check found, without asking GitHub again.
    private func restoredState() -> State {
        let defaults = UserDefaults.standard
        if let latest = defaults.string(forKey: Self.latestKey),
           UpdateCheck.shouldOffer(latest: latest, installed: installed, skipped: defaults.string(forKey: Self.skippedKey)) {
            return .available(Release(version: Self.plain(latest), url: Self.releaseURL(tag: latest)))
        }
        if let last = defaults.object(forKey: Self.lastCheckKey) as? Date { return .upToDate(last) }
        return .idle
    }

    /// On by default; turned off in General › Updates.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// When GitHub last answered.
    var lastCheck: Date? { UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date }

    /// A development build ("dev") has no version to compare.
    var canCheck: Bool { UpdateCheck.components(installed) != nil }

    func start() {
        UNUserNotificationCenter.current().delegate = self
        // Not during launch itself: the iPad session comes first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        // Turning checks off keeps what is already known (an update stays offered).
        if enabled { checkIfDue() }
        onChange?()
    }

    private func checkIfDue() {
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
        guard UpdateCheck.isDue(enabled: Self.isEnabled, installed: installed, lastCheck: last, now: Date()) else { return }
        check(manual: false)
    }

    /// "Check Now": ignores the daily limit and a skipped version stays skipped.
    func check(manual: Bool) {
        guard canCheck, state != .checking else { return }
        state = .checking
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let latest = try await Self.fetchLatestTag()
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                UserDefaults.standard.set(latest, forKey: Self.latestKey)
                let skipped = UserDefaults.standard.string(forKey: Self.skippedKey)
                if UpdateCheck.shouldOffer(latest: latest, installed: self.installed, skipped: skipped) {
                    let version = Self.plain(latest)
                    let release = Release(version: version, url: Self.releaseURL(tag: latest))
                    self.state = .available(release)
                    Log.info("updates: WiredDisplay \(version) is available (installed \(self.installed))")
                    self.notifyIfNew(release)
                } else {
                    self.state = .upToDate(Date())
                    Log.info("updates: up to date (installed \(self.installed), latest \(latest))")
                }
            } catch {
                self.state = .failed(Self.describe(error))
                Log.warn("updates: check failed\(manual ? " (Check Now)" : ""): \(error)")
            }
        }
    }

    func openRelease() {
        if case .available(let release) = state {
            NSWorkspace.shared.open(release.url)
        } else {
            NSWorkspace.shared.open(Self.releasesPage)
        }
    }

    func skipCurrent() {
        guard case .available(let release) = state else { return }
        UserDefaults.standard.set(release.version, forKey: Self.skippedKey)
        state = .upToDate(UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? Date())
        Log.info("updates: skipping \(release.version)")
    }

    // MARK: GitHub

    private struct LatestRelease: Decodable {
        let tag_name: String
        let draft: Bool?
        let prerelease: Bool?
    }

    private enum CheckError: Error, CustomStringConvertible {
        case http(Int)
        case notAVersion(String)
        var description: String {
            switch self {
            case .http(let code): return "GitHub answered HTTP \(code)"
            case .notAVersion(let tag): return "the latest release tag \"\(tag)\" is not a version"
            }
        }
    }

    private nonisolated static func fetchLatestTag() async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("WiredDisplayHost", forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral // no cookies, no cache
        let (data, response) = try await URLSession(configuration: configuration).data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw CheckError.http(code) }
        let release = try JSONDecoder().decode(LatestRelease.self, from: data)
        guard release.draft != true, release.prerelease != true,
              UpdateCheck.components(release.tag_name) != nil else { throw CheckError.notAVersion(release.tag_name) }
        return release.tag_name
    }

    /// Built from the checked version, never taken from the answer.
    private static func releaseURL(tag: String) -> URL {
        URL(string: "https://github.com/\(repository)/releases/tag/v\(plain(tag))") ?? releasesPage
    }

    private static func plain(_ tag: String) -> String {
        UpdateCheck.components(tag)?.map(String.init).joined(separator: ".") ?? tag
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost: return "The Mac is offline."
            case .timedOut: return "GitHub did not answer in time."
            default: return "GitHub could not be reached."
            }
        }
        if let error = error as? CheckError, case .http(let code) = error, code == 403 || code == 429 {
            return "GitHub is limiting requests. Try again later."
        }
        return "GitHub's answer could not be read."
    }

    // MARK: Notification

    private func notifyIfNew(_ release: Release) {
        let last = UserDefaults.standard.string(forKey: Self.lastNotifiedKey)
        guard UpdateCheck.shouldNotify(latest: release.version, lastNotified: last) else { return }
        let center = UNUserNotificationCenter.current()
        let installed = self.installed
        // Asked when there is something to show, not at launch.
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                Log.info("updates: notifications not allowed; the General tab still shows the update")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "WiredDisplay \(release.version) Is Available"
            content.body = "Download the new Mac app and iPad app from GitHub. You have \(installed)."
            content.userInfo = ["url": release.url.absoluteString]
            let request = UNNotificationRequest(identifier: "update-\(release.version)", content: content, trigger: nil)
            center.add(request) { error in
                if let error { Log.warn("updates: notification not shown: \(error)") }
            }
        }
        UserDefaults.standard.set(release.version, forKey: Self.lastNotifiedKey)
    }
}

extension UpdateChecker: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let text = response.notification.request.content.userInfo["url"] as? String
        DispatchQueue.main.async {
            // Only our own release pages: the URL was built by `releaseURL`.
            if let text, let url = URL(string: text), url.host == "github.com",
               url.path.hasPrefix("/\(UpdateChecker.repository)/releases/") {
                NSWorkspace.shared.open(url)
            }
        }
        completionHandler()
    }
}

import AppKit
import Foundation
@preconcurrency import UserNotifications
import WDHostCore

/// Asks GitHub once a day whether a newer WiredDisplay release is out, shows it
/// in Settings and the menu bar, and downloads + verifies + installs the signed
/// macOS app update directly in place. Only GitHub's public "latest release"
/// endpoint is read; nothing about this Mac is sent beyond standard HTTPS.
@MainActor
final class UpdateChecker: NSObject {
    struct Release: Equatable, Sendable {
        var version: String
        var url: URL
        var dmgURL: URL?
        var dmgSize: Int64?
    }

    enum State: Equatable, Sendable {
        case idle
        case checking
        case upToDate(Date)
        case available(Release)
        case downloading(Release, progress: Double)
        case installing(Release, status: String)
        case failed(String)
    }

    static let enabledKey = "updateCheck.enabled"
    private static let lastCheckKey = "updateCheck.lastCheck"
    private static let skippedKey = "updateCheck.skippedVersion"
    private static let lastNotifiedKey = "updateCheck.lastNotifiedVersion"
    /// The latest release tag GitHub gave, so a relaunch still shows the update.
    private static let latestKey = "updateCheck.latestVersion"
    private static let latestDmgKey = "updateCheck.latestDmgURL"
    nonisolated static let repository = "sibawono/WiredDisplay"
    nonisolated private static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!

    let installed: String
    private(set) var state: State = .idle { didSet { if state != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private var timer: Timer?
    private var activeInstallTask: Task<Void, Never>?
    private var activeDownloadSession: URLSession?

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
            let savedDmg = defaults.string(forKey: Self.latestDmgKey)
                .flatMap(URL.init(string:))
                .flatMap { UpdateCheck.isAllowedDownloadURL($0, repository: Self.repository) ? $0 : nil }
            return .available(Release(
                version: Self.plain(latest),
                url: Self.releaseURL(tag: latest),
                dmgURL: savedDmg,
                dmgSize: nil
            ))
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

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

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
        guard canCheck, !isBusy else { return }
        state = .checking
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let latest = try await Self.fetchLatestRelease()
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                UserDefaults.standard.set(latest.tag, forKey: Self.latestKey)
                UserDefaults.standard.set(latest.dmgURL?.absoluteString, forKey: Self.latestDmgKey)
                let skipped = UserDefaults.standard.string(forKey: Self.skippedKey)
                if UpdateCheck.shouldOffer(latest: latest.tag, installed: self.installed, skipped: skipped) {
                    let version = Self.plain(latest.tag)
                    let release = Release(
                        version: version,
                        url: Self.releaseURL(tag: latest.tag),
                        dmgURL: latest.dmgURL,
                        dmgSize: latest.dmgSize
                    )
                    self.state = .available(release)
                    Log.info("updates: WiredDisplay \(version) is available (installed \(self.installed), dmg=\(latest.dmgURL != nil))")
                    self.notifyIfNew(release)
                } else {
                    self.state = .upToDate(Date())
                    Log.info("updates: up to date (installed \(self.installed), latest \(latest.tag))")
                }
            } catch {
                self.state = .failed(Self.describe(error))
                Log.warn("updates: check failed\(manual ? " (Check Now)" : ""): \(error)")
            }
        }
    }

    func openRelease() {
        switch state {
        case .available(let release), .downloading(let release, _), .installing(let release, _):
            NSWorkspace.shared.open(release.url)
        default:
            NSWorkspace.shared.open(Self.releasesPage)
        }
    }

    func skipCurrent() {
        guard case .available(let release) = state else { return }
        UserDefaults.standard.set(release.version, forKey: Self.skippedKey)
        state = .upToDate(UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? Date())
        Log.info("updates: skipping \(release.version)")
    }

    func cancelInstall() {
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        activeInstallTask?.cancel()
        activeInstallTask = nil
        if case .downloading(let release, _) = state {
            state = .available(release)
            Log.info("updates: download cancelled by user")
        }
    }

    /// Downloads the signed DMG from GitHub Releases, verifies its Apple Developer ID
    /// signature and notarization, atomically replaces the running app bundle, and relaunches.
    func installUpdate() {
        guard case .available(let release) = state else { return }
        guard let dmgURL = release.dmgURL,
              UpdateCheck.isAllowedDownloadURL(dmgURL, repository: Self.repository) else {
            openRelease()
            return
        }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            openRelease()
            return
        }

        state = .downloading(release, progress: 0)
        Log.info("updates: starting in-app download for \(release.version) from \(dmgURL.absoluteString)")

        let currentAppURL = Bundle.main.bundleURL
        let currentBundleID = Bundle.main.bundleIdentifier ?? "app.wireddisplay.host"
        let installedVersion = self.installed

        activeInstallTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("WiredDisplayUpdate-\(UUID().uuidString)", isDirectory: true)
            var keepTempForSwap = false
            defer {
                self.activeDownloadSession?.invalidateAndCancel()
                self.activeDownloadSession = nil
                self.activeInstallTask = nil
                if !keepTempForSwap {
                    try? FileManager.default.removeItem(at: tempRoot)
                }
            }

            do {
                try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
                let dmgPath = tempRoot.appendingPathComponent("WiredDisplay-\(release.version).dmg")

                try await self.downloadFile(from: dmgURL, to: dmgPath) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading(let r, let prev) = self.state else { return }
                        if fraction >= 1.0 || abs(fraction - prev) >= 0.02 {
                            self.state = .downloading(r, progress: min(max(fraction, 0), 1))
                        }
                    }
                }
                try Task.checkCancellation()

                self.state = .installing(release, status: "Verifying signature & notarization…")
                let verified = try await Task.detached(priority: .userInitiated) {
                    try Self.extractAndVerifyDMG(
                        dmgPath: dmgPath,
                        tempRoot: tempRoot,
                        currentAppURL: currentAppURL,
                        expectedBundleID: currentBundleID,
                        installedVersion: installedVersion
                    )
                }.value
                try Task.checkCancellation()

                self.state = .installing(release, status: "Installing WiredDisplay \(release.version)…")
                keepTempForSwap = true
                try await Task.detached(priority: .userInitiated) {
                    try Self.swapAndRelaunch(
                        stagedApp: verified.stagedApp,
                        verifiedTeamID: verified.teamID,
                        expectedBundleID: currentBundleID,
                        targetApp: currentAppURL,
                        tempRoot: tempRoot,
                        currentPID: ProcessInfo.processInfo.processIdentifier
                    )
                }.value

                self.state = .installing(release, status: "Restarting WiredDisplay…")
                Log.info("updates: handoff complete for \(release.version); terminating for relaunch")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    NSApp.terminate(nil)
                }
            } catch is CancellationError {
                self.state = .available(release)
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                self.state = .available(release)
            } catch {
                keepTempForSwap = false
                let message = Self.describeInstallError(error)
                self.state = .failed(message)
                Log.warn("updates: in-app install failed: \(error)")
            }
        }
    }

    // MARK: Download

    private func downloadFile(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = DownloadDelegate(
                destination: destination,
                repository: Self.repository,
                onProgress: onProgress,
                completion: { result in
                    continuation.resume(with: result)
                }
            )
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 600
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            self.activeDownloadSession = session
            var request = URLRequest(url: url)
            request.setValue("WiredDisplayHost", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    // MARK: Extract, Verify, Swap

    private enum InstallError: Error, CustomStringConvertible {
        case mountFailed(String)
        case appNotFoundInDMG
        case copyFailed(String)
        case signatureInvalid(String)
        case bundleIDMismatch(expected: String, actual: String)
        case teamIDMismatch(expected: String, actual: String)
        case notarizationFailed(String)
        case downgradeBlocked(staged: String, installed: String)
        case swapFailed(String)

        var description: String {
            switch self {
            case .mountFailed(let s): return "Could not mount update DMG: \(s)"
            case .appNotFoundInDMG: return "WiredDisplayHost.app was not found inside the DMG."
            case .copyFailed(let s): return "Could not stage update bundle: \(s)"
            case .signatureInvalid(let s): return "Update signature check failed: \(s)"
            case .bundleIDMismatch(let e, let a): return "Bundle ID mismatch (expected \(e), got \(a))."
            case .teamIDMismatch(let e, let a): return "Developer Team ID mismatch (expected \(e), got \(a))."
            case .notarizationFailed(let s): return "Apple notarization check failed: \(s)"
            case .downgradeBlocked(let s, let i): return "Update version \(s) is not newer than installed \(i)."
            case .swapFailed(let s): return "Could not replace app bundle: \(s)"
            }
        }
    }

    private nonisolated static func extractAndVerifyDMG(
        dmgPath: URL,
        tempRoot: URL,
        currentAppURL: URL,
        expectedBundleID: String,
        installedVersion: String
    ) throws -> (stagedApp: URL, teamID: String) {
        let mountDir = tempRoot.appendingPathComponent("mnt", isDirectory: true)
        let stagingDir = tempRoot.appendingPathComponent("stage", isDirectory: true)
        try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let attach = runProcess("/usr/bin/hdiutil", [
            "attach", dmgPath.path,
            "-nobrowse", "-readonly", "-noautoopen",
            "-mountpoint", mountDir.path
        ])
        guard attach.exitCode == 0 else {
            throw InstallError.mountFailed(attach.stderr.isEmpty ? attach.stdout : attach.stderr)
        }
        defer {
            _ = runProcess("/usr/bin/hdiutil", ["detach", mountDir.path, "-force"])
        }

        let mountedApp = mountDir.appendingPathComponent("WiredDisplayHost.app", isDirectory: true)
        var mountedStat = stat()
        guard lstat(mountedApp.path, &mountedStat) == 0,
              (mountedStat.st_mode & S_IFMT) == S_IFDIR else {
            throw InstallError.appNotFoundInDMG
        }

        let stagedApp = stagingDir.appendingPathComponent("WiredDisplayHost.app", isDirectory: true)
        let copy = runProcess("/usr/bin/ditto", [mountedApp.path, stagedApp.path])
        guard copy.exitCode == 0 else {
            throw InstallError.copyFailed(copy.stderr)
        }

        // 1. Verify Bundle ID and version in staged Info.plist
        let infoURL = stagedApp.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw InstallError.signatureInvalid("Unreadable Info.plist")
        }
        let stagedBundleID = (plist["CFBundleIdentifier"] as? String) ?? ""
        guard stagedBundleID == expectedBundleID else {
            throw InstallError.bundleIDMismatch(expected: expectedBundleID, actual: stagedBundleID)
        }
        let stagedVersion = (plist["CFBundleShortVersionString"] as? String) ?? ""
        if UpdateCheck.components(installedVersion) != nil,
           !UpdateCheck.isNewer(stagedVersion, than: installedVersion) {
            throw InstallError.downgradeBlocked(staged: stagedVersion, installed: installedVersion)
        }

        // 2. Verify deep strict code signature
        let verify = runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedApp.path])
        guard verify.exitCode == 0 else {
            throw InstallError.signatureInvalid(verify.stderr)
        }

        // 3. Verify Team ID matches the running signed app (and is non-empty for Developer ID)
        let currentInfo = runProcess("/usr/bin/codesign", ["-dvv", currentAppURL.path])
        let stagedInfo = runProcess("/usr/bin/codesign", ["-dvv", stagedApp.path])
        let currentTeam = UpdateCheck.parseTeamIdentifier(fromCodesignOutput: currentInfo.stderr)
        let stagedTeam = UpdateCheck.parseTeamIdentifier(fromCodesignOutput: stagedInfo.stderr)

        guard let stagedTeam else {
            throw InstallError.teamIDMismatch(expected: currentTeam ?? "Developer ID", actual: "unsigned/ad-hoc")
        }
        if let currentTeam, stagedTeam != currentTeam {
            throw InstallError.teamIDMismatch(expected: currentTeam, actual: stagedTeam)
        }

        // 4. Verify Apple Notarization / Gatekeeper acceptance
        let assess = runProcess("/usr/sbin/spctl", ["--assess", "--type", "execute", "--verbose=2", stagedApp.path])
        guard assess.exitCode == 0 else {
            throw InstallError.notarizationFailed(assess.stderr.isEmpty ? assess.stdout : assess.stderr)
        }

        return (stagedApp, stagedTeam)
    }

    private nonisolated static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private nonisolated static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private nonisolated static func swapAndRelaunch(
        stagedApp: URL,
        verifiedTeamID: String,
        expectedBundleID: String,
        targetApp: URL,
        tempRoot: URL,
        currentPID: Int32
    ) throws {
        let targetParent = targetApp.deletingLastPathComponent()
        let isWritable = FileManager.default.isWritableFile(atPath: targetParent.path)

        if isWritable {
            let scriptURL = tempRoot.appendingPathComponent("apply-update.sh")
            let script = """
            #!/bin/sh
            set -e
            PID="$1"
            STAGED="$2"
            TARGET="$3"
            TEMPROOT="$4"
            BACKUP="${TARGET}.wd-old.$$"

            # Always relaunch $TARGET on exit (even if swap fails and rolls back),
            # so a headless Mac mini is never left without a running host.
            cleanup_and_relaunch() {
                rc=$?
                if [ "$rc" -ne 0 ] && [ ! -d "$TARGET" ] && [ -d "$BACKUP" ]; then
                    /bin/mv "$BACKUP" "$TARGET" 2>/dev/null || true
                fi
                if [ -d "$TARGET" ]; then
                    /usr/bin/open -n "$TARGET" 2>/dev/null || true
                fi
                /bin/rm -rf "$TEMPROOT" 2>/dev/null || true
            }
            trap cleanup_and_relaunch EXIT

            # Wait up to 10s for the old host process to exit cleanly
            i=0
            while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 100 ]; do
                sleep 0.1
                i=$((i + 1))
            done

            /bin/rm -rf "$BACKUP" 2>/dev/null || true
            if [ -d "$TARGET" ]; then
                /bin/mv "$TARGET" "$BACKUP"
            fi
            if ! /bin/mv "$STAGED" "$TARGET"; then
                [ -d "$BACKUP" ] && /bin/mv "$BACKUP" "$TARGET"
                exit 1
            fi
            /bin/rm -rf "$BACKUP" 2>/dev/null || true
            /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
            """
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = [scriptURL.path, "\(currentPID)", stagedApp.path, targetApp.path, tempRoot.path]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
        } else {
            // Standard (non-admin) macOS account:
            // Never execute a script from a user-writable directory as root, and never trust
            // a user-writable staged bundle without copying it into a root-owned 0700 directory
            // and re-verifying codesign + TeamID + spctl as root before replacing /Applications.
            guard verifiedTeamID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
                  !verifiedTeamID.isEmpty,
                  expectedBundleID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
                  !expectedBundleID.isEmpty else {
                throw InstallError.teamIDMismatch(expected: "Developer ID", actual: verifiedTeamID)
            }
            let stagedQ = shellQuote(stagedApp.path)
            let targetQ = shellQuote(targetApp.path)
            let backupQ = shellQuote(targetApp.path + ".wd-old.\(UUID().uuidString.prefix(8))")
            let teamQ = shellQuote("TeamIdentifier=\(verifiedTeamID)")
            let idQ = shellQuote("Identifier=\(expectedBundleID)")

            let rootCmd = """
            set -e
            ROOT_STAGE=$(/usr/bin/mktemp -d /var/root/.wd-update-XXXXXX)
            trap '/bin/rm -rf "$ROOT_STAGE"' EXIT
            /bin/chmod 700 "$ROOT_STAGE"
            /usr/bin/ditto \(stagedQ) "$ROOT_STAGE/WiredDisplayHost.app"
            /usr/bin/codesign --verify --deep --strict "$ROOT_STAGE/WiredDisplayHost.app"
            /usr/bin/codesign -dvv "$ROOT_STAGE/WiredDisplayHost.app" 2>&1 | /usr/bin/grep -Fqx \(teamQ)
            /usr/bin/codesign -dvv "$ROOT_STAGE/WiredDisplayHost.app" 2>&1 | /usr/bin/grep -Fqx \(idQ)
            /usr/sbin/spctl --assess --type execute "$ROOT_STAGE/WiredDisplayHost.app"
            /bin/rm -rf \(backupQ)
            if [ -d \(targetQ) ]; then /bin/mv \(targetQ) \(backupQ); fi
            if ! /bin/mv "$ROOT_STAGE/WiredDisplayHost.app" \(targetQ); then
                [ -d \(backupQ) ] && /bin/mv \(backupQ) \(targetQ)
                exit 1
            fi
            /bin/rm -rf \(backupQ)
            /usr/bin/xattr -dr com.apple.quarantine \(targetQ) 2>/dev/null || true
            """
            let appleScript = "do shell script \"\(appleScriptEscape(rootCmd))\" with administrator privileges"
            let result = runProcess("/usr/bin/osascript", ["-e", appleScript])
            guard result.exitCode == 0 else {
                throw InstallError.swapFailed(result.stderr.isEmpty ? "Administrator authorization was cancelled." : result.stderr)
            }

            // Relaunch strictly as the logged-in user (never as root) after current process exits.
            let relaunchProc = Process()
            relaunchProc.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunchProc.arguments = [
                "-c",
                "i=0; while kill -0 \"$1\" 2>/dev/null && [ \"$i\" -lt 100 ]; do sleep 0.1; i=$((i+1)); done; /usr/bin/open -n \"$2\"; /bin/rm -rf \"$3\"",
                "_",
                "\(currentPID)",
                targetApp.path,
                tempRoot.path
            ]
            relaunchProc.standardOutput = FileHandle.nullDevice
            relaunchProc.standardError = FileHandle.nullDevice
            try relaunchProc.run()
        }
    }

    private nonisolated static func runProcess(_ path: String, _ args: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            proc.waitUntilExit()
            let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return (proc.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines), err.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    // MARK: GitHub

    private struct ReleaseAsset: Decodable {
        let name: String
        let browser_download_url: String
        let size: Int64?
    }

    private struct LatestRelease: Decodable {
        let tag_name: String
        let draft: Bool?
        let prerelease: Bool?
        let assets: [ReleaseAsset]?
    }

    private struct FetchedRelease: Sendable {
        let tag: String
        let dmgURL: URL?
        let dmgSize: Int64?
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

    private nonisolated static func fetchLatestRelease() async throws -> FetchedRelease {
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

        let dmgAsset = release.assets?.first(where: { asset in
            asset.name.hasPrefix("WiredDisplay-") && asset.name.hasSuffix(".dmg")
        })
        let dmgURL = dmgAsset
            .flatMap { URL(string: $0.browser_download_url) }
            .flatMap { UpdateCheck.isAllowedDownloadURL($0, repository: repository) ? $0 : nil }

        return FetchedRelease(tag: release.tag_name, dmgURL: dmgURL, dmgSize: dmgAsset?.size)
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

    private static func describeInstallError(_ error: Error) -> String {
        if let installErr = error as? InstallError {
            return installErr.description
        }
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .networkConnectionLost: return "Download failed: the Mac is offline."
            case .timedOut: return "Download timed out. Try again."
            default: return "Download failed. Open GitHub Releases to download manually."
            }
        }
        return "Update failed: \(error.localizedDescription)"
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
                Log.info("updates: notifications not allowed; Settings still shows the update")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "WiredDisplay \(release.version) Is Available"
            content.body = "Open Settings › About to install the update automatically. You have \(installed)."
            content.userInfo = ["url": release.url.absoluteString]
            let request = UNNotificationRequest(identifier: "update-\(release.version)", content: content, trigger: nil)
            center.add(request) { error in
                if let error { Log.warn("updates: notification not shown: \(error)") }
            }
        }
        UserDefaults.standard.set(release.version, forKey: Self.lastNotifiedKey)
    }
}

/// Ephemeral download delegate that enforces GitHub-only HTTPS redirects and reports progress.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private static let maxDownloadBytes: Int64 = 150 * 1024 * 1024 // 150 MB cap
    private let destination: URL
    private let repository: String
    private let onProgress: @Sendable (Double) -> Void
    private var completion: ((Result<Void, Error>) -> Void)?
    private let lock = NSLock()

    init(
        destination: URL,
        repository: String,
        onProgress: @escaping @Sendable (Double) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        self.destination = destination
        self.repository = repository
        self.onProgress = onProgress
        self.completion = completion
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        let cb = completion
        completion = nil
        lock.unlock()
        cb?(result)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let url = request.url, UpdateCheck.isAllowedDownloadURL(url, repository: repository) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > Self.maxDownloadBytes || totalBytesExpectedToWrite > Self.maxDownloadBytes {
            downloadTask.cancel()
            finish(.failure(URLError(.dataLengthExceedsMaximum)))
            return
        }
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            onProgress(1.0)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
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

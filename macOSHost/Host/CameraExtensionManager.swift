import AppKit
import Foundation
import SystemExtensions
import os

/// Manages activation and deactivation of the bundled native `CMIOExtension`
/// (`app.wireddisplay.host.camera.systemextension`) via `OSSystemExtensionManager`.
final class CameraExtensionManager: NSObject, OSSystemExtensionRequestDelegate, @unchecked Sendable {
    static let shared = CameraExtensionManager()
    static let extensionIdentifier = "app.wireddisplay.host.camera"

    enum State: Equatable, Sendable {
        case idle
        case installing
        case uninstalling
        case needsApproval
        case installed
        case failed(String)

        var statusMessage: String? {
            switch self {
            case .idle, .installed:
                return nil
            case .installing:
                return "Installing WiredDisplay Camera extension…"
            case .uninstalling:
                return "Removing WiredDisplay Camera extension…"
            case .needsApproval:
                return "Approve WiredDisplay in System Settings → Privacy & Security → Camera Extensions."
            case .failed(let msg):
                return msg
            }
        }
    }

    private let lock = OSAllocatedUnfairLock(initialState: State.idle)
    var onChange: (@Sendable () -> Void)?

    var state: State {
        lock.withLock { $0 }
    }

    var isBundledInApp: Bool {
        let extPath = Bundle.main.bundlePath + "/Contents/Library/SystemExtensions/\(Self.extensionIdentifier).systemextension"
        return FileManager.default.fileExists(atPath: extPath)
    }

    var isInApplicationsFolder: Bool {
        Bundle.main.bundlePath.hasPrefix("/Applications/")
    }

    func install() {
        guard isBundledInApp else {
            setState(.failed("Camera extension is not bundled in this build."))
            return
        }
        guard isInApplicationsFolder else {
            setState(.failed("Move WiredDisplayHost.app to /Applications first (macOS requires /Applications to activate System Extensions)."))
            return
        }
        setState(.installing)
        let req = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: Self.extensionIdentifier,
            queue: .main
        )
        req.delegate = self
        OSSystemExtensionManager.shared.submitRequest(req)
        Log.info("camera-ext: submitted activation request for \(Self.extensionIdentifier)")
    }

    func uninstall() {
        guard isInApplicationsFolder else {
            setState(.failed("Move WiredDisplayHost.app to /Applications to manage System Extensions."))
            return
        }
        setState(.uninstalling)
        let req = OSSystemExtensionRequest.deactivationRequest(
            forExtensionWithIdentifier: Self.extensionIdentifier,
            queue: .main
        )
        req.delegate = self
        OSSystemExtensionManager.shared.submitRequest(req)
        Log.info("camera-ext: submitted deactivation request for \(Self.extensionIdentifier)")
    }

    private func setState(_ newState: State) {
        lock.withLock { $0 = newState }
        onChange?()
    }

    // MARK: - OSSystemExtensionRequestDelegate

    func request(_ request: OSSystemExtensionRequest,
                 actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        Log.info("camera-ext: replacing \(existing.bundleShortVersion) (\(existing.bundleVersion)) with \(ext.bundleShortVersion) (\(ext.bundleVersion))")
        return .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Log.info("camera-ext: awaiting user approval in System Settings")
        setState(.needsApproval)
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        Log.info("camera-ext: finished with result \(result.rawValue)")
        switch state {
        case .uninstalling:
            setState(.idle)
        default:
            setState(result == .willCompleteAfterReboot
                     ? .failed("Camera extension installed — restart your Mac to finish activation.")
                     : .installed)
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        Log.error("camera-ext: failed: \(error.localizedDescription)")
        setState(.failed(error.localizedDescription))
    }
}

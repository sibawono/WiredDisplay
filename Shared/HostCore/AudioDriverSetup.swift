import Foundation

/// What the Audio tab says about WiredDisplayAudio.driver (the "iPad Speaker" /
/// "iPad Microphone" devices), from what is on disk and what Core Audio lists.
public struct AudioDriverSetup: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case notInstalled
        /// On disk, but Core Audio has not loaded it (coreaudiod was not restarted).
        case notLoaded
        /// Installed, but differs from the copy inside this app: install again to update.
        case outdated
        case installed
    }

    /// `/Library/Audio/Plug-Ins/HAL/WiredDisplayAudio.driver` exists.
    public let installed: Bool
    /// Core Audio lists the driver's devices.
    public let loaded: Bool
    /// Whether the installed driver's binary equals the one bundled in the app;
    /// nil when either cannot be read (a development build has no bundled copy).
    public let matchesBundled: Bool?

    public init(installed: Bool, loaded: Bool, matchesBundled: Bool?) {
        self.installed = installed
        self.loaded = loaded
        self.matchesBundled = matchesBundled
    }

    public var status: Status {
        // A driver removed from disk stays loaded until coreaudiod restarts;
        // the panel still reports it as not installed.
        guard installed else { return .notInstalled }
        // Reinstalling also restarts coreaudiod, so it fixes "not loaded" too.
        if matchesBundled == false { return .outdated }
        if !loaded { return .notLoaded }
        return .installed
    }
}

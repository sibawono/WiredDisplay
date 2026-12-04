import Foundation

/// The first-launch Setup Assistant: which steps it has, what counts as done,
/// and whether it opens by itself at launch.
public enum SetupStep: Int, Sendable, CaseIterable, Equatable {
    case welcome, connection, permissions, audioDriver, touchID, camera, done

    public var next: SetupStep? { SetupStep(rawValue: rawValue + 1) }
    public var previous: SetupStep? { SetupStep(rawValue: rawValue - 1) }
    /// Steps that install something optional. People can skip them and install
    /// later from the menu-bar panel.
    public var isSkippable: Bool { self == .audioDriver || self == .touchID || self == .camera }
}

/// What is already set up on this Mac, read fresh while the assistant is open.
public struct SetupReadiness: Sendable, Equatable {
    public enum Camera: Sendable, Equatable {
        /// OBS Virtual Camera is registered: the iPad camera can reach video apps.
        case ready
        /// OBS is in /Applications, but its virtual camera was never started.
        case obsInstalled
        case obsMissing
    }

    public var screenRecording: Bool
    public var accessibility: Bool
    public var microphone: Bool
    public var audioDriver: AudioDriverSetup.Status
    public var touchID: TouchIDSetup.Status
    /// The iPad sent its Touch ID / Face ID key at least once (the installer needs it).
    public var touchIDKeyEnrolled: Bool
    public var camera: Camera

    public init(screenRecording: Bool, accessibility: Bool, microphone: Bool,
                audioDriver: AudioDriverSetup.Status, touchID: TouchIDSetup.Status,
                touchIDKeyEnrolled: Bool, camera: Camera) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.microphone = microphone
        self.audioDriver = audioDriver
        self.touchID = touchID
        self.touchIDKeyEnrolled = touchIDKeyEnrolled
        self.camera = camera
    }

    public var permissionsReady: Bool { screenRecording && accessibility && microphone }
    public var audioDriverReady: Bool { audioDriver == .installed }
    public var touchIDReady: Bool { touchID == .installed }
    public var cameraReady: Bool { camera == .ready }
    public var everythingReady: Bool { permissionsReady && audioDriverReady && touchIDReady && cameraReady }

    /// Whether the step's own item is done. Welcome and Done have none.
    public func isReady(_ step: SetupStep) -> Bool {
        switch step {
        // The connection is a choice with a default (USB-C), never missing.
        case .welcome, .connection, .done: return true
        case .permissions: return permissionsReady
        case .audioDriver: return audioDriverReady
        case .touchID: return touchIDReady
        case .camera: return cameraReady
        }
    }

    /// Whether the Touch ID installer can run: it needs the iPad's key, and an
    /// existing install for another key is reinstalled with the new one.
    public var canInstallTouchID: Bool { touchIDKeyEnrolled }
}

public enum SetupAssistantLaunch {
    /// Raise this when the assistant gains a step everybody should see once.
    public static let currentVersion = 1

    /// Opens at launch until the person finished or closed this version once,
    /// and only while something is still missing.
    public static func shouldShow(seenVersion: Int, readiness: SetupReadiness) -> Bool {
        seenVersion < currentVersion && !readiness.everythingReady
    }
}

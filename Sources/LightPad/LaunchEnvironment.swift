import Foundation

/// Environment hygiene for applications launched by LightPad.
enum LaunchEnvironment {
    /// Switches that change how an Electron executable runs. They belong to
    /// the process that launched LightPad (for example an editor's integrated
    /// terminal), not to the apps LightPad subsequently opens. If inherited,
    /// `ELECTRON_RUN_AS_NODE` makes an Electron app start as plain Node and
    /// exit in a few milliseconds without creating a window.
    static let inheritedElectronSwitches = ["ELECTRON_RUN_AS_NODE"]

    /// Returns a copy of `environment` without launch-host Electron switches.
    static func sanitized(_ environment: [String: String]) -> [String: String] {
        var result = environment
        for key in inheritedElectronSwitches {
            result.removeValue(forKey: key)
        }
        return result
    }

    /// Removes launch-host Electron switches from this process so they are not
    /// passed on to apps opened through `NSWorkspace`.
    static func sanitizeProcessEnvironment() {
        for key in inheritedElectronSwitches {
            unsetenv(key)
        }
    }
}

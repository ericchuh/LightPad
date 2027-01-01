import Darwin
import Testing
@testable import LightPad

@Suite("Launch environment")
struct LaunchEnvironmentTests {
    @Test func removesElectronRunAsNodeAndKeepsOtherVariables() {
        let environment = [
            "ELECTRON_RUN_AS_NODE": "1",
            "PATH": "/usr/bin",
            "NODE_OPTIONS": "--trace-warnings"
        ]
        let sanitized = LaunchEnvironment.sanitized(environment)
        #expect(sanitized["ELECTRON_RUN_AS_NODE"] == nil)
        #expect(sanitized["PATH"] == "/usr/bin")
        #expect(sanitized["NODE_OPTIONS"] == "--trace-warnings")
    }

    @Test func removesInheritedValueFromTheRunningProcess() {
        let original: String? = getenv("ELECTRON_RUN_AS_NODE").map {
            String(cString: $0)
        }
        setenv("ELECTRON_RUN_AS_NODE", "1", 1)
        defer {
            if let original {
                setenv("ELECTRON_RUN_AS_NODE", original, 1)
            } else {
                unsetenv("ELECTRON_RUN_AS_NODE")
            }
        }

        LaunchEnvironment.sanitizeProcessEnvironment()
        #expect(getenv("ELECTRON_RUN_AS_NODE") == nil)
    }
}

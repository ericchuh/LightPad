import AppKit
import Testing
@testable import LightPad

@Suite("Launcher presentation policy")
struct LauncherPresentationPolicyTests {
    @Test func hiddenLauncherRequestsPresentation() {
        #expect(
            LauncherPresentationPolicy.action(
                isVisible: false,
                isOnActiveSpace: true,
                isTransitioning: false
            ) == .show
        )
        #expect(
            LauncherPresentationPolicy.action(
                isVisible: false,
                isOnActiveSpace: false,
                isTransitioning: false
            ) == .show
        )
    }

    @Test func visibleLauncherOnActiveSpaceRequestsDismissal() {
        #expect(
            LauncherPresentationPolicy.action(
                isVisible: true,
                isOnActiveSpace: true,
                isTransitioning: false
            ) == .hide
        )
        #expect(
            LauncherPresentationPolicy.action(
                isVisible: true,
                isOnActiveSpace: true,
                isTransitioning: true
            ) == .ignore
        )
    }

    @Test func visibleLauncherOnAnotherSpaceRequestsPresentation() {
        #expect(
            LauncherPresentationPolicy.action(
                isVisible: true,
                isOnActiveSpace: false,
                isTransitioning: false
            ) == .show
        )
    }

    @Test func windowBehaviorTargetsOnlyTheActiveSpace() {
        let behavior = LauncherPresentationPolicy.windowCollectionBehavior
        #expect(behavior.contains(.moveToActiveSpace))
        #expect(behavior.contains(.fullScreenAuxiliary))
        #expect(behavior.contains(.stationary))
        #expect(behavior.contains(.ignoresCycle))
        #expect(!behavior.contains(.canJoinAllSpaces))
    }
}

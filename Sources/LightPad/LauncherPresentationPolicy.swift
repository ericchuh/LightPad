import AppKit

enum LauncherPresentationAction: Equatable {
    case show
    case hide
    case ignore
}

/// Decides whether an entry point should present the launcher on the current
/// Space, dismiss the launcher already shown there, or do nothing while a
/// transition is in progress.
enum LauncherPresentationPolicy {
    /// A launcher window belongs only to the Space that is active when it is
    /// ordered front. Do not combine this with `.canJoinAllSpaces`: the two
    /// behaviors conflict.
    static let windowCollectionBehavior: NSWindow.CollectionBehavior = [
        .moveToActiveSpace,
        .fullScreenAuxiliary,
        .stationary,
        .ignoresCycle
    ]

    static func action(
        isVisible: Bool,
        isOnActiveSpace: Bool,
        isTransitioning: Bool
    ) -> LauncherPresentationAction {
        if isTransitioning {
            return .ignore
        }
        return isVisible && isOnActiveSpace ? .hide : .show
    }
}

import AppKit
import Foundation

/// Drives the interactive page slide transition. The current and incoming
/// pages move horizontally together like iOS Home Screen pages, while the
/// wallpaper, search bar, tab bar and footer stay fixed.
final class PageTransitionController: ObservableObject {
    @Published private(set) var direction: Int = 0
    @Published private(set) var progress: CGFloat = 0
    @Published private(set) var isActive = false
    @Published private(set) var isSettling = false

    private var accumulated: CGFloat = 0
    private let fullSwipeDistance: CGFloat = 420

    func begin(direction: Int) {
        guard direction != 0 else { return }
        self.direction = direction
        progress = 0
        accumulated = 0
        isActive = true
        isSettling = false
    }

    func update(delta: CGFloat) {
        guard isActive, !isSettling, direction != 0 else { return }
        // `direction` is the page delta (+1 next, -1 previous). A positive
        // horizontal delta means the fingers moved right, which should pull the
        // previous page in from the left. Progress therefore grows against the
        // page delta.
        accumulated += delta * CGFloat(-direction)
        progress = min(max(accumulated / fullSwipeDistance, 0), 1)
    }

    func beginSettling(to target: CGFloat) {
        guard isActive else { return }
        isSettling = true
        progress = min(max(target, 0), 1)
    }

    func reset() {
        direction = 0
        progress = 0
        accumulated = 0
        isActive = false
        isSettling = false
    }

    static func horizontalDelta(_ event: NSEvent) -> CGFloat {
        let precise = event.scrollingDeltaX
        if abs(precise) > 0.001 {
            return precise
        }
        return event.deltaX
    }
}

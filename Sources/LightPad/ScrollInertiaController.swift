import AppKit
import Combine
import QuartzCore
import SwiftUI

struct ScrollInertiaRequest: Equatable, Identifiable {
    let id = UUID()
    let target: CGFloat
}

/// Adds a small phone-like glide after a vertical scroll gesture ends. When
/// the system already supplies momentum events, those take over and this
/// controller stays out of the way. It also covers mouse-wheel scrolling and
/// systems where "Scroll with inertia" is turned off.
final class ScrollInertiaController: ObservableObject {
    @Published private(set) var request: ScrollInertiaRequest?

    private var currentOffset: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var viewportHeight: CGFloat = 0
    private var lastOffset: CGFloat = 0
    private var lastOffsetTime: TimeInterval = 0
    private var velocity: CGFloat = 0
    private var userGestureActive = false
    private var nativeMomentumActive = false
    private var pendingWorkItem: DispatchWorkItem?

    func updateGeometry(_ geometry: ScrollGeometry) {
        let offset = geometry.contentOffset.y
        let now = CACurrentMediaTime()
        if abs(offset - lastOffset) > 0.25 {
            let dt = now - lastOffsetTime
            if dt > 0.0005, dt < 0.25 {
                let instant = (offset - lastOffset) / dt
                velocity = velocity * 0.55 + instant * 0.45
            }
            lastOffset = offset
            lastOffsetTime = now
        }
        currentOffset = offset
        contentHeight = geometry.contentSize.height
        viewportHeight = geometry.containerSize.height
    }

    func handleScrollEvent(_ event: NSEvent) {
        let phase = event.phase
        let momentum = event.momentumPhase

        if !momentum.isEmpty {
            nativeMomentumActive = true
            cancelPending()
            if momentum.contains(.ended) || momentum.contains(.cancelled) {
                nativeMomentumActive = false
            }
            return
        }

        if !phase.isEmpty {
            nativeMomentumActive = false
            if phase.contains(.began) || phase.contains(.changed) {
                userGestureActive = true
                cancelPending()
            }
            if phase.contains(.ended) || phase.contains(.cancelled) {
                userGestureActive = false
                scheduleInertia(after: 0.14)
            }
            return
        }

        // A mouse wheel or a device that sends phase-less scroll events.
        nativeMomentumActive = false
        userGestureActive = false
        scheduleInertia(after: 0.10)
    }

    func reset() {
        cancelPending()
        userGestureActive = false
        nativeMomentumActive = false
        velocity = 0
        lastOffset = 0
        lastOffsetTime = 0
        if request != nil {
            request = nil
        }
    }

    private func cancelPending() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
    }

    private func scheduleInertia(after delay: TimeInterval) {
        cancelPending()
        let work = DispatchWorkItem { [weak self] in
            self?.applyInertia()
        }
        pendingWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func applyInertia() {
        guard !userGestureActive, !nativeMomentumActive else { return }
        let now = CACurrentMediaTime()
        guard now - lastOffsetTime < 0.30 else { return }
        guard abs(velocity) > 60 else { return }

        let displacement = max(-100, min(100, velocity * 0.15))
        guard abs(displacement) > 3 else { return }

        let maxOffset = max(0, contentHeight - viewportHeight)
        let target = min(max(currentOffset + displacement, 0), maxOffset)
        guard abs(target - currentOffset) > 1 else { return }

        request = ScrollInertiaRequest(target: target)
    }
}

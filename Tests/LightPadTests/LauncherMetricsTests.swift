import CoreGraphics
import Testing
@testable import LightPad

@Suite("Launch overlay geometry")
struct LauncherMetricsTests {
    private let icon = CGRect(x: 100, y: 120, width: 72, height: 72)

    @Test func unselectedSourceRectIsUnchanged() {
        #expect(
            LauncherMetrics.launchIconRect(
                icon: icon,
                iconSize: 72,
                isSelected: false
            ) == icon
        )
    }

    @Test func selectedSourceRectMatchesTheLiftedAndScaledTile() {
        let rect = LauncherMetrics.launchIconRect(
            icon: icon,
            iconSize: 72,
            isSelected: true
        )
        #expect(abs(rect.width - 86.4) < 0.0001)
        #expect(abs(rect.height - 86.4) < 0.0001)
        #expect(abs(rect.midX - icon.midX) < 0.0001)
        #expect(abs(rect.midY - (icon.midY - 4.5)) < 0.0001)
    }

    @Test func growthKeepsTheIconCentered() {
        let source = LauncherMetrics.launchIconRect(
            icon: icon,
            iconSize: 72,
            isSelected: true
        )
        let target = LauncherMetrics.launchOverlayRect(from: source)
        #expect(abs(target.width - source.width * 1.12) < 0.0001)
        #expect(abs(target.midX - source.midX) < 0.0001)
        #expect(abs(target.midY - source.midY) < 0.0001)
    }
}

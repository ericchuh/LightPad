import CoreGraphics
import Foundation
import Testing
@testable import LightPad

@Suite("Wallpaper candidate safety")
struct WallpaperCandidateTests {
    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let desktopLevel = -100

    @Test func onlyWindowsAtOrBelowTheDesktopLevelQualify() {
        let windows = [
            windowInfo(id: 1, layer: desktopLevel),
            windowInfo(id: 2, layer: desktopLevel + 1)
        ]
        let candidates = WallpaperModel.orderedDesktopWallpaperCandidates(
            from: windows,
            screenBounds: screen,
            ownPID: 99,
            desktopLevel: desktopLevel,
            preferredWindowID: nil
        )
        #expect(candidates.map(\.windowID) == [1])
    }

    @Test func finderOwnAndPartiallyCoveringWindowsAreExcluded() {
        let finder = windowInfo(id: 1, layer: desktopLevel, owner: "Finder")
        let finderChinese = windowInfo(id: 2, layer: desktopLevel, owner: "访达")
        let own = windowInfo(id: 3, layer: desktopLevel, pid: 99)
        let partial = windowInfo(
            id: 4,
            layer: desktopLevel,
            frame: CGRect(x: 0, y: 0, width: 400, height: 800)
        )
        let candidates = WallpaperModel.orderedDesktopWallpaperCandidates(
            from: [finder, finderChinese, own, partial],
            screenBounds: screen,
            ownPID: 99,
            desktopLevel: desktopLevel,
            preferredWindowID: nil
        )
        #expect(candidates.isEmpty)
    }

    @Test func preferredWindowIsFirstOnlyAfterValidation() {
        let windows = [
            windowInfo(id: 11, layer: -100),
            windowInfo(id: 22, layer: -150),
            windowInfo(id: 33, layer: -200)
        ]
        let candidates = WallpaperModel.orderedDesktopWallpaperCandidates(
            from: windows,
            screenBounds: screen,
            ownPID: 99,
            desktopLevel: desktopLevel,
            preferredWindowID: 22
        )
        #expect(candidates.map(\.windowID) == [22, 11, 33])
    }

    @Test func recycledPreferredWindowIDCannotBypassTheDesktopLevelCheck() {
        let windows = [
            windowInfo(id: 9, layer: -150, owner: "Wallpaper"),
            windowInfo(id: 7, layer: 0, owner: "UnrelatedApp")
        ]
        let candidates = WallpaperModel.orderedDesktopWallpaperCandidates(
            from: windows,
            screenBounds: screen,
            ownPID: 99,
            desktopLevel: desktopLevel,
            preferredWindowID: 7
        )
        #expect(candidates.map(\.windowID) == [9])
    }

    private func windowInfo(
        id: UInt32,
        layer: Int,
        owner: String = "Wallpaper",
        pid: pid_t = 42,
        frame: CGRect? = nil,
        alpha: Double = 1
    ) -> [String: Any] {
        let frame = frame ?? screen
        return [
            kCGWindowNumber as String: NSNumber(value: id),
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowOwnerName as String: owner,
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowBounds as String: [
                "X": NSNumber(value: Double(frame.minX)),
                "Y": NSNumber(value: Double(frame.minY)),
                "Width": NSNumber(value: Double(frame.width)),
                "Height": NSNumber(value: Double(frame.height))
            ]
        ]
    }
}

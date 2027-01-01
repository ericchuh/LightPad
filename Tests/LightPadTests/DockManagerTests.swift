import Foundation
import Testing
@testable import LightPad

@Suite("Dock preference safety")
struct DockManagerTests {
    @Test func addFailsClosedWhenPersistentAppsIsUnavailable() throws {
        try withFixtureApp { appURL in
            let store = FakeDockStore()
            store.readResult = .failure(.unavailable)
            var backups = 0
            var restarts = 0
            let manager = DockManager(
                store: store,
                backupTiles: { _ in
                    backups += 1
                    return true
                },
                restartDock: { restarts += 1 }
            )

            #expect(manager.addApp(at: appURL) == false)
            #expect(store.writeCount == 0)
            #expect(backups == 0)
            #expect(restarts == 0)
        }
    }

    @Test func addFailsClosedWhenPersistentAppsIsMalformed() throws {
        try withFixtureApp { appURL in
            let store = FakeDockStore()
            store.readResult = .failure(.malformed)
            let manager = DockManager(
                store: store,
                backupTiles: { _ in true },
                restartDock: {}
            )

            #expect(manager.addApp(at: appURL) == false)
            #expect(store.writeCount == 0)
        }
    }

    @Test func addAcceptsAnExplicitlyEmptyDock() throws {
        try withFixtureApp { appURL in
            let store = FakeDockStore()
            store.readResult = .success([])
            var restarts = 0
            let manager = DockManager(
                store: store,
                backupTiles: { _ in true },
                restartDock: { restarts += 1 }
            )

            #expect(manager.addApp(at: appURL) == true)
            #expect(store.writeCount == 1)
            #expect(store.written.count == 1)
            #expect(restarts == 1)
        }
    }

    @Test func addPreservesExistingTilesAndBacksUpThePreviousList() throws {
        try withFixtureApp { appURL in
            let existing = [
                dockTile(
                    bundleIdentifier: "com.example.existing",
                    path: "/Applications/Existing.app"
                )
            ]
            let store = FakeDockStore()
            store.readResult = .success(existing)
            var backups: [[[String: Any]]] = []
            var restarts = 0
            let manager = DockManager(
                store: store,
                backupTiles: { tiles in
                    backups.append(tiles)
                    return true
                },
                restartDock: { restarts += 1 }
            )

            #expect(manager.addApp(at: appURL) == true)
            #expect(store.writeCount == 1)
            #expect(store.written.count == 2)
            #expect((store.written[0] as NSDictionary).isEqual(to: existing[0]))
            #expect(backups.count == 1)
            #expect(backups[0].count == 1)
            #expect((backups[0][0] as NSDictionary).isEqual(to: existing[0]))
            #expect(restarts == 1)
            let added = store.written[1]
            #expect(
                (added["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
                    == "com.example.lightpad.fixture"
            )
        }
    }

    @Test func addingAnAlreadyPinnedAppDoesNotWriteOrRestartDock() throws {
        try withFixtureApp { appURL in
            let existing = [
                dockTile(
                    bundleIdentifier: "com.example.lightpad.fixture",
                    path: appURL.path
                )
            ]
            let store = FakeDockStore()
            store.readResult = .success(existing)
            var restarts = 0
            let manager = DockManager(
                store: store,
                backupTiles: { _ in true },
                restartDock: { restarts += 1 }
            )

            #expect(manager.addApp(at: appURL) == true)
            #expect(store.writeCount == 0)
            #expect(restarts == 0)
        }
    }

    @Test func removeKeepsUnrelatedTilesAndAllTheirFields() throws {
        try withFixtureApp { appURL in
            let unrelated = dockTile(
                bundleIdentifier: "com.example.unrelated",
                path: "/Applications/Unrelated.app"
            )
            let target = dockTile(
                bundleIdentifier: "com.example.lightpad.fixture",
                path: appURL.path
            )
            let store = FakeDockStore()
            store.readResult = .success([unrelated, target])
            var restarts = 0
            let manager = DockManager(
                store: store,
                backupTiles: { _ in true },
                restartDock: { restarts += 1 }
            )

            #expect(
                manager.removeApp(
                    bundleIdentifier: "com.example.lightpad.fixture",
                    url: appURL
                ) == true
            )
            #expect(store.writeCount == 1)
            #expect(store.written.count == 1)
            #expect((store.written[0] as NSDictionary).isEqual(to: unrelated))
            #expect(restarts == 1)
        }
    }

    @Test func backupFailurePreventsAnyDockWrite() throws {
        try withFixtureApp { appURL in
            let store = FakeDockStore()
            store.readResult = .success([])
            let manager = DockManager(
                store: store,
                backupTiles: { _ in false },
                restartDock: {}
            )

            #expect(manager.addApp(at: appURL) == false)
            #expect(store.writeCount == 0)
        }
    }

    @Test func writeFailureDoesNotRestartDock() throws {
        try withFixtureApp { appURL in
            let store = FakeDockStore()
            store.readResult = .success([])
            store.writeSucceeds = false
            var restarts = 0
            let manager = DockManager(
                store: store,
                backupTiles: { _ in true },
                restartDock: { restarts += 1 }
            )

            #expect(manager.addApp(at: appURL) == false)
            #expect(store.writeCount == 1)
            #expect(restarts == 0)
        }
    }

    @Test func readBackMismatchDoesNotRestartDock() throws {
        try withFixtureApp { appURL in
            let store = FakeDockStore()
            store.readResult = .success([])
            store.readbackResult = .success([])
            var restarts = 0
            let manager = DockManager(
                store: store,
                backupTiles: { _ in true },
                restartDock: { restarts += 1 }
            )

            #expect(manager.addApp(at: appURL) == false)
            #expect(store.writeCount == 1)
            #expect(restarts == 0)
        }
    }

    @Test func invalidAppURLIsRejectedBeforeReadingDockPreferences() throws {
        let store = FakeDockStore()
        store.readResult = .success([])
        var reads = 0
        store.onRead = { reads += 1 }
        let manager = DockManager(
            store: store,
            backupTiles: { _ in true },
            restartDock: {}
        )

        #expect(
            manager.addApp(
                at: URL(fileURLWithPath: "/definitely/not/an/app.txt")
            ) == false
        )
        #expect(reads == 0)
        #expect(store.writeCount == 0)
    }
}

private final class FakeDockStore: DockPreferencesStore {
    var readResult: Result<[[String: Any]], DockStoreFailure> = .success([])
    var readbackResult: Result<[[String: Any]], DockStoreFailure>?
    var writeSucceeds = true
    var onRead: (() -> Void)?
    private(set) var writeCount = 0
    private(set) var written: [[String: Any]] = []
    private var hasWritten = false

    func readPersistentApps() -> Result<[[String: Any]], DockStoreFailure> {
        onRead?()
        if hasWritten, let readbackResult {
            return readbackResult
        }
        return readResult
    }

    func writePersistentApps(_ tiles: [[String: Any]]) -> Bool {
        writeCount += 1
        written = tiles
        guard writeSucceeds else { return false }
        hasWritten = true
        if readbackResult == nil {
            readResult = .success(tiles)
        }
        return true
    }
}

private func withFixtureApp(_ body: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("LightPadDockTests-\(UUID().uuidString)", isDirectory: true)
    let appURL = root.appendingPathComponent("Fixture.app", isDirectory: true)
    let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(
        at: contentsURL,
        withIntermediateDirectories: true
    )
    defer {
        try? FileManager.default.removeItem(at: root)
    }
    let info: [String: Any] = [
        "CFBundleIdentifier": "com.example.lightpad.fixture",
        "CFBundleName": "Fixture",
        "CFBundlePackageType": "APPL",
        "CFBundleExecutable": "Fixture"
    ]
    let data = try PropertyListSerialization.data(
        fromPropertyList: info,
        format: .xml,
        options: 0
    )
    try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
    try body(appURL)
}

private func dockTile(
    bundleIdentifier: String,
    path: String
) -> [String: Any] {
    [
        "GUID": 1,
        "tile-type": "file-tile",
        "tile-data": [
            "bundle-identifier": bundleIdentifier,
            "file-label": "Fixture",
            "file-data": [
                "_CFURLString": URL(fileURLWithPath: path).absoluteString,
                "_CFURLStringType": 15
            ],
            "custom-preserved-field": "keep-me"
        ]
    ]
}

import AppKit

enum DockStoreFailure: Error {
    case unavailable
    case malformed
}

protocol DockPreferencesStore {
    func readPersistentApps() -> Result<[[String: Any]], DockStoreFailure>
    func writePersistentApps(_ tiles: [[String: Any]]) -> Bool
}

struct UserDefaultsDockStore: DockPreferencesStore {
    private static let domain = "com.apple.dock"
    private static let appsKey = "persistent-apps"

    func readPersistentApps() -> Result<[[String: Any]], DockStoreFailure> {
        guard let defaults = UserDefaults(suiteName: Self.domain),
              let raw = defaults.object(forKey: Self.appsKey)
        else { return .failure(.unavailable) }
        guard let tiles = raw as? [[String: Any]] else {
            return .failure(.malformed)
        }
        return .success(tiles)
    }

    func writePersistentApps(_ tiles: [[String: Any]]) -> Bool {
        guard let defaults = UserDefaults(suiteName: Self.domain) else { return false }
        defaults.set(tiles, forKey: Self.appsKey)
        defaults.synchronize()
        return true
    }
}

/// Reads and edits the Dock's persistent (pinned) application list.
///
/// The Dock's `persistent-apps` preference only contains apps that were
/// explicitly added to the Dock. An app that is merely running has a transient
/// Dock icon and is deliberately not counted as pinned here.
///
/// Mutations fail closed. If the preference cannot be read, is malformed, or
/// cannot be backed up, nothing is written. After a write the full list is read
/// back; Dock is restarted only if the verified value matches what was written.
final class DockManager {
    static let shared = DockManager()

    private let store: DockPreferencesStore
    private let backupTiles: ([[String: Any]]) -> Bool
    private let restartDockHandler: () -> Void

    init(
        store: DockPreferencesStore = UserDefaultsDockStore(),
        backupTiles: (([[String: Any]]) -> Bool)? = nil,
        restartDock: (() -> Void)? = nil
    ) {
        self.store = store
        self.backupTiles = backupTiles ?? { DockManager.writeBackup($0) }
        self.restartDockHandler = restartDock ?? { DockManager.restartDockProcess() }
    }

    private func readTiles() -> [[String: Any]]? {
        guard case .success(let tiles) = store.readPersistentApps() else { return nil }
        return tiles
    }

    private func bundleIdentifier(of tile: [String: Any]) -> String? {
        (tile["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
    }

    private func url(of tile: [String: Any]) -> URL? {
        guard let tileData = tile["tile-data"] as? [String: Any],
              let fileData = tileData["file-data"] as? [String: Any],
              let raw = fileData["_CFURLString"] as? String
        else { return nil }
        if raw.hasPrefix("file:") {
            return URL(string: raw)
        }
        return URL(fileURLWithPath: raw)
    }

    static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private func keys(for tiles: [[String: Any]]) -> Set<String> {
        var result = Set<String>()
        for tile in tiles {
            if let identifier = bundleIdentifier(of: tile) {
                result.insert("bundle:\(identifier)")
            }
            if let tileURL = url(of: tile) {
                result.insert("path:\(Self.normalizedPath(tileURL))")
            }
        }
        return result
    }

    /// Returns `nil` when Dock preferences could not be read, so callers can
    /// keep the last known UI state instead of treating every app as unpinned.
    func pinnedKeys() -> Set<String>? {
        guard let tiles = readTiles() else { return nil }
        return keys(for: tiles)
    }

    func isPinned(bundleIdentifier: String?, url: URL) -> Bool {
        guard let tiles = readTiles() else { return false }
        return contains(tiles, bundleIdentifier: bundleIdentifier, url: url)
    }

    @discardableResult
    func addApp(at url: URL) -> Bool {
        guard isValidAppURL(url) else {
            NSLog("LightPad: refusing to add \(url.path) to the Dock because it is not a valid app bundle")
            return false
        }
        guard let tiles = readTiles() else {
            NSLog("LightPad: refusing to add \(url.path) to the Dock because persistent-apps could not be read")
            return false
        }
        let bundle = Bundle(url: url)
        if contains(tiles, bundleIdentifier: bundle?.bundleIdentifier, url: url) {
            return true
        }
        var updated = tiles
        updated.append(makeTile(for: url, bundle: bundle))
        return commit(previous: tiles, updated: updated)
    }

    @discardableResult
    func removeApp(bundleIdentifier: String?, url: URL) -> Bool {
        guard let tiles = readTiles() else {
            NSLog("LightPad: refusing to remove \(url.path) from the Dock because persistent-apps could not be read")
            return false
        }
        let targetPath = Self.normalizedPath(url)
        let filtered = tiles.filter { tile in
            if let bundleIdentifier, self.bundleIdentifier(of: tile) == bundleIdentifier {
                return false
            }
            if let tileURL = self.url(of: tile), Self.normalizedPath(tileURL) == targetPath {
                return false
            }
            return true
        }
        guard filtered.count != tiles.count else { return true }
        return commit(previous: tiles, updated: filtered)
    }

    private func contains(
        _ tiles: [[String: Any]],
        bundleIdentifier: String?,
        url: URL
    ) -> Bool {
        let targetPath = Self.normalizedPath(url)
        for tile in tiles {
            if let bundleIdentifier, self.bundleIdentifier(of: tile) == bundleIdentifier {
                return true
            }
            if let tileURL = self.url(of: tile), Self.normalizedPath(tileURL) == targetPath {
                return true
            }
        }
        return false
    }

    private func isValidAppURL(_ url: URL) -> Bool {
        url.isFileURL
            && url.pathExtension.lowercased() == "app"
            && FileManager.default.fileExists(atPath: url.path)
    }

    private func makeTile(for url: URL, bundle: Bundle?) -> [String: Any] {
        var fileURLString = url.absoluteString
        if !fileURLString.hasSuffix("/") {
            fileURLString += "/"
        }

        var tileData: [String: Any] = [
            "file-data": [
                "_CFURLString": fileURLString,
                "_CFURLStringType": 15
            ],
            "file-label": FileManager.default.displayName(atPath: url.path),
            "file-type": 41,
            "dock-extra": 0,
            "is-beta": 0
        ]
        let hfsEpoch = Date(timeIntervalSince1970: -2_082_844_800)
        var modDate = Date()
        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
           let value = values.contentModificationDate {
            modDate = value
        }
        var parentModDate = Date()
        if let values = try? url.deletingLastPathComponent()
            .resourceValues(forKeys: [.contentModificationDateKey]),
           let value = values.contentModificationDate {
            parentModDate = value
        }
        tileData["file-mod-date"] = Int(modDate.timeIntervalSince(hfsEpoch))
        tileData["parent-mod-date"] = Int(parentModDate.timeIntervalSince(hfsEpoch))
        if let identifier = bundle?.bundleIdentifier {
            tileData["bundle-identifier"] = identifier
        }
        if let bookmark = try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            tileData["book"] = bookmark
        }

        return [
            "GUID": Int.random(in: 1...Int(UInt32.max)),
            "tile-data": tileData,
            "tile-type": "file-tile"
        ]
    }

    private func commit(
        previous: [[String: Any]],
        updated: [[String: Any]]
    ) -> Bool {
        guard backupTiles(previous) else {
            NSLog("LightPad: refusing to modify the Dock because persistent-apps could not be backed up")
            return false
        }
        guard store.writePersistentApps(updated) else {
            NSLog("LightPad: failed to write Dock persistent-apps")
            return false
        }
        guard case .success(let readBack) = store.readPersistentApps(),
              Self.tilesEqual(updated, readBack)
        else {
            NSLog("LightPad: Dock persistent-apps write verification failed; Dock was not restarted")
            return false
        }
        restartDockHandler()
        return true
    }

    private static func tilesEqual(
        _ lhs: [[String: Any]],
        _ rhs: [[String: Any]]
    ) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (left, right) in zip(lhs, rhs) {
            guard (left as NSDictionary).isEqual(to: right) else { return false }
        }
        return true
    }

    private static func writeBackup(_ tiles: [[String: Any]]) -> Bool {
        guard let supportDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
        else { return false }
        let directory = supportDirectory.appendingPathComponent("LightPad", isDirectory: true)
        let url = directory.appendingPathComponent("dock-persistent-apps-backup.plist")
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let data = try PropertyListSerialization.data(
                fromPropertyList: tiles,
                format: .xml,
                options: 0
            )
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            NSLog("LightPad: failed to back up Dock persistent-apps: \(error.localizedDescription)")
            return false
        }
    }

    private static func restartDockProcess() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        do {
            try process.run()
        } catch {
            NSLog("LightPad: failed to restart Dock: \(error.localizedDescription)")
        }
    }
}

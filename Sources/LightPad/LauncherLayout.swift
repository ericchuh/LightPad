import AppKit

struct LauncherFolder: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var appIDs: [String]
}

enum LauncherLayoutRef: Codable, Equatable {
    case app(String)
    case folder(LauncherFolder)

    var id: String {
        switch self {
        case .app(let id):
            return id
        case .folder(let folder):
            return folder.id
        }
    }

    private enum CodingKeys: String, CodingKey {
        case appID
        case folder
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let folder = try container.decodeIfPresent(LauncherFolder.self, forKey: .folder) {
            self = .folder(folder)
        } else {
            self = .app(try container.decode(String.self, forKey: .appID))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .app(let id):
            try container.encode(id, forKey: .appID)
        case .folder(let folder):
            try container.encode(folder, forKey: .folder)
        }
    }
}

struct LauncherLayoutState: Codable {
    var entries: [LauncherLayoutRef]
}

enum LauncherEntry: Identifiable, Equatable {
    case app(AppItem)
    case folder(LauncherFolder)

    var id: String {
        switch self {
        case .app(let item):
            return item.id
        case .folder(let folder):
            return folder.id
        }
    }

    var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }

    var appItem: AppItem? {
        if case .app(let item) = self { return item }
        return nil
    }

    var folder: LauncherFolder? {
        if case .folder(let folder) = self { return folder }
        return nil
    }
}

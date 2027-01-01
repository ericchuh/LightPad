import AppKit

struct AppItem: Identifiable {
    let id: String
    let url: URL
    let name: String
    let bundleIdentifier: String?
    let category: AppCategory
    let icon: NSImage
    let searchKeys: [AppSearchKey]
}

extension AppItem: Equatable {
    static func == (lhs: AppItem, rhs: AppItem) -> Bool {
        lhs.id == rhs.id
    }
}

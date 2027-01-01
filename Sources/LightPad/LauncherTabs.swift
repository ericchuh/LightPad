import AppKit
import CoreGraphics

/// The fixed system-like app groups shown in the launcher tab bar.
enum AppCategory: String, CaseIterable, Codable, Identifiable {
    case productivityFinance
    case utilities
    case entertainment
    case social
    case creativity
    case informationReading
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .productivityFinance:
            return "效率与财务"
        case .utilities:
            return "工具"
        case .entertainment:
            return "娱乐"
        case .social:
            return "社交"
        case .creativity:
            return "创意"
        case .informationReading:
            return "信息与阅读"
        case .other:
            return "其他"
        }
    }

    /// Maps the category Apple stores in `LSApplicationCategoryType` to the
    /// groups used by the system Apps view. Apps without a category, or with
    /// a category that has no matching group, fall back to “其他”.
    static func category(for rawType: String?) -> AppCategory {
        guard let rawType, !rawType.isEmpty else { return .other }
        let lower = rawType.lowercased()
        let prefix = "public.app-category."
        let type = lower.hasPrefix(prefix)
            ? String(lower.dropFirst(prefix.count))
            : lower

        switch type {
        case "productivity", "finance", "business":
            return .productivityFinance
        case "utilities", "developer-tools":
            return .utilities
        case "entertainment", "video", "music", "games":
            return .entertainment
        case "social-networking":
            return .social
        case "graphics-design", "photography":
            return .creativity
        case "books", "education", "news", "reference",
             "magazines-newspapers", "weather":
            return .informationReading
        default:
            if type.hasSuffix("-games") {
                return .entertainment
            }
            return .other
        }
    }
}

enum LauncherTab: Hashable, Identifiable {
    case all
    case favorites
    case category(AppCategory)
    case custom

    var id: String {
        switch self {
        case .all:
            return "all"
        case .favorites:
            return "favorites"
        case .category(let category):
            return "category:\(category.rawValue)"
        case .custom:
            return "custom"
        }
    }

    var isCategory: Bool {
        if case .category = self { return true }
        return false
    }

    static let fixedTitleList: [String] =
        ["全部", "常用"] + AppCategory.allCases.map(\.title)

    static let fixedTitles: Set<String> = Set(fixedTitleList)

    func title(customName: String) -> String {
        switch self {
        case .all:
            return "全部"
        case .favorites:
            return "常用"
        case .category(let category):
            return category.title
        case .custom:
            return customName
        }
    }

    init?(id: String) {
        if id == "all" {
            self = .all
            return
        }
        if id == "favorites" {
            self = .favorites
            return
        }
        if id == "custom" {
            self = .custom
            return
        }
        let prefix = "category:"
        guard id.hasPrefix(prefix),
              let category = AppCategory(rawValue: String(id.dropFirst(prefix.count)))
        else { return nil }
        self = .category(category)
    }
}

struct CustomLauncherTab: Codable, Equatable {
    var name: String
    var appIDs: [String]
    var iconLimit: Int

    static let defaultName = "自定义"
    static let defaultIconLimit = 20

    init(
        name: String = CustomLauncherTab.defaultName,
        appIDs: [String] = [],
        iconLimit: Int = CustomLauncherTab.defaultIconLimit
    ) {
        self.name = name
        self.appIDs = appIDs
        self.iconLimit = iconLimit
    }

    func sanitized() -> CustomLauncherTab {
        var result = self
        result.name = FolderNameRules.limited(name)
        result.iconLimit = min(max(iconLimit, 1), 100)
        var seen = Set<String>()
        result.appIDs = appIDs.filter { seen.insert($0).inserted }
        return result
    }
}

struct LauncherTabSettings: Codable, Equatable {
    var editingEnabled: Bool
    var favoritesLimit: Int
    var customTab: CustomLauncherTab?
    var customTabVisible: Bool

    static let standard = LauncherTabSettings(
        editingEnabled: false,
        favoritesLimit: 20,
        customTab: nil,
        customTabVisible: true
    )

    init(
        editingEnabled: Bool = false,
        favoritesLimit: Int = 20,
        customTab: CustomLauncherTab? = nil,
        customTabVisible: Bool = true
    ) {
        self.editingEnabled = editingEnabled
        self.favoritesLimit = favoritesLimit
        self.customTab = customTab
        self.customTabVisible = customTabVisible
    }

    var showsCustomTab: Bool {
        customTab != nil && customTabVisible
    }

    private enum CodingKeys: String, CodingKey {
        case editingEnabled
        case favoritesLimit
        case customTab
        case customTabVisible
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        editingEnabled = try container.decodeIfPresent(
            Bool.self,
            forKey: .editingEnabled
        ) ?? false
        favoritesLimit = try container.decodeIfPresent(
            Int.self,
            forKey: .favoritesLimit
        ) ?? 20
        customTab = try container.decodeIfPresent(
            CustomLauncherTab.self,
            forKey: .customTab
        )
        // Existing installs predate the visibility switch, so a saved custom
        // tab must remain visible until the user explicitly hides it.
        customTabVisible = try container.decodeIfPresent(
            Bool.self,
            forKey: .customTabVisible
        ) ?? true
    }

    func sanitized() -> LauncherTabSettings {
        var result = self
        result.favoritesLimit = min(max(favoritesLimit, 1), 100)
        result.customTab = customTab?.sanitized()
        if customTab == nil {
            result.customTabVisible = true
        }
        return result
    }
}

/// Shared pill geometry for the SwiftUI tab bar and the AppKit drag hit-testing.
enum LauncherTabBarMetrics {
    static let height = LauncherMetrics.tabBarHeight
    static let horizontalPadding = LauncherMetrics.tabBarHorizontalPadding
    static let pillSpacing = LauncherMetrics.tabBarPillSpacing

    struct PillFrame {
        let rect: CGRect

        var width: CGFloat { rect.width }
    }

    static func frames(
        titles: [String],
        viewportWidth: CGFloat,
        viewportHeight: CGFloat
    ) -> [PillFrame] {
        layout(
            titles: titles,
            viewportWidth: viewportWidth,
            top: LauncherMetrics.tabBarTop(viewportHeight: viewportHeight)
        )
    }

    static func pillFrames(
        titles: [String],
        viewportWidth: CGFloat
    ) -> [PillFrame] {
        layout(titles: titles, viewportWidth: viewportWidth, top: 0)
    }

    private static func layout(
        titles: [String],
        viewportWidth: CGFloat,
        top: CGFloat
    ) -> [PillFrame] {
        guard !titles.isEmpty else { return [] }
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        // All tabs share one width. The fixed tab titles decide that width;
        // a longer custom name is scaled down inside the same frame.
        let naturalWidth = LauncherTab.fixedTitleList.map { title -> CGFloat in
            let textWidth = (title as NSString)
                .size(withAttributes: [.font: font])
                .width
            return max(56, ceil(textWidth) + horizontalPadding * 2)
        }.max() ?? 56
        let count = titles.count
        let available = max(viewportWidth - 32, 1)
        var spacing = pillSpacing
        let maxWidth = (available - spacing * CGFloat(max(count - 1, 0)))
            / CGFloat(count)
        let width = max(44, min(naturalWidth, maxWidth))
        var total = width * CGFloat(count)
            + spacing * CGFloat(max(count - 1, 0))
        if total > available, count > 1 {
            spacing = max(3, floor((available - width * CGFloat(count))
                / CGFloat(count - 1)))
            total = width * CGFloat(count)
                + spacing * CGFloat(count - 1)
        }

        let leading = max((viewportWidth - total) / 2, 8)
        var x = leading
        var result: [PillFrame] = []
        result.reserveCapacity(count)
        for _ in titles {
            result.append(
                PillFrame(
                    rect: CGRect(x: x, y: top, width: width, height: height)
                )
            )
            x += width + spacing
        }
        return result
    }
}

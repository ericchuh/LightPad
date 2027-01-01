import Foundation
import Testing
@testable import LightPad

@Suite("Launcher tabs and settings")
struct LauncherTabsTests {
    @Test func tabIdentifiersRoundTrip() {
        for tab in [
            LauncherTab.all,
            .favorites,
            .category(.utilities),
            .category(.informationReading),
            .custom
        ] {
            #expect(LauncherTab(id: tab.id) == tab)
        }
        #expect(LauncherTab(id: "unknown-tab") == nil)
    }

    @Test func titlesAndFixedOrder() {
        #expect(LauncherTab.all.title(customName: "自定义") == "全部")
        #expect(LauncherTab.favorites.title(customName: "自定义") == "常用")
        #expect(LauncherTab.category(.creativity).title(customName: "自定义") == "创意")
        #expect(LauncherTab.custom.title(customName: "我的常用") == "我的常用")
        #expect(
            LauncherTab.fixedTitleList
                == ["全部", "常用"] + AppCategory.allCases.map(\.title)
        )
    }

    @Test func customTabSettingsDecodeAndSanitize() throws {
        let json = """
        {
          "editingEnabled": true,
          "favoritesLimit": 1,
          "customTab": {
            "name": "自定义",
            "appIDs": ["a", "a", "b"],
            "iconLimit": 500
          },
          "customTabVisible": false
        }
        """
        let settings = try JSONDecoder().decode(
            LauncherTabSettings.self,
            from: Data(json.utf8)
        ).sanitized()

        #expect(settings.editingEnabled)
        #expect(settings.favoritesLimit == 1)
        #expect(settings.customTab?.appIDs == ["a", "b"])
        #expect(settings.customTab?.iconLimit == 100)
        #expect(settings.customTabVisible == false)
        #expect(settings.showsCustomTab == false)
    }

    @Test func legacySettingsKeepACustomTabVisible() throws {
        let json = """
        {
          "editingEnabled": true,
          "favoritesLimit": 20,
          "customTab": {
            "name": "自定义",
            "appIDs": [],
            "iconLimit": 20
          }
        }
        """
        let settings = try JSONDecoder().decode(
            LauncherTabSettings.self,
            from: Data(json.utf8)
        )
        #expect(settings.customTabVisible == true)
        #expect(settings.showsCustomTab == true)
    }

    @Test func visibilityResetWhenThereIsNoCustomTab() throws {
        let json = """
        {
          "editingEnabled": false,
          "favoritesLimit": 20,
          "customTabVisible": false
        }
        """
        let settings = try JSONDecoder().decode(
            LauncherTabSettings.self,
            from: Data(json.utf8)
        ).sanitized()
        #expect(settings.customTab == nil)
        #expect(settings.customTabVisible == true)
        #expect(settings.showsCustomTab == false)
    }

    @Test func settingsEncodingRoundTrips() throws {
        let settings = LauncherTabSettings(
            editingEnabled: true,
            favoritesLimit: 35,
            customTab: CustomLauncherTab(
                name: "常用",
                appIDs: ["/Applications/Example.app"],
                iconLimit: 12
            ),
            customTabVisible: false
        )
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(LauncherTabSettings.self, from: data) == settings)
    }
}

@Suite("Categories and name limits")
struct LauncherCategoryTests {
    @Test func categoryMappingUsesSystemCategoryTypes() {
        #expect(AppCategory.category(for: nil) == .other)
        #expect(AppCategory.category(for: "") == .other)
        #expect(AppCategory.category(for: "public.app-category.productivity") == .productivityFinance)
        #expect(AppCategory.category(for: "public.app-category.finance") == .productivityFinance)
        #expect(AppCategory.category(for: "public.app-category.developer-tools") == .utilities)
        #expect(AppCategory.category(for: "public.app-category.graphics-design") == .creativity)
        #expect(AppCategory.category(for: "public.app-category.puzzle-games") == .entertainment)
        #expect(AppCategory.category(for: "public.app-category.weather") == .informationReading)
        #expect(AppCategory.category(for: "public.app-category.unknown") == .other)
    }

    @Test func folderNameCharacterLimitsAreIndependent() {
        #expect(FolderNameRules.limited("一二三四五六七八九") == "一二三四五六七八")
        #expect(FolderNameRules.limited(String(repeating: "a", count: 30)).count == 25)
        #expect(
            FolderNameRules.limited("一二三四五六七八" + String(repeating: "b", count: 25)).count
                == 33
        )
        #expect(FolderNameRules.limited("") == "")
    }
}

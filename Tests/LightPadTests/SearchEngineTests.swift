import AppKit
import Testing
@testable import LightPad

@Suite("Search engine")
struct SearchEngineTests {
    private func app(_ name: String, id: String? = nil) -> AppItem {
        AppItem(
            id: id ?? "/Applications/\(name).app",
            url: URL(fileURLWithPath: "/Applications/\(name).app"),
            name: name,
            bundleIdentifier: nil,
            category: .other,
            icon: NSImage(size: .zero),
            searchKeys: [SearchEngine.searchKey(for: name)]
        )
    }

    @Test func emptyQueryReturnsAllAppsInPlace() {
        let apps = [app("Mail"), app("Maps")]
        #expect(SearchEngine.search(query: "  ", apps: apps, usageBoost: { _ in 0 }) == apps)
    }

    @Test func exactMatchOutranksLongerPrefixMatch() {
        let apps = [app("Visual Studio Code"), app("Visual Studio")]
        let results = SearchEngine.search(
            query: "visualstudio",
            apps: apps,
            usageBoost: { _ in 0 }
        )
        #expect(results.map(\.name) == ["Visual Studio", "Visual Studio Code"])
    }

    @Test func usageBoostBreaksAnOtherwiseTiedPrefixMatch() {
        let apps = [app("Mail"), app("Maps")]
        let results = SearchEngine.search(query: "ma", apps: apps) { id in
            id.hasSuffix("Maps.app") ? 20 : 0
        }
        #expect(results.map(\.name) == ["Maps", "Mail"])
    }

    @Test func unmatchedAppsAreExcluded() {
        let apps = [app("Mail"), app("Safari")]
        let results = SearchEngine.search(query: "saf", apps: apps, usageBoost: { _ in 0 })
        #expect(results.map(\.name) == ["Safari"])
    }

    @Test func directChineseNameMatches() {
        let apps = [app("微信"), app("支付宝")]
        let results = SearchEngine.search(query: "微信", apps: apps, usageBoost: { _ in 0 })
        #expect(results.map(\.name) == ["微信"])
    }
}

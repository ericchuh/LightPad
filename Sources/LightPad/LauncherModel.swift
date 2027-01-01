import AppKit
import Combine

final class FolderRenameDraft: ObservableObject {
    @Published var text: String = ""
}

enum FolderNameRules {
    static let maxHanCharacters = 8
    static let maxOtherCharacters = 25

    /// Chinese characters and the remaining characters have separate limits.
    /// English letters, spaces and symbols each consume one of the 25
    /// non-Chinese positions.
    static func limited(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var hanCount = 0
        var otherCount = 0

        for character in text {
            let isHan = character.unicodeScalars.contains(where: isHanScalar)
            if isHan {
                guard hanCount < maxHanCharacters else { break }
                hanCount += 1
            } else {
                guard otherCount < maxOtherCharacters else { break }
                otherCount += 1
            }
            result.append(character)
        }
        return result
    }

    private static func isHanScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xF900...0xFAFF,
             0x20000...0x2A6DF,
             0x2A700...0x2EBEF,
             0x2F800...0x2FA1F,
             0x30000...0x323AF:
            return true
        default:
            return false
        }
    }
}

final class LauncherModel: ObservableObject {
    @Published private(set) var allApps: [AppItem] = []
    @Published private(set) var visibleEntries: [LauncherEntry] = []
    @Published private(set) var runningBundleIDs: Set<String> = []
    @Published private(set) var pinnedDockKeys: Set<String> = []
    @Published private(set) var isScanning = false
    /// Drives the launcher's content scale (0...1). Normal show/hide and the
    /// four-finger gesture both animate this value; the background follows the
    /// window's alpha instead so it can stay edge-to-edge while content zooms.
    @Published var presentationProgress: CGFloat = 1
    /// The tile currently flying into its launch animation; hidden in the
    /// grid so the enlarged overlay icon does not show a duplicate underneath.
    @Published var launchingItemID: String?
    @Published var selectionIndex: Int?
    @Published var columns: Int = 7
    @Published var keyboardNavigating = false
    @Published var isEditing = false
    @Published var draggingEntryID: String?
    @Published var folderPreviewTargetID: String?
    @Published private(set) var renamingFolderID: String?
    @Published private(set) var openFolderID: String?
    @Published private(set) var activeTab: LauncherTab = .all
    @Published private(set) var tabSettings: LauncherTabSettings = .standard
    @Published var tabDropTarget: LauncherTab?
    @Published private(set) var paginationEnabled = false
    @Published private(set) var pageCapacity = 0
    @Published private(set) var currentPage = 0
    @Published private(set) var pageCount = 1
    let folderNameDraft = FolderRenameDraft()

    @Published var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            if !trimmedQuery.isEmpty {
                if renamingFolderID != nil {
                    commitRenameFolder()
                }
                if isEditing { isEditing = false }
                openFolderID = nil
                draggingEntryID = nil
                folderPreviewTargetID = nil
            }
            refreshVisible(resetSelection: true)
        }
    }

    let focus = FocusCoordinator()
    var onLaunchRequested: ((AppItem) -> Void)?
    var onDismissRequested: (() -> Void)?
    var onShowInfoRequested: ((AppItem) -> Void)?
    var onQuickLookRequested: ((AppItem) -> Void)?
    var onShareRequested: ((AppItem) -> Void)?
    /// Mirrors the grid's current vertical scroll offset for global hit-testing.
    var viewportScrollOffset: CGFloat = 0

    var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    var isRenamingFolder: Bool {
        renamingFolderID != nil
    }

    var isShowingFolder: Bool {
        openFolderID != nil && !isSearching
    }

    var showsTabBar: Bool {
        !isSearching && !isShowingFolder && !allApps.isEmpty
    }

    var isPaginating: Bool {
        paginationEnabled && !isSearching && !isShowingFolder && pageCapacity > 0
    }

    var tabs: [LauncherTab] {
        var result: [LauncherTab] = [.all, .favorites]
        result.append(contentsOf: AppCategory.allCases.map { .category($0) })
        if showsCustomTab {
            result.append(.custom)
        }
        return result
    }

    var tabTitles: [String] {
        tabs.map { $0.title(customName: customTabDisplayName) }
    }

    var hasCustomTab: Bool {
        tabSettings.customTab != nil
    }

    /// The custom tab can exist without appearing in the tab bar. Hiding it
    /// keeps its name and app list intact so it can be brought back later.
    var showsCustomTab: Bool {
        tabSettings.showsCustomTab
    }

    var customTabDisplayName: String {
        guard let custom = tabSettings.customTab else { return "" }
        let trimmed = custom.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || LauncherTab.fixedTitles.contains(trimmed) {
            return CustomLauncherTab.defaultName
        }
        return trimmed
    }

    var currentFolder: LauncherFolder? {
        openFolderID.flatMap { folderRef(id: $0) }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private let scanner = AppScanner()
    private let usage = UsageStore()
    private var pageByTab: [LauncherTab: Int] = [:]
    private var tabEntries: [LauncherEntry] = []
    private var lastScanDate: Date?
    private var iconThemeSignature: String?
    private var needsRescanAfterScan = false
    private var appByID: [String: AppItem] = [:]
    private var layoutRefs: [LauncherLayoutRef] = []
    private let layoutDefaultsKey = "launcherLayoutV1"
    private let tabSettingsDefaultsKey = "launcherTabSettingsV1"
    private let activeTabDefaultsKey = "launcherActiveTabV1"
    private var lastScrollTime: TimeInterval = 0
    private var pendingHoverIndex: Int?
    private var pendingHoverWorkItem: DispatchWorkItem?

    init() {
        loadLayout()
        loadTabSettings()
        loadActiveTab()
    }

    // MARK: - Tabs

    func updatePagination(enabled: Bool, pageCapacity: Int) {
        let capacity = max(0, pageCapacity)
        guard paginationEnabled != enabled || self.pageCapacity != capacity else {
            return
        }
        paginationEnabled = enabled
        self.pageCapacity = capacity
        if !enabled {
            pageByTab.removeAll()
            currentPage = 0
        }
        applyPagination(resetSelection: false)
    }

    func nextPage() {
        changePage(by: 1)
    }

    func previousPage() {
        changePage(by: -1)
    }

    private func changePage(by delta: Int) {
        guard isPaginating, delta != 0 else { return }
        let target = currentPage + delta
        guard target >= 0, target < pageCount else { return }
        currentPage = target
        pageByTab[activeTab] = target
        applyPagination(resetSelection: true)
    }

    func selectTab(_ tab: LauncherTab) {
        guard !isSearching, !isShowingFolder, tabs.contains(tab) else { return }
        guard tab != activeTab else { return }
        if renamingFolderID != nil {
            commitRenameFolder()
        }
        if isEditing {
            endEditing()
        }
        openFolderID = nil
        draggingEntryID = nil
        folderPreviewTargetID = nil
        tabDropTarget = nil
        if paginationEnabled {
            pageByTab[activeTab] = currentPage
        }
        activeTab = tab
        if paginationEnabled {
            currentPage = pageByTab[tab] ?? 0
        } else {
            currentPage = 0
        }
        selectionIndex = nil
        keyboardNavigating = false
        viewportScrollOffset = 0
        saveActiveTab()
        refreshVisible(resetSelection: true)
        focus.focusSearchField()
    }

    func setTabEditingEnabled(_ enabled: Bool) {
        if !enabled {
            commitCustomTabName()
        }
        mutateTabSettings({ $0.editingEnabled = enabled }, refresh: false)
    }

    func setFavoritesLimit(_ limit: Int) {
        guard tabSettings.editingEnabled else { return }
        mutateTabSettings({ $0.favoritesLimit = limit }, refresh: true)
    }

    func createCustomTab() {
        guard tabSettings.editingEnabled, tabSettings.customTab == nil else { return }
        mutateTabSettings(
            {
                $0.customTab = CustomLauncherTab()
                $0.customTabVisible = true
            },
            refresh: true
        )
    }

    func removeCustomTab() {
        guard tabSettings.editingEnabled, tabSettings.customTab != nil else { return }
        mutateTabSettings({ $0.customTab = nil }, refresh: true)
    }

    func setCustomTabVisible(_ visible: Bool) {
        guard tabSettings.customTab != nil else { return }
        mutateTabSettings({ $0.customTabVisible = visible }, refresh: true)
    }

    func clearCustomTabApps() {
        guard tabSettings.editingEnabled,
              let custom = tabSettings.customTab,
              !custom.appIDs.isEmpty
        else { return }
        mutateTabSettings({ $0.customTab?.appIDs.removeAll() }, refresh: true)
    }

    func setCustomTabName(_ name: String) {
        guard tabSettings.editingEnabled, tabSettings.customTab != nil else { return }
        let limited = FolderNameRules.limited(name)
        mutateTabSettings({ $0.customTab?.name = limited }, refresh: false)
    }

    func commitCustomTabName() {
        guard var custom = tabSettings.customTab else { return }
        let trimmed = custom.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = FolderNameRules.limited(trimmed)
        if name.isEmpty || LauncherTab.fixedTitles.contains(name) {
            name = CustomLauncherTab.defaultName
        }
        guard name != custom.name else { return }
        custom.name = name
        mutateTabSettings({ $0.customTab = custom }, refresh: false)
    }

    func setCustomTabIconLimit(_ limit: Int) {
        guard tabSettings.editingEnabled, tabSettings.customTab != nil else { return }
        mutateTabSettings({ $0.customTab?.iconLimit = limit }, refresh: true)
    }

    func addAppToCustomTab(_ appID: String) {
        guard tabSettings.editingEnabled,
              let custom = tabSettings.customTab,
              appByID[appID] != nil,
              !custom.appIDs.contains(appID)
        else { return }
        mutateTabSettings({ $0.customTab?.appIDs.append(appID) }, refresh: true)
    }

    func removeAppFromCustomTab(_ appID: String) {
        guard tabSettings.editingEnabled,
              tabSettings.customTab?.appIDs.contains(appID) == true
        else { return }
        mutateTabSettings(
            { $0.customTab?.appIDs.removeAll { $0 == appID } },
            refresh: true
        )
    }

    func isInCustomTab(_ appID: String) -> Bool {
        tabSettings.customTab?.appIDs.contains(appID) ?? false
    }

    private func mutateTabSettings(
        _ mutation: (inout LauncherTabSettings) -> Void,
        refresh: Bool
    ) {
        var next = tabSettings
        mutation(&next)
        next = next.sanitized()
        guard next != tabSettings else { return }
        tabSettings = next
        saveTabSettings()
        if (next.customTab == nil || !next.customTabVisible), activeTab == .custom {
            activeTab = .all
            openFolderID = nil
            saveActiveTab()
        }
        if refresh {
            refreshVisible(resetSelection: false)
        }
    }

    private func loadTabSettings() {
        guard let data = UserDefaults.standard.data(forKey: tabSettingsDefaultsKey),
              let decoded = try? JSONDecoder().decode(
                  LauncherTabSettings.self,
                  from: data
              )
        else {
            tabSettings = .standard
            return
        }
        tabSettings = decoded.sanitized()
    }

    private func saveTabSettings() {
        guard let data = try? JSONEncoder().encode(tabSettings) else { return }
        UserDefaults.standard.set(data, forKey: tabSettingsDefaultsKey)
    }

    private func loadActiveTab() {
        guard let raw = UserDefaults.standard.string(forKey: activeTabDefaultsKey),
              let tab = LauncherTab(id: raw),
              tab != .custom || tabSettings.showsCustomTab
        else {
            activeTab = .all
            UserDefaults.standard.removeObject(forKey: activeTabDefaultsKey)
            return
        }
        activeTab = tab
    }

    private func saveActiveTab() {
        UserDefaults.standard.set(activeTab.id, forKey: activeTabDefaultsKey)
    }

    private func pruneCustomTabApps() {
        guard let custom = tabSettings.customTab else { return }
        let filtered = custom.appIDs.filter { appByID[$0] != nil }
        guard filtered.count != custom.appIDs.count else { return }
        var next = tabSettings
        next.customTab?.appIDs = filtered
        tabSettings = next
        saveTabSettings()
    }

    func scanIfNeeded(force: Bool = false) {
        if isScanning {
            if force {
                needsRescanAfterScan = true
            }
            return
        }
        let currentThemeSignature = IconAppearance.signature
        let iconThemeChanged = iconThemeSignature != nil && iconThemeSignature != currentThemeSignature
        if !force,
           !iconThemeChanged,
           let lastScanDate,
           Date().timeIntervalSince(lastScanDate) < 60,
           !allApps.isEmpty {
            return
        }
        isScanning = true
        let scannedThemeSignature = currentThemeSignature
        IconAppearance.applySavedStyle()
        scanner.scan { [weak self] apps in
            DispatchQueue.main.async {
                guard let self else { return }
                self.allApps = apps
                self.appByID = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
                self.lastScanDate = Date()
                self.iconThemeSignature = scannedThemeSignature
                self.isScanning = false
                if !apps.isEmpty {
                    self.normalizeLayout()
                }
                self.pruneCustomTabApps()
                if let openFolderID = self.openFolderID,
                   self.folderRef(id: openFolderID) == nil {
                    self.openFolderID = nil
                }
                if let renamingFolderID = self.renamingFolderID,
                   self.folderRef(id: renamingFolderID) == nil {
                    self.renamingFolderID = nil
                }
                if self.activeTab == .custom, !self.tabSettings.showsCustomTab {
                    self.activeTab = .all
                    self.saveActiveTab()
                }
                self.refreshVisible(resetSelection: true)
                if self.needsRescanAfterScan {
                    self.needsRescanAfterScan = false
                    self.scanIfNeeded(force: true)
                }
            }
        }
    }

    func prepareForShow() {
        lastScrollTime = 0
        isEditing = false
        renamingFolderID = nil
        folderNameDraft.text = ""
        openFolderID = nil
        draggingEntryID = nil
        folderPreviewTargetID = nil
        tabDropTarget = nil
        pageByTab.removeAll()
        currentPage = 0
        if query.isEmpty {
            refreshVisible(resetSelection: true)
        } else {
            query = ""
        }
        presentationProgress = 0
        scanIfNeeded()
        refreshRunningApps()
        refreshDockPins()
    }

    func resetAfterHide() {
        isEditing = false
        renamingFolderID = nil
        folderNameDraft.text = ""
        openFolderID = nil
        draggingEntryID = nil
        folderPreviewTargetID = nil
        tabDropTarget = nil
        pageByTab.removeAll()
        currentPage = 0
        if !query.isEmpty {
            query = ""
        } else {
            refreshVisible(resetSelection: true)
        }
        cancelPendingHover()
        presentationProgress = 1
        launchingItemID = nil
        selectionIndex = nil
        keyboardNavigating = false
    }

    // MARK: - Grid content and editing

    func entry(at index: Int) -> LauncherEntry? {
        guard visibleEntries.indices.contains(index) else { return nil }
        return visibleEntries[index]
    }

    func appItem(for id: String) -> AppItem? {
        appByID[id]
    }

    func apps(in folder: LauncherFolder) -> [AppItem] {
        folder.appIDs.compactMap { appByID[$0] }
    }

    func beginEditing() {
        let tabSupportsIconEditing = activeTab.isCategory
            || activeTab == .all
            || (activeTab == .custom && tabSettings.editingEnabled)
        guard !isSearching,
              !isRenamingFolder,
              !visibleEntries.isEmpty,
              !isEditing,
              tabSupportsIconEditing || isShowingFolder
        else { return }
        isEditing = true
        selectionIndex = nil
        keyboardNavigating = false
        cancelPendingHover()
    }

    func endEditing() {
        if renamingFolderID != nil {
            commitRenameFolder()
        }
        tabDropTarget = nil
        guard isEditing else { return }
        isEditing = false
        draggingEntryID = nil
        folderPreviewTargetID = nil
        selectionIndex = nil
    }

    func openFolder(_ folderID: String) {
        if renamingFolderID != nil {
            commitRenameFolder()
        }
        guard !isSearching,
              let folder = folderRef(id: folderID),
              !folder.appIDs.isEmpty
        else { return }
        openFolderID = folderID
        selectionIndex = nil
        keyboardNavigating = false
        refreshVisible(resetSelection: true)
    }

    func closeFolder() {
        guard openFolderID != nil else { return }
        if renamingFolderID != nil {
            commitRenameFolder()
        }
        if isEditing {
            endEditing()
        }
        openFolderID = nil
        selectionIndex = nil
        keyboardNavigating = false
        refreshVisible(resetSelection: true)
    }

    func beginRenamingFolder(_ folderID: String) {
        guard !isSearching,
              let folder = folderRef(id: folderID)
        else { return }
        cancelPendingHover()
        draggingEntryID = nil
        folderPreviewTargetID = nil
        selectionIndex = nil
        keyboardNavigating = false
        folderNameDraft.text = FolderNameRules.limited(folder.name)
        renamingFolderID = folderID
    }

    func commitRenameFolder() {
        guard let folderID = renamingFolderID else { return }
        renamingFolderID = nil
        guard let folderIndex = layoutRefs.firstIndex(where: { $0.id == folderID }),
              case .folder(var folder) = layoutRefs[folderIndex]
        else {
            folderNameDraft.text = ""
            return
        }
        let trimmed = folderNameDraft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = FolderNameRules.limited(trimmed)
        let name = limited.isEmpty ? "文件夹" : limited
        folderNameDraft.text = name
        guard folder.name != name else { return }
        folder.name = name
        layoutRefs[folderIndex] = .folder(folder)
        saveLayout()
        refreshVisible(resetSelection: false)
    }

    func cancelRenameFolder() {
        guard let folderID = renamingFolderID else { return }
        renamingFolderID = nil
        folderNameDraft.text = folderRef(id: folderID)?.name ?? ""
    }

    /// `visualIndex` is the cell index under the pointer before the move, so
    /// the moved entry ends up exactly where that cell was.
    func moveDraggedEntry(id: String, toVisualIndex visualIndex: Int) {
        guard !isSearching, !visibleEntries.isEmpty else { return }

        if openFolderID != nil {
            guard let folderIndex = layoutRefs.firstIndex(where: { $0.id == openFolderID }),
                  case .folder(var folder) = layoutRefs[folderIndex],
                  let sourceIndex = folder.appIDs.firstIndex(of: id)
            else { return }
            let target = min(max(visualIndex, 0), folder.appIDs.count - 1)
            guard target != sourceIndex else { return }
            let appID = folder.appIDs.remove(at: sourceIndex)
            folder.appIDs.insert(appID, at: target)
            layoutRefs[folderIndex] = .folder(folder)
            saveLayout()
            refreshVisible(resetSelection: false)
            return
        }

        if activeTab == .all {
            guard let sourceIndex = layoutRefs.firstIndex(where: { $0.id == id }) else {
                return
            }
            let pageOffset = isPaginating ? currentPage * pageCapacity : 0
            let target = min(
                max(pageOffset + visualIndex, 0),
                layoutRefs.count - 1
            )
            guard target != sourceIndex else { return }
            let ref = layoutRefs.remove(at: sourceIndex)
            layoutRefs.insert(ref, at: target)
            saveLayout()
            refreshVisible(resetSelection: false)
            return
        }

        if activeTab == .custom {
            guard tabSettings.editingEnabled else { return }
            let pageOffset = isPaginating ? currentPage * pageCapacity : 0
            reorderCustomTabEntries(
                draggedID: id,
                toVisualIndex: pageOffset + visualIndex
            )
            return
        }

        guard activeTab.isCategory else { return }
        let pageOffset = isPaginating ? currentPage * pageCapacity : 0
        reorderCategoryEntries(
            draggedID: id,
            toVisualIndex: pageOffset + visualIndex
        )
    }

    /// Category tabs show a filtered subset of the top-level layout. Reorder
    /// only that subset in the slots it already occupies so entries from other
    /// categories keep their relative positions.
    private func reorderCategoryEntries(draggedID: String, toVisualIndex visualIndex: Int) {
        let currentIDs = entries(for: activeTab).map(\.id)
        guard let newIDs = LauncherOrdering.moving(
            draggedID,
            in: currentIDs,
            to: visualIndex
        ),
              let fullIDs = LauncherOrdering.replacingProjection(
                in: layoutRefs.map(\.id),
                visible: currentIDs,
                with: newIDs
              )
        else { return }
        let refsByID = Dictionary(
            uniqueKeysWithValues: layoutRefs
                .map { ($0.id, $0) }
        )
        for (position, id) in fullIDs.enumerated() {
            guard let ref = refsByID[id] else { continue }
            layoutRefs[position] = ref
        }
        saveLayout()
        refreshVisible(resetSelection: false)
    }

    /// The custom tab renders its own `appIDs` prefix rather than the shared
    /// top-level layout. Move the dragged app between the positions occupied
    /// by visible custom apps, leaving hidden overflow entries untouched.
    private func reorderCustomTabEntries(draggedID: String, toVisualIndex visualIndex: Int) {
        guard tabSettings.editingEnabled,
              var custom = tabSettings.customTab
        else { return }
        let currentIDs = entries(for: .custom).map(\.id)
        guard let newIDs = LauncherOrdering.moving(
            draggedID,
            in: currentIDs,
            to: visualIndex
        ),
              let newAppIDs = LauncherOrdering.replacingProjection(
                in: custom.appIDs,
                visible: currentIDs,
                with: newIDs
              )
        else { return }
        custom.appIDs = newAppIDs
        mutateTabSettings({ $0.customTab = custom }, refresh: true)
    }

    @discardableResult
    func createFolder(targetAppID: String, draggedAppID: String) -> String? {
        guard !isSearching, openFolderID == nil,
              let targetIndex = layoutRefs.firstIndex(where: { $0.id == targetAppID }),
              let draggedIndex = layoutRefs.firstIndex(where: { $0.id == draggedAppID }),
              targetIndex != draggedIndex,
              case .app = layoutRefs[targetIndex],
              case .app = layoutRefs[draggedIndex],
              appByID[targetAppID] != nil,
              appByID[draggedAppID] != nil
        else { return nil }

        let folderID = "folder:" + UUID().uuidString
        let folder = LauncherFolder(
            id: folderID,
            name: "文件夹",
            appIDs: [targetAppID, draggedAppID]
        )
        layoutRefs.removeAll { ref in
            guard case .app(let id) = ref else { return false }
            return id == targetAppID || id == draggedAppID
        }
        // Removing the dragged app before the target shifts the target one
        // cell to the left; keep the folder in the target's original cell.
        let adjustedTargetIndex = targetIndex - (draggedIndex < targetIndex ? 1 : 0)
        let insertAt = min(max(adjustedTargetIndex, 0), layoutRefs.count)
        layoutRefs.insert(.folder(folder), at: insertAt)
        saveLayout()
        refreshVisible(resetSelection: false)
        return folderID
    }

    @discardableResult
    func addAppToFolder(appID: String, folderID: String) -> Bool {
        guard !isSearching, openFolderID == nil,
              let appIndex = layoutRefs.firstIndex(where: { $0.id == appID }),
              case .app = layoutRefs[appIndex],
              layoutRefs.contains(where: { $0.id == folderID })
        else { return false }

        layoutRefs.remove(at: appIndex)
        guard let folderIndex = layoutRefs.firstIndex(where: { $0.id == folderID }),
              case .folder(var folder) = layoutRefs[folderIndex]
        else { return false }
        if !folder.appIDs.contains(appID) {
            folder.appIDs.append(appID)
        }
        layoutRefs[folderIndex] = .folder(folder)
        saveLayout()
        refreshVisible(resetSelection: false)
        return true
    }

    private func folderRef(id: String) -> LauncherFolder? {
        for ref in layoutRefs {
            if case .folder(let folder) = ref, folder.id == id {
                return folder
            }
        }
        return nil
    }

    private func refreshVisible(resetSelection: Bool) {
        cancelPendingHover()
        let trimmed = trimmedQuery
        if !trimmed.isEmpty {
            tabEntries = SearchEngine.search(query: trimmed, apps: allApps) { [usage] id in
                usage.boost(for: id)
            }.map { LauncherEntry.app($0) }
        } else if let folderID = openFolderID,
                  let folder = folderRef(id: folderID) {
            let folderEntries = folder.appIDs
                .compactMap { appByID[$0] }
                .map { LauncherEntry.app($0) }
            if folderEntries.isEmpty {
                openFolderID = nil
                tabEntries = entries(for: activeTab)
            } else {
                tabEntries = folderEntries
            }
        } else {
            if openFolderID != nil { openFolderID = nil }
            tabEntries = entries(for: activeTab)
        }

        applyPagination(resetSelection: resetSelection)
    }

    private func applyPagination(resetSelection: Bool) {
        cancelPendingHover()
        if isPaginating {
            let capacity = max(pageCapacity, 1)
            pageCount = max(1, Int(ceil(Double(tabEntries.count) / Double(capacity))))
            if currentPage >= pageCount {
                currentPage = max(0, pageCount - 1)
            }
            if currentPage < 0 {
                currentPage = 0
            }
            let start = currentPage * capacity
            let end = min(start + capacity, tabEntries.count)
            if start < end {
                visibleEntries = Array(tabEntries[start..<end])
            } else {
                visibleEntries = []
            }
            pageByTab[activeTab] = currentPage
        } else {
            pageCount = 1
            visibleEntries = tabEntries
        }

        if resetSelection {
            selectionIndex = trimmedQuery.isEmpty || visibleEntries.isEmpty ? nil : 0
            keyboardNavigating = false
        } else if let selectionIndex, selectionIndex >= visibleEntries.count {
            self.selectionIndex = visibleEntries.isEmpty ? nil : visibleEntries.count - 1
        }
    }

    private func entries(for tab: LauncherTab) -> [LauncherEntry] {
        switch tab {
        case .all:
            return layoutRefs.compactMap { ref in
                switch ref {
                case .app(let id):
                    return appByID[id].map { LauncherEntry.app($0) }
                case .folder(let folder):
                    return .folder(folder)
                }
            }
        case .favorites:
            return favoriteApps().map { LauncherEntry.app($0) }
        case .category(let category):
            return layoutRefs.compactMap { ref in
                switch ref {
                case .app(let id):
                    guard let app = appByID[id], app.category == category else {
                        return nil
                    }
                    return .app(app)
                case .folder(let folder):
                    guard folderCategory(folder) == category else { return nil }
                    return .folder(folder)
                }
            }
        case .custom:
            guard let custom = tabSettings.customTab else { return [] }
            return custom.appIDs.prefix(custom.iconLimit).compactMap { id in
                appByID[id].map { LauncherEntry.app($0) }
            }
        }
    }

    func entries(forPage page: Int) -> [LauncherEntry] {
        guard isPaginating, page >= 0, page < pageCount else { return [] }
        let capacity = max(pageCapacity, 1)
        let start = page * capacity
        let end = min(start + capacity, tabEntries.count)
        guard start < end else { return [] }
        return Array(tabEntries[start..<end])
    }

    private func favoriteApps() -> [AppItem] {
        let ranked = allApps.compactMap { app -> (AppItem, Int, Date)? in
            let count = usage.count(for: app.id)
            guard count > 0 else { return nil }
            return (app, count, usage.lastLaunch(for: app.id))
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
            let comparison = lhs.0.name.localizedStandardCompare(rhs.0.name)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return lhs.0.id < rhs.0.id
        }
        return ranked.prefix(tabSettings.favoritesLimit).map(\.0)
    }

    private func folderCategory(_ folder: LauncherFolder) -> AppCategory {
        let categories = folder.appIDs.compactMap { appByID[$0]?.category }
        guard let first = categories.first else { return .other }
        return categories.allSatisfy { $0 == first } ? first : .other
    }

    private func normalizeLayout() {
        let sortedApps = allApps.sorted { lhs, rhs in
            let comparison = lhs.name.localizedStandardCompare(rhs.name)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return lhs.id < rhs.id
        }
        var placed = Set<String>()
        var normalized: [LauncherLayoutRef] = []

        for ref in layoutRefs {
            switch ref {
            case .app(let id):
                if appByID[id] != nil, placed.insert(id).inserted {
                    normalized.append(.app(id))
                }
            case .folder(var folder):
                var keptIDs: [String] = []
                for id in folder.appIDs where appByID[id] != nil && !placed.contains(id) {
                    placed.insert(id)
                    keptIDs.append(id)
                }
                if !keptIDs.isEmpty {
                    folder.appIDs = keptIDs
                    let trimmedName = folder.name.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    let limitedName = FolderNameRules.limited(trimmedName)
                    folder.name = limitedName.isEmpty ? "文件夹" : limitedName
                    normalized.append(.folder(folder))
                }
            }
        }

        for app in sortedApps where !placed.contains(app.id) {
            placed.insert(app.id)
            normalized.append(.app(app.id))
        }

        layoutRefs = normalized
        saveLayout()
    }

    private func loadLayout() {
        guard let data = UserDefaults.standard.data(forKey: layoutDefaultsKey),
              let state = try? JSONDecoder().decode(LauncherLayoutState.self, from: data)
        else { return }
        layoutRefs = state.entries
    }

    private func saveLayout() {
        guard !layoutRefs.isEmpty else {
            UserDefaults.standard.removeObject(forKey: layoutDefaultsKey)
            return
        }
        let state = LauncherLayoutState(entries: layoutRefs)
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: layoutDefaultsKey)
        }
    }

    // MARK: - Selection and hover

    func hover(index: Int) {
        guard !isEditing,
              !isRenamingFolder,
              draggingEntryID == nil,
              visibleEntries.indices.contains(index)
        else { return }
        pendingHoverIndex = index
        if ProcessInfo.processInfo.systemUptime - lastScrollTime < 0.12 {
            schedulePendingHover()
            return
        }
        applyHover(index)
    }

    func hoverEnded(index: Int) {
        guard !isEditing, !isRenamingFolder, draggingEntryID == nil else { return }
        if pendingHoverIndex == index {
            cancelPendingHover()
        }
        guard !keyboardNavigating else { return }
        if selectionIndex == index {
            selectionIndex = nil
        }
    }

    private func applyHover(_ index: Int) {
        guard visibleEntries.indices.contains(index) else { return }
        keyboardNavigating = false
        if selectionIndex != index {
            selectionIndex = index
        }
    }

    private func schedulePendingHover() {
        pendingHoverWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if ProcessInfo.processInfo.systemUptime - self.lastScrollTime < 0.10 {
                self.schedulePendingHover()
                return
            }
            guard !self.isEditing, self.draggingEntryID == nil,
                  !self.keyboardNavigating,
                  let index = self.pendingHoverIndex
            else { return }
            self.applyHover(index)
        }
        pendingHoverWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func cancelPendingHover() {
        pendingHoverWorkItem?.cancel()
        pendingHoverWorkItem = nil
        pendingHoverIndex = nil
    }

    func noteScrollOffset(_ offset: CGFloat) {
        if viewportScrollOffset != offset {
            viewportScrollOffset = offset
        }
        lastScrollTime = ProcessInfo.processInfo.systemUptime
    }

    func moveSelection(dx: Int, dy: Int) {
        guard !isEditing, !visibleEntries.isEmpty else { return }
        cancelPendingHover()
        keyboardNavigating = true
        guard let current = selectionIndex else {
            selectionIndex = 0
            return
        }
        var target = current
        if dx != 0 { target += dx }
        if dy != 0 { target += dy * max(columns, 1) }
        selectionIndex = min(max(target, 0), visibleEntries.count - 1)
    }

    func selectFirst() {
        guard !isEditing, !visibleEntries.isEmpty else { return }
        cancelPendingHover()
        keyboardNavigating = true
        selectionIndex = 0
    }

    func selectLast() {
        guard !isEditing, !visibleEntries.isEmpty else { return }
        cancelPendingHover()
        keyboardNavigating = true
        selectionIndex = visibleEntries.count - 1
    }

    func moveSelectionByPage(_ direction: Int) {
        guard !isEditing, !visibleEntries.isEmpty else { return }
        cancelPendingHover()
        keyboardNavigating = true
        let stride = max(1, columns * 5)
        let current = selectionIndex ?? 0
        selectionIndex = min(max(current + direction * stride, 0), visibleEntries.count - 1)
    }

    func launchSelected() {
        guard let selectionIndex, visibleEntries.indices.contains(selectionIndex) else { return }
        switch visibleEntries[selectionIndex] {
        case .app(let item):
            launch(item)
        case .folder(let folder):
            openFolder(folder.id)
        }
    }

    func launch(_ item: AppItem) {
        usage.record(item.id)
        onLaunchRequested?(item)
    }

    func revealInFinder(_ item: AppItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func showInfo(_ item: AppItem) {
        onShowInfoRequested?(item)
    }

    func quickLook(_ item: AppItem) {
        onQuickLookRequested?(item)
    }

    func share(_ item: AppItem) {
        onShareRequested?(item)
    }

    // MARK: - Running apps, Dock

    func refreshDockPins() {
        guard let keys = DockManager.shared.pinnedKeys() else { return }
        if keys != pinnedDockKeys {
            pinnedDockKeys = keys
        }
    }

    func isPinnedToDock(_ item: AppItem) -> Bool {
        if let identifier = item.bundleIdentifier,
           pinnedDockKeys.contains("bundle:\(identifier)") {
            return true
        }
        let path = DockManager.normalizedPath(item.url)
        return pinnedDockKeys.contains("path:\(path)")
    }

    @discardableResult
    func toggleDockPin(_ item: AppItem) -> Bool {
        let managed = DockManager.shared
        let didChange: Bool
        if isPinnedToDock(item) {
            didChange = managed.removeApp(
                bundleIdentifier: item.bundleIdentifier,
                url: item.url
            )
        } else {
            didChange = managed.addApp(at: item.url)
        }
        if didChange {
            refreshDockPins()
        }
        return didChange
    }

    func quit(_ item: AppItem) {
        guard let bundleIdentifier = item.bundleIdentifier else { return }
        for application in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier) {
            application.terminate()
        }
        refreshRunningApps()
        // NSWorkspace's termination notification is the primary update path.
        // One delayed refresh also covers apps that take a moment to leave the
        // running-application list after SIGTERM.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshRunningApps()
        }
    }

    func refreshRunningApps() {
        let identifiers = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if identifiers != runningBundleIDs {
            runningBundleIDs = identifiers
        }
    }

    func isRunning(_ item: AppItem) -> Bool {
        guard let bundleIdentifier = item.bundleIdentifier else { return false }
        return runningBundleIDs.contains(bundleIdentifier)
    }

    func isRunning(folder: LauncherFolder) -> Bool {
        folder.appIDs.contains { id in
            guard let app = appByID[id], let bundleIdentifier = app.bundleIdentifier else {
                return false
            }
            return runningBundleIDs.contains(bundleIdentifier)
        }
    }
}

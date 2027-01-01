import AppKit
import Combine
import SwiftUI

struct LauncherRootView: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var wallpaper: WallpaperModel
    @ObservedObject var inertia: ScrollInertiaController
    let interaction: LauncherInteraction
    let scrollDriver: LauncherScrollDriver
    @ObservedObject var pageTransition: PageTransitionController
    @State private var scrollPosition = ScrollPosition(idType: Never.self)
    @State private var jiggleAnimator = JiggleAnimator()

    private let gridMaxWidth = LauncherMetrics.gridMaxWidth
    private let horizontalPadding = LauncherMetrics.horizontalPadding
    private let searchTopPadding = LauncherMetrics.searchTopPadding
    private let searchBarWidth = LauncherMetrics.searchBarWidth
    private let searchBarHeight = LauncherMetrics.searchBarHeight
    private let footerBottomPadding = LauncherMetrics.footerBottomPadding
    private let gridBottomClearance = LauncherMetrics.gridBottomClearance
    private let scrollTopAnchor = "lightpad.scrollTop"

    private var gridTopInset: CGFloat {
        LauncherMetrics.gridTopInset
    }

    private var iconSize: CGFloat {
        CGFloat(settings.iconSize)
    }

    private var gridBottomPadding: CGFloat {
        if model.isPaginating {
            return 0
        }
        guard model.showsTabBar else {
            return LauncherMetrics.gridBottomClearance
        }
        return max(LauncherMetrics.gridBottomClearance - tabBarReservedHeight, 0)
    }

    private var tabBarReservedHeight: CGFloat {
        LauncherMetrics.tabBarHeight
            + LauncherMetrics.tabBarBottomGap
            + LauncherMetrics.footerHeight
            + LauncherMetrics.footerBottomPadding
    }

    private func gridViewportHeight(_ viewport: CGSize) -> CGFloat {
        guard model.showsTabBar else { return viewport.height }
        return max(LauncherMetrics.tabBarTop(viewportHeight: viewport.height), 0)
    }

    private func currentPageOffset(viewport: CGSize) -> CGFloat {
        guard model.isPaginating,
              pageTransition.isActive,
              pageTransition.direction != 0
        else { return 0 }
        return -CGFloat(pageTransition.direction)
            * pageTransition.progress
            * viewport.width
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = LauncherMetrics.layout(
                viewportWidth: geometry.size.width,
                iconSize: iconSize
            )

            ZStack {
                background(viewport: geometry.size)

                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if model.isShowingFolder {
                            model.closeFolder()
                            model.focus.focusSearchField()
                        } else if model.isEditing {
                            model.endEditing()
                            model.focus.focusSearchField()
                        } else {
                            model.onDismissRequested?()
                        }
                    }

                contentArea(layout: layout, viewport: geometry.size)

                DragOverlay(
                    model: model,
                    interaction: interaction,
                    layout: layout,
                    viewport: geometry.size
                )
            }
            .ignoresSafeArea()
            .onAppear {
                updateColumns(layout.columns)
                updatePagination(viewport: geometry.size)
                jiggleAnimator.setActive(model.isEditing)
            }
            .onChange(of: model.isEditing) { _, isEditing in
                jiggleAnimator.setActive(isEditing)
            }
            .onDisappear {
                jiggleAnimator.setActive(false)
            }
            .onChange(of: layout.columns) { _, newValue in
                updateColumns(newValue)
                updatePagination(viewport: geometry.size)
            }
            .onChange(of: settings.paginationEnabled) { _, _ in
                updatePagination(viewport: geometry.size)
            }
            .onChange(of: settings.iconSize) { _, _ in
                updatePagination(viewport: geometry.size)
            }
            .onChange(of: geometry.size) { _, newSize in
                updatePagination(viewport: newSize)
            }
        }
    }

    private var presentationScale: CGFloat {
        0.93 + 0.07 * max(0, min(1, model.presentationProgress))
    }

    private func background(viewport: CGSize) -> some View {
        let transparency = max(0, min(1, settings.backgroundTransparency))
        let veil = (1 - transparency) * 0.7
        let brightness = max(-1, min(1, settings.backgroundBrightness))

        return ZStack {
            // Opaque blurred wallpaper. Other apps' windows and icons are
            // never sampled, so the launcher cannot reveal what is behind it.
            Color(red: 0.04, green: 0.04, blue: 0.05)

            if let image = wallpaper.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .transition(.opacity)
            }

            RadialGradient(
                colors: [Color.white.opacity(0.05), Color.clear],
                center: .top,
                startRadius: 0,
                endRadius: 620
            )

            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.26 * veil), location: 0.0),
                    .init(color: Color.black.opacity(0.08 * veil), location: 0.52),
                    .init(color: Color.black.opacity(0.26 * veil), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [Color.clear, Color.black.opacity(0.20 * veil)],
                center: .center,
                startRadius: 200,
                endRadius: 1000
            )

            if brightness > 0 {
                Color.white.opacity(brightness * 0.22)
            } else if brightness < 0 {
                Color.black.opacity(-brightness * 0.22)
            }
        }
        .frame(width: viewport.width, height: viewport.height)
        .animation(.easeInOut(duration: 0.35), value: wallpaper.image != nil)
    }

    private func updateColumns(_ value: Int) {
        guard model.columns != value else { return }
        DispatchQueue.main.async {
            model.columns = value
        }
    }

    private func updatePagination(viewport: CGSize) {
        let layout = LauncherMetrics.layout(
            viewportWidth: viewport.width,
            iconSize: iconSize
        )
        let capacity = pageCapacity(viewport: viewport, layout: layout)
        DispatchQueue.main.async {
            model.updatePagination(
                enabled: settings.paginationEnabled,
                pageCapacity: capacity
            )
        }
    }

    private func pageCapacity(
        viewport: CGSize,
        layout: LauncherMetrics.GridLayout
    ) -> Int {
        guard settings.paginationEnabled else { return 0 }
        let tabBarTop = LauncherMetrics.tabBarTop(viewportHeight: viewport.height)
        let top = LauncherMetrics.gridTopInset + LauncherMetrics.gridContentTopPadding
        let bottomMargin: CGFloat = 24
        let available = tabBarTop - bottomMargin - top
        let rows = max(
            1,
            Int(floor((available + layout.rowSpacing) / max(layout.rowPitch, 1)))
        )
        return rows * layout.columns
    }

    private func isEntryHidden(_ id: String) -> Bool {
        model.launchingItemID == id
            || model.draggingEntryID == id
            || model.folderPreviewTargetID == id
    }

    private func headerChrome() -> some View {
        Capsule(style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.22), Color.white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
    }

    private var topHeader: some View {
        let showingFolder = model.isShowingFolder
        let circleDiameter = searchBarHeight
        let titleBarWidth = searchBarWidth - circleDiameter - 10

        return ZStack(alignment: .leading) {
            if showingFolder, let folder = model.currentFolder {
                folderTitleBar(folder)
                    .frame(width: titleBarWidth, height: searchBarHeight)
                    .offset(x: circleDiameter + 10)
                    .transition(
                        .opacity.combined(with: .scale(scale: 0.94, anchor: .leading))
                    )
            }

            searchFieldSurface(isCollapsed: showingFolder)
                .frame(
                    width: showingFolder ? circleDiameter : searchBarWidth,
                    height: searchBarHeight
                )
                .animation(
                    .spring(response: 0.34, dampingFraction: 0.82),
                    value: showingFolder
                )
                .zIndex(1)
        }
        .frame(width: searchBarWidth, height: searchBarHeight, alignment: .leading)
        .animation(
            .spring(response: 0.34, dampingFraction: 0.82),
            value: showingFolder
        )
    }

    private func searchFieldSurface(isCollapsed: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(isCollapsed ? 0.78 : 0.62))

            if !isCollapsed {
                SearchField(
                    text: $model.query,
                    focus: model.focus,
                    cursorColor: settings.searchCursorColor
                )
                    .frame(height: 22)

                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        model.focus.focusSearchField()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.46))
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                }
            }
        }
        .padding(.horizontal, isCollapsed ? 0 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(Capsule(style: .continuous))
        .background(headerChrome())
        .overlay {
            if isCollapsed {
                Button {
                    model.closeFolder()
                    model.focus.focusSearchField()
                } label: {
                    Color.clear
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("返回搜索")
            }
        }
        .shadow(color: .black.opacity(0.10), radius: 12, x: 0, y: 6)
    }

    private func folderTitleBar(_ folder: LauncherFolder) -> some View {
        Group {
            if model.renamingFolderID == folder.id {
                FolderNameEditor(
                    draft: model.folderNameDraft,
                    focus: model.focus,
                    fontSize: 17,
                    fontWeight: .semibold,
                    alignment: .center,
                    onSubmit: { model.commitRenameFolder() },
                    onCancel: { model.cancelRenameFolder() }
                )
                .id(folder.id)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
            } else {
                Button {
                    model.beginRenamingFolder(folder.id)
                } label: {
                    Text(folder.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击重命名文件夹")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: searchBarHeight)
        .background(headerChrome())
        .shadow(color: .black.opacity(0.10), radius: 12, x: 0, y: 6)
    }

    @ViewBuilder
    private func contentArea(layout: LauncherMetrics.GridLayout, viewport: CGSize) -> some View {
        Group {
            if model.visibleEntries.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                appGrid(layout: layout, viewport: viewport)
            }
        }
        .scaleEffect(presentationScale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            topFadeOverlay(viewport: viewport)
        }
        .overlay(alignment: .bottom) {
            if !model.isPaginating {
                bottomFadeOverlay(viewport: viewport)
            }
        }
        .overlay(alignment: .top) {
            PageTransitionLayer(
                model: model,
                transition: pageTransition,
                layout: layout,
                viewport: viewport,
                iconSize: iconSize,
                gridBottomPadding: gridBottomPadding
            )
        }
        .overlay(alignment: .top) {
            topHeader
                .offset(y: searchTopPadding)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: LauncherMetrics.tabBarBottomGap) {
                if model.showsTabBar {
                    tabBar
                }
                footer
                    .allowsHitTesting(false)
            }
                .padding(.bottom, footerBottomPadding)
        }
    }

    private func appGrid(layout: LauncherMetrics.GridLayout, viewport: CGSize) -> some View {
        let gridItems = Array(
            repeating: GridItem(
                .flexible(minimum: 120, maximum: .infinity),
                spacing: LauncherMetrics.columnSpacing,
                alignment: .top
            ),
            count: layout.columns
        )

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                // Anchors the reset at the true top of the content. Scrolling to
                // the first item would hide it underneath the search bar.
                Color.clear
                    .frame(height: gridTopInset)
                    .id(scrollTopAnchor)

                LazyVGrid(columns: gridItems, alignment: .center, spacing: layout.rowSpacing) {
                    ForEach(Array(model.visibleEntries.enumerated()), id: \.element.id) { index, entry in
                        Group {
                            switch entry {
                            case .app(let item):
                                AppTile(
                                    item: item,
                                    iconSize: iconSize,
                                    isSelected: model.selectionIndex == index,
                                    isRunning: model.isRunning(item),
                                    isPinnedToDock: model.isPinnedToDock(item),
                                    onLaunch: {
                                        guard !model.isEditing else { return }
                                        model.launch(item)
                                    },
                                    onHover: { hovering in
                                        if hovering {
                                            model.hover(index: index)
                                        } else {
                                            model.hoverEnded(index: index)
                                        }
                                    },
                                    onReveal: { model.revealInFinder(item) },
                                    onShowInfo: { model.showInfo(item) },
                                    onQuickLook: { model.quickLook(item) },
                                    onShare: { model.share(item) },
                                    onToggleDock: { _ = model.toggleDockPin(item) },
                                    onQuit: { model.quit(item) },
                                    canAddToCustomTab: model.tabSettings.editingEnabled
                                        && model.showsCustomTab,
                                    isInCustomTab: model.isInCustomTab(item.id),
                                    onAddToCustomTab: {
                                        model.addAppToCustomTab(item.id)
                                    },
                                    onRemoveFromCustomTab: {
                                        model.removeAppFromCustomTab(item.id)
                                    }
                                )
                            case .folder(let folder):
                                FolderTile(
                                    folder: folder,
                                    apps: model.apps(in: folder),
                                    iconSize: iconSize,
                                    isSelected: model.selectionIndex == index,
                                    isRunning: model.isRunning(folder: folder),
                                    renameContext: model.renamingFolderID == folder.id
                                        ? FolderRenameContext(
                                            draft: model.folderNameDraft,
                                            focus: model.focus,
                                            onSubmit: { model.commitRenameFolder() },
                                            onCancel: { model.cancelRenameFolder() }
                                        )
                                        : nil,
                                    onOpen: {
                                        guard !model.isEditing else { return }
                                        model.openFolder(folder.id)
                                    },
                                    onHover: { hovering in
                                        if hovering {
                                            model.hover(index: index)
                                        } else {
                                            model.hoverEnded(index: index)
                                        }
                                    }
                                )
                            }
                        }
                        .opacity(isEntryHidden(entry.id) ? 0 : 1)
                        .allowsHitTesting(
                            !model.isEditing || model.renamingFolderID == entry.id
                        )
                        .modifier(
                            JiggleModifier(
                                animator: jiggleAnimator,
                                enabled: model.isEditing,
                                index: index
                            )
                        )
                        .id(entry.id)
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, LauncherMetrics.gridContentTopPadding)
                .padding(.bottom, gridBottomPadding)
                .frame(maxWidth: gridMaxWidth)
                .frame(maxWidth: .infinity)
                .offset(x: currentPageOffset(viewport: viewport))
            }
            .frame(width: viewport.width, height: gridViewportHeight(viewport))
            .scrollPosition($scrollPosition)
            .scrollDisabled(model.isPaginating)
            .allowsHitTesting(!(model.isPaginating && pageTransition.isActive))
            .onScrollGeometryChange(for: ScrollGeometry.self) { geometry in
                geometry
            } action: { _, geometry in
                let quantized = geometry.contentOffset.y.rounded()
                if quantized != model.viewportScrollOffset {
                    model.noteScrollOffset(quantized)
                }
                inertia.updateGeometry(geometry)
            }
            .onChange(of: model.selectionIndex) { _, newValue in
                guard model.keyboardNavigating,
                      let newValue,
                      model.visibleEntries.indices.contains(newValue)
                else { return }
                let id = model.visibleEntries[newValue].id
                withAnimation(.easeOut(duration: 0.16)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            .onChange(of: model.query) { _, _ in
                inertia.reset()
                proxy.scrollTo(scrollTopAnchor, anchor: .top)
                model.viewportScrollOffset = 0
            }
            .onChange(of: model.openFolderID) { _, _ in
                inertia.reset()
                proxy.scrollTo(scrollTopAnchor, anchor: .top)
                model.viewportScrollOffset = 0
            }
            .onChange(of: model.activeTab) { _, _ in
                inertia.reset()
                proxy.scrollTo(scrollTopAnchor, anchor: .top)
                model.viewportScrollOffset = 0
            }
            .onChange(of: model.currentPage) { _, _ in
                inertia.reset()
                proxy.scrollTo(scrollTopAnchor, anchor: .top)
                model.viewportScrollOffset = 0
            }
            .onChange(of: model.isPaginating) { _, _ in
                inertia.reset()
                proxy.scrollTo(scrollTopAnchor, anchor: .top)
                model.viewportScrollOffset = 0
            }
            .onReceive(scrollDriver.requests) { target in
                scrollPosition.scrollTo(y: target)
            }
            .onChange(of: inertia.request) { _, request in
                guard let request else { return }
                withAnimation(.easeOut(duration: 0.5)) {
                    scrollPosition.scrollTo(y: request.target)
                }
            }
        }
    }

    /// Fades the scrolling content into the static wallpaper without masking
    /// the entire scroll view. Masking the scroll view forces an offscreen
    /// render on every frame; these fixed bands are rendered once.
    private func topFadeOverlay(viewport: CGSize) -> some View {
        let height = LauncherMetrics.scrollTopFadeEnd
        let start = LauncherMetrics.scrollTopFadeStart
        let bandStart = start / max(height, 1)
        let bandFraction = max(height - start, 1) / max(height, 1)
        let mask = LinearGradient(
            stops: [
                .init(color: .black, location: 0.0),
                .init(color: .black, location: bandStart),
                .init(color: .black.opacity(0.78), location: bandStart + bandFraction * 0.32),
                .init(color: .black.opacity(0.32), location: bandStart + bandFraction * 0.68),
                .init(color: .clear, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        return ZStack(alignment: .top) {
            background(viewport: viewport)
        }
        .frame(width: viewport.width, height: height, alignment: .top)
        .clipped()
        .mask(mask)
        .allowsHitTesting(false)
    }

    private func bottomFadeOverlay(viewport: CGSize) -> some View {
        let height = model.showsTabBar
            ? LauncherMetrics.tabBarFadeHeight
            : LauncherMetrics.bottomFadeHeight
        let stops: [Gradient.Stop]
        if model.showsTabBar {
            // Reach full opacity at the tab bar's top edge so icons fade into
            // the blurred wallpaper instead of being cut off by the bar.
            let opaqueFraction = max(
                0,
                min(1, (height - tabBarReservedHeight) / max(height, 1))
            )
            stops = [
                .init(color: .clear, location: 0.0),
                .init(color: .black.opacity(0.10), location: opaqueFraction * 0.20),
                .init(color: .black.opacity(0.28), location: opaqueFraction * 0.45),
                .init(color: .black.opacity(0.58), location: opaqueFraction * 0.70),
                .init(color: .black.opacity(0.86), location: opaqueFraction * 0.90),
                .init(color: .black, location: opaqueFraction),
                .init(color: .black, location: 1.0)
            ]
        } else {
            stops = [
                .init(color: .clear, location: 0.0),
                .init(color: .black.opacity(0.16), location: 0.22),
                .init(color: .black.opacity(0.48), location: 0.48),
                .init(color: .black.opacity(0.80), location: 0.75),
                .init(color: .black, location: 1.0)
            ]
        }
        let mask = LinearGradient(
            stops: stops,
            startPoint: .top,
            endPoint: .bottom
        )
        return ZStack(alignment: .bottom) {
            background(viewport: viewport)
        }
        .frame(width: viewport.width, height: height, alignment: .bottom)
        .clipped()
        .mask(mask)
        .allowsHitTesting(false)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            if model.isScanning && model.allApps.isEmpty {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.large)
                    .tint(.white)
                Text("正在扫描应用…")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
            } else if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if model.allApps.isEmpty {
                    Image(systemName: "square.grid.3x3")
                        .font(.system(size: 38, weight: .light))
                        .foregroundStyle(.white.opacity(0.60))
                    Text("没有找到可显示的应用")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                    Button("重新扫描") {
                        model.scanIfNeeded(force: true)
                    }
                    .buttonStyle(.borderedProminent)
                } else if model.activeTab == .favorites {
                    Image(systemName: "clock")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.white.opacity(0.60))
                    Text("常用标签里还没有应用")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("打开过的应用会按使用频率出现在这里。")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.62))
                } else if model.activeTab == .custom {
                    Image(systemName: "tag")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.white.opacity(0.60))
                    Text("自定义标签里还没有应用")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                    Text(
                        model.tabSettings.editingEnabled
                            ? "在应用上右键选择“加入自定义标签”，或在编辑状态把应用拖到自定义标签上。"
                            : "在设置 › 标签 中开启标签编辑功能后，即可把应用加入自定义标签。"
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                } else {
                    Image(systemName: "square.grid.3x3")
                        .font(.system(size: 38, weight: .light))
                        .foregroundStyle(.white.opacity(0.60))
                    Text("这个分类里还没有应用")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("应用分类来自系统的应用类别信息。")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.62))
                }
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.white.opacity(0.60))
                Text("没有找到“\(model.query)”")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                Text("可以试试应用名、拼音全拼或首字母，例如 wx / weixin")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.62))
            }

            if model.isScanning && !model.allApps.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text("正在更新应用列表…")
                }
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.62))
            }
        }
        .padding(.bottom, 60)
        .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 2)
    }

    private var tabBar: some View {
        GeometryReader { geometry in
            let frames = LauncherTabBarMetrics.pillFrames(
                titles: model.tabTitles,
                viewportWidth: geometry.size.width
            )
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(
                        width: geometry.size.width,
                        height: LauncherTabBarMetrics.height
                    )
                    .onTapGesture {}
                ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                    if frames.indices.contains(index) {
                        tabPill(tab: tab, frame: frames[index])
                        .position(
                            x: frames[index].rect.midX,
                            y: LauncherTabBarMetrics.height / 2
                        )
                    }
                }
            }
            .frame(width: geometry.size.width, height: LauncherTabBarMetrics.height)
        }
        .frame(height: LauncherTabBarMetrics.height)
    }

    private func tabPill(
        tab: LauncherTab,
        frame: LauncherTabBarMetrics.PillFrame
    ) -> some View {
        let title = tab.title(customName: model.customTabDisplayName)
        let isSelected = model.activeTab == tab
        let isDropTarget = tab == .custom && model.tabDropTarget == .custom
        return Button {
            model.selectTab(tab)
        } label: {
            tabPillContent(
                title: title,
                isSelected: isSelected,
                isDropTarget: isDropTarget,
                width: frame.width
            )
        }
        .buttonStyle(.plain)
        .frame(width: frame.width, height: LauncherTabBarMetrics.height)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(title)
    }

    private func tabPillContent(
        title: String,
        isSelected: Bool,
        isDropTarget: Bool,
        width: CGFloat
    ) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tabTextColor(isSelected: isSelected))
            .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: width, height: LauncherTabBarMetrics.height)
            .background(tabPillBackground(isSelected: isSelected, isDropTarget: isDropTarget))
            .overlay(tabPillBorder(isSelected: isSelected, isDropTarget: isDropTarget))
    }

    private func tabTextColor(isSelected: Bool) -> Color {
        isSelected ? Color.white.opacity(0.98) : Color.white.opacity(0.72)
    }

    private func tabPillBackground(
        isSelected: Bool,
        isDropTarget: Bool
    ) -> some View {
        let fill: Color
        if isDropTarget {
            fill = Color.accentColor.opacity(0.55)
        } else {
            fill = Color.white.opacity(isSelected ? 0.22 : 0.10)
        }
        return RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(fill)
    }

    private func tabPillBorder(
        isSelected: Bool,
        isDropTarget: Bool
    ) -> some View {
        let color: Color
        if isDropTarget {
            color = Color.white.opacity(0.75)
        } else {
            color = Color.white.opacity(isSelected ? 0.24 : 0.06)
        }
        return RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(color, lineWidth: isDropTarget ? 1.5 : 0.75)
    }

    private var footer: some View {
        Group {
            if model.isRenamingFolder {
                HStack(alignment: .center, spacing: 32) {
                    hint("↩", "完成命名")
                    hint("esc", "取消")
                    hint("点空白", "完成")
                }
            } else if model.isEditing {
                if model.isShowingFolder {
                    HStack(alignment: .center, spacing: 32) {
                        hint("拖动", "调整顺序")
                        hint("点空白", "返回")
                        hint("esc", "返回")
                        hint(settings.hotKey.display, "唤起 / 收起")
                    }
                } else {
                    HStack(alignment: .center, spacing: 28) {
                        hint(
                            "拖动",
                            model.isPaginating && model.pageCount > 1
                                ? "排序 / 边缘翻页"
                                : "调整顺序"
                        )
                        if model.activeTab != .custom {
                            hint("悬停", "1.5s 建文件夹")
                            if model.tabSettings.editingEnabled, model.showsCustomTab {
                                hint("拖到标签", "加入自定义")
                            }
                        }
                        hint("点空白", "完成")
                        hint("esc", "完成")
                    }
                }
            } else if model.isShowingFolder {
                HStack(alignment: .center, spacing: 38) {
                    hint("↩", "打开")
                    hint("点空白", "返回")
                    hint("esc", "返回")
                    hint(settings.hotKey.display, "唤起 / 收起")
                }
            } else {
                HStack(alignment: .center, spacing: 38) {
                    hint("↑↓←→", "选择")
                    hint("↩", "打开")
                    hint("esc", "关闭")
                    hint(settings.hotKey.display, "唤起 / 收起")
                }
            }
        }
        .frame(height: 20, alignment: .center)
        .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(key)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .frame(height: 20, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                )

            Text(label)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.white.opacity(0.54))
                .lineLimit(1)
                .frame(height: 20, alignment: .center)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct AppTile: View {
    let item: AppItem
    let iconSize: CGFloat
    let isSelected: Bool
    let isRunning: Bool
    let isPinnedToDock: Bool
    let onLaunch: () -> Void
    let onHover: (Bool) -> Void
    let onReveal: () -> Void
    let onShowInfo: () -> Void
    let onQuickLook: () -> Void
    let onShare: () -> Void
    let onToggleDock: () -> Void
    let onQuit: () -> Void
    let canAddToCustomTab: Bool
    let isInCustomTab: Bool
    let onAddToCustomTab: () -> Void
    let onRemoveFromCustomTab: () -> Void

    var body: some View {
        let scale = iconSize / LauncherMetrics.defaultIconSize
        let labelScale = LauncherMetrics.labelScale(iconSize: iconSize)

        VStack(spacing: LauncherMetrics.tileVerticalSpacing) {
            Image(nsImage: item.icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: iconSize, height: iconSize)
                .background(
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.white.opacity(isSelected ? 0.30 : 0.0),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: 61 * scale
                            )
                        )
                        .frame(width: 122 * scale, height: 122 * scale)
                )
                .scaleEffect(isSelected ? 1.20 : 1.0)
                .offset(y: isSelected ? -6 * scale : 0)
                .shadow(
                    color: .black.opacity(isSelected ? 0.52 : 0.34),
                    radius: (isSelected ? 26 : 12) * scale,
                    x: 0,
                    y: (isSelected ? 14 : 6) * scale
                )
                .modifier(AppIconGlow(isSelected: isSelected, scale: scale))
                .animation(.spring(response: 0.32, dampingFraction: 0.68), value: isSelected)

            Text(item.name)
                .font(.system(size: 13 * labelScale, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.86))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(
                    width: LauncherMetrics.labelWidth(iconSize: iconSize),
                    height: LauncherMetrics.tileLabelHeight,
                    alignment: .top
                )
                .scaleEffect(isSelected ? 1.04 : 1.0)
                .shadow(
                    color: .black.opacity(isSelected ? 0.70 : 0.50),
                    radius: 2,
                    x: 0,
                    y: 1
                )
                .animation(.easeOut(duration: 0.15), value: isSelected)

            ZStack {
                if isRunning {
                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(
                            width: LauncherMetrics.tileDotHeight,
                            height: LauncherMetrics.tileDotHeight
                        )
                        .shadow(color: .white.opacity(isSelected ? 0.6 : 0.25), radius: isSelected ? 4 : 2)
                        .transition(.opacity)
                } else {
                    Color.clear.frame(
                        width: LauncherMetrics.tileDotHeight,
                        height: LauncherMetrics.tileDotHeight
                    )
                }
            }
            .frame(height: LauncherMetrics.tileDotHeight)
        }
        .padding(.horizontal, 8)
        .padding(.top, LauncherMetrics.tileIconTopPadding)
        .padding(.bottom, LauncherMetrics.tileBottomPadding)
        .contentShape(Rectangle())
        .onTapGesture {
            onLaunch()
        }
        .onHover(perform: onHover)
        .contextMenu {
            Button("打开") {
                onLaunch()
            }
            if canAddToCustomTab {
                if isInCustomTab {
                    Button("从自定义标签移除") {
                        onRemoveFromCustomTab()
                    }
                } else {
                    Button("加入自定义标签") {
                        onAddToCustomTab()
                    }
                }
            }
            Button("在访达中显示") {
                onReveal()
            }
            Button("显示简介") {
                onShowInfo()
            }
            Button("快速查看") {
                onQuickLook()
            }
            Button("分享…") {
                onShare()
            }
            Divider()
            Button(isPinnedToDock ? "移出 Dock 栏" : "添加到 Dock 栏") {
                onToggleDock()
            }
            if isRunning {
                Divider()
                Button("退出应用") {
                    onQuit()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.name))
        .accessibilityValue(Text(isRunning ? "正在运行" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            onLaunch()
        }
        .help(item.name)
    }
}

private struct AppIconGlow: ViewModifier {
    let isSelected: Bool
    let scale: CGFloat

    func body(content: Content) -> some View {
        if isSelected {
            content.shadow(color: .white.opacity(0.22), radius: 22 * scale)
        } else {
            content
        }
    }
}

private struct FolderIconView: View {
    let apps: [AppItem]
    let iconSize: CGFloat

    var body: some View {
        let visible = Array(apps.prefix(9))
        let columns: Int
        if visible.count <= 1 {
            columns = 1
        } else if visible.count <= 4 {
            columns = 2
        } else {
            columns = 3
        }
        let miniSize: CGFloat
        if columns == 1 {
            miniSize = iconSize * 0.46
        } else if columns == 2 {
            miniSize = iconSize * 0.30
        } else {
            miniSize = iconSize * 0.23
        }
        let spacing = iconSize * 0.06
        let rows: [[AppItem]] = stride(from: 0, to: visible.count, by: columns).map { start in
            Array(visible[start..<min(start + columns, visible.count)])
        }
        let corner = iconSize * 0.24

        return RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color.white.opacity(0.13))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
            )
            .overlay(
                VStack(spacing: spacing) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: spacing) {
                            ForEach(row) { app in
                                Image(nsImage: app.icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: miniSize, height: miniSize)
                            }
                        }
                    }
                }
                .padding(iconSize * 0.1)
            )
            .frame(width: iconSize, height: iconSize)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

private struct FolderRenameContext {
    let draft: FolderRenameDraft
    let focus: FocusCoordinator
    let onSubmit: () -> Void
    let onCancel: () -> Void
}

private struct FolderTileContent: View {
    let folder: LauncherFolder
    let apps: [AppItem]
    let iconSize: CGFloat
    let isSelected: Bool
    let isRunning: Bool
    let renameContext: FolderRenameContext?

    var body: some View {
        let scale = iconSize / LauncherMetrics.defaultIconSize
        let labelScale = LauncherMetrics.labelScale(iconSize: iconSize)
        let labelWidth = LauncherMetrics.labelWidth(iconSize: iconSize)

        VStack(spacing: LauncherMetrics.tileVerticalSpacing) {
            FolderIconView(apps: apps, iconSize: iconSize)
                .background(
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.white.opacity(isSelected ? 0.30 : 0.0),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: 61 * scale
                            )
                        )
                        .frame(width: 122 * scale, height: 122 * scale)
                )
                .scaleEffect(isSelected ? 1.20 : 1.0)
                .offset(y: isSelected ? -6 * scale : 0)
                .shadow(
                    color: .black.opacity(isSelected ? 0.52 : 0.34),
                    radius: (isSelected ? 26 : 12) * scale,
                    x: 0,
                    y: (isSelected ? 14 : 6) * scale
                )
                .modifier(AppIconGlow(isSelected: isSelected, scale: scale))
                .animation(.spring(response: 0.32, dampingFraction: 0.68), value: isSelected)

            Group {
                if let renameContext {
                    FolderNameEditor(
                        draft: renameContext.draft,
                        focus: renameContext.focus,
                        fontSize: 13 * labelScale,
                        fontWeight: .semibold,
                        alignment: .center,
                        onSubmit: renameContext.onSubmit,
                        onCancel: renameContext.onCancel
                    )
                    .frame(width: labelWidth - 8, height: 22)
                    .padding(.horizontal, 4)
                    .frame(width: labelWidth, height: LauncherMetrics.tileLabelHeight)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.black.opacity(0.32))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.42), lineWidth: 1)
                    )
                    .id(folder.id)
                } else {
                    Text(folder.name)
                        .font(.system(size: 13 * labelScale, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.86))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                        .frame(
                            width: labelWidth,
                            height: LauncherMetrics.tileLabelHeight,
                            alignment: .top
                        )
                        .scaleEffect(isSelected ? 1.04 : 1.0)
                        .shadow(
                            color: .black.opacity(isSelected ? 0.70 : 0.50),
                            radius: 2,
                            x: 0,
                            y: 1
                        )
                        .animation(.easeOut(duration: 0.15), value: isSelected)
                }
            }

            ZStack {
                if isRunning {
                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(
                            width: LauncherMetrics.tileDotHeight,
                            height: LauncherMetrics.tileDotHeight
                        )
                        .shadow(color: .white.opacity(isSelected ? 0.6 : 0.25), radius: isSelected ? 4 : 2)
                        .transition(.opacity)
                } else {
                    Color.clear.frame(
                        width: LauncherMetrics.tileDotHeight,
                        height: LauncherMetrics.tileDotHeight
                    )
                }
            }
            .frame(height: LauncherMetrics.tileDotHeight)
        }
        .padding(.horizontal, 8)
        .padding(.top, LauncherMetrics.tileIconTopPadding)
        .padding(.bottom, LauncherMetrics.tileBottomPadding)
    }
}

private struct FolderTile: View {
    let folder: LauncherFolder
    let apps: [AppItem]
    let iconSize: CGFloat
    let isSelected: Bool
    let isRunning: Bool
    let renameContext: FolderRenameContext?
    let onOpen: () -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        FolderTileContent(
            folder: folder,
            apps: apps,
            iconSize: iconSize,
            isSelected: isSelected,
            isRunning: isRunning,
            renameContext: renameContext
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onOpen()
        }
        .onHover(perform: onHover)
        .contextMenu {
            Button("打开") {
                onOpen()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(folder.name))
        .accessibilityValue(Text(isRunning ? "正在运行" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            onOpen()
        }
        .help(folder.name)
    }
}

final class JiggleAnimator: ObservableObject {
    @Published private(set) var phase = false
    private var timer: Timer?

    func setActive(_ active: Bool) {
        if active {
            guard timer == nil else { return }
            phase = false
            let timer = Timer(timeInterval: 0.17, repeats: true) { [weak self] _ in
                self?.phase.toggle()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
            if phase {
                phase = false
            }
        }
    }

    deinit {
        timer?.invalidate()
    }
}

private struct JiggleModifier: ViewModifier {
    @ObservedObject var animator: JiggleAnimator
    let enabled: Bool
    let index: Int

    func body(content: Content) -> some View {
        let direction: Double = index % 2 == 0 ? 1 : -1
        let angle = enabled ? (animator.phase ? 1.35 : -1.35) * direction : 0
        return content
            .rotationEffect(.degrees(angle))
            .animation(
                enabled
                    ? .easeInOut(duration: 0.17)
                    : .easeOut(duration: 0.12),
                value: animator.phase
            )
            .animation(.easeOut(duration: 0.12), value: enabled)
    }
}

private struct DragOverlay: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var interaction: LauncherInteraction
    let layout: LauncherMetrics.GridLayout
    let viewport: CGSize

    var body: some View {
        ZStack {
            if let target = targetHighlight() {
                target
            }
            if let preview = folderPreviewView() {
                preview
            } else if let ghost = ghostView() {
                ghost
            }
        }
        .frame(width: viewport.width, height: viewport.height)
        .allowsHitTesting(false)
    }

    private var draggedID: String? {
        interaction.dragEntry?.id
    }

    private func targetHighlight() -> AnyView? {
        guard interaction.folderPreview == nil,
              let targetIndex = interaction.targetIndex,
              let targetEntry = model.entry(at: targetIndex),
              targetEntry.id != draggedID,
              let frames = LauncherMetrics.frames(
                  for: targetIndex,
                  layout: layout,
                  scrollOffset: model.viewportScrollOffset
              )
        else { return nil }

        let isFolderAdd = targetEntry.isFolder && interaction.dragEntry?.appItem != nil
        let corner = layout.iconSize * 0.24
        let fill = Color.white.opacity(isFolderAdd ? 0.24 : 0.10)
        let stroke = Color.white.opacity(isFolderAdd ? 0.72 : 0.32)
        return AnyView(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(stroke, lineWidth: isFolderAdd ? 2.0 : 1.2)
                )
                .frame(width: frames.icon.width + 12, height: frames.icon.height + 12)
                .position(x: frames.icon.midX, y: frames.icon.midY)
        )
    }

    private func folderPreviewView() -> AnyView? {
        guard let preview = interaction.folderPreview,
              let targetIndex = model.visibleEntries.firstIndex(where: { $0.id == preview.targetEntryID }),
              let frames = LauncherMetrics.frames(
                  for: targetIndex,
                  layout: layout,
                  scrollOffset: model.viewportScrollOffset
              )
        else { return nil }

        let apps = preview.appIDs.compactMap { model.appItem(for: $0) }
        guard !apps.isEmpty else { return nil }
        let folder = LauncherFolder(id: preview.id, name: "文件夹", appIDs: preview.appIDs)
        return AnyView(
            FolderTileContent(
                folder: folder,
                apps: apps,
                iconSize: layout.iconSize,
                isSelected: false,
                isRunning: false,
                renameContext: nil
            )
            .frame(width: frames.tile.width, height: frames.tile.height, alignment: .top)
            .position(x: frames.tile.midX, y: frames.tile.midY)
            .id(preview.id)
            .transition(.scale(scale: 0.78).combined(with: .opacity))
        )
    }

    private func ghostView() -> AnyView? {
        guard let entry = interaction.dragEntry, interaction.folderPreview == nil else { return nil }
        let ghostSize = layout.iconSize * 1.14
        let content: AnyView
        switch entry {
        case .app(let item):
            content = AnyView(
                Image(nsImage: item.icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: ghostSize, height: ghostSize)
            )
        case .folder(let folder):
            content = AnyView(
                FolderIconView(apps: model.apps(in: folder), iconSize: ghostSize)
            )
        }
        return AnyView(
            content
                .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 12)
                .position(x: interaction.dragPoint.x, y: interaction.dragPoint.y)
        )
    }
}

/// The incoming page in the interactive pagination transition. It slides in
/// beside the current page while the wallpaper and chrome stay fixed, matching
/// the iOS Home Screen page swipe.
private struct PageTransitionLayer: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var transition: PageTransitionController
    let layout: LauncherMetrics.GridLayout
    let viewport: CGSize
    let iconSize: CGFloat
    let gridBottomPadding: CGFloat

    var body: some View {
        if let entries = incomingEntries {
            transitionView(entries: entries)
        }
    }

    private var incomingEntries: [LauncherEntry]? {
        guard transition.isActive, transition.direction != 0 else { return nil }
        let page = model.currentPage + transition.direction
        let entries = model.entries(forPage: page)
        return entries.isEmpty ? nil : entries
    }

    private func transitionView(entries: [LauncherEntry]) -> some View {
        let progress = max(0, min(1, transition.progress))
        let offset = CGFloat(transition.direction) * (1 - progress) * viewport.width

        return ScrollView(.vertical, showsIndicators: false) {
            // The main scroll content leaves an 8pt gap between its top
            // anchor and the grid. Mirror that gap so the incoming page
            // shares the same vertical rhythm during the slide.
            VStack(spacing: 8) {
                Color.clear
                    .frame(height: LauncherMetrics.gridTopInset)
                grid(entries: entries)
            }
        }
        .scrollDisabled(true)
        .frame(
            width: viewport.width,
            height: model.showsTabBar
                ? LauncherMetrics.tabBarTop(viewportHeight: viewport.height)
                : viewport.height
        )
        .offset(x: offset)
        .allowsHitTesting(false)
    }

    private func grid(entries: [LauncherEntry]) -> some View {
        let columns = Array(
            repeating: GridItem(
                .flexible(minimum: 120, maximum: .infinity),
                spacing: LauncherMetrics.columnSpacing,
                alignment: .top
            ),
            count: layout.columns
        )
        return LazyVGrid(columns: columns, alignment: .center, spacing: layout.rowSpacing) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { _, entry in
                Group {
                    switch entry {
                    case .app(let item):
                        AppTile(
                            item: item,
                            iconSize: iconSize,
                            isSelected: false,
                            isRunning: model.isRunning(item),
                            isPinnedToDock: false,
                            onLaunch: {},
                            onHover: { _ in },
                            onReveal: {},
                            onShowInfo: {},
                            onQuickLook: {},
                            onShare: {},
                            onToggleDock: {},
                            onQuit: {},
                            canAddToCustomTab: false,
                            isInCustomTab: false,
                            onAddToCustomTab: {},
                            onRemoveFromCustomTab: {}
                        )
                    case .folder(let folder):
                        FolderTile(
                            folder: folder,
                            apps: model.apps(in: folder),
                            iconSize: iconSize,
                            isSelected: false,
                            isRunning: model.isRunning(folder: folder),
                            renameContext: nil,
                            onOpen: {},
                            onHover: { _ in }
                        )
                    }
                }
            }
        }
        .padding(.horizontal, LauncherMetrics.horizontalPadding)
        .padding(.top, LauncherMetrics.gridContentTopPadding)
        .padding(.bottom, gridBottomPadding)
        .frame(maxWidth: LauncherMetrics.gridMaxWidth)
        .frame(maxWidth: .infinity)
    }
}

import AppKit
import Combine
import CoreGraphics
import Darwin
import QuickLookUI
import QuartzCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    typealias WindowImageFunction = @convention(c) (
        CGRect, UInt32, UInt32, UInt32
    ) -> Unmanaged<CGImage>?

    /// `CGWindowListCreateImage` is marked unavailable in newer SDKs, but it is
    /// still present at runtime. Resolve it dynamically for the development-only
    /// `--snapshot` helper, which captures only LightPad's own window. Wallpaper
    /// capture resolves the same symbol separately in `WallpaperModel`.
    static let windowImageFunction: WindowImageFunction? = {
        guard let handle = dlopen(
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
            RTLD_LAZY
        ), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            return nil
        }
        return unsafeBitCast(symbol, to: WindowImageFunction.self)
    }()

    let model = LauncherModel()
    private let settings = AppSettings()
    private let wallpaperModel = WallpaperModel()
    private let scrollInertia = ScrollInertiaController()
    private let pageTransition = PageTransitionController()
    private var pageIdleSettleWorkItem: DispatchWorkItem?
    private var pageCommitWorkItem: DispatchWorkItem?
    private var pageTransitionCancellable: AnyCancellable?
    private let interaction = LauncherInteraction()
    private let scrollDriver = LauncherScrollDriver()
    private let hotKeyManager = HotKeyManager()
    var window: LauncherWindow?
    private var launcherHostingView: NSHostingView<LauncherRootView>?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var openMenuItem: NSMenuItem?
    private var loginItemMenuItem: NSMenuItem?
    private var keyMonitor: Any?
    private var rightClickMonitor: Any?
    private var scrollMonitor: Any?
    private var pointerMonitor: Any?
    private var activePress: ActivePress?
    private var swallowNextMouseUp = false
    private var mergeDwellWorkItem: DispatchWorkItem?
    private var mergeHoverTargetID: String?
    private var dragAutoScrollTimer: Timer?
    private var dragPageEdgeDirection = 0
    private var dragPageEdgeArmedAt: CFTimeInterval = 0
    private var dragPageEdgeConsumed = false
    private var launchOverlayWindow: NSWindow?
    private var launchOverlayImageView: NSImageView?
    private var launchWindowTimer: Timer?
    private var launchTargetApp: NSRunningApplication?
    private var launchStartedAt: Date?
    private var launchTargetActiveAt: Date?
    private var launchSession = UUID()
    private var isLaunching = false
    private var isLaunchFading = false
    private var isPreparingToShow = false
    private var gesturePresentationReady = false
    private var pendingGestureOpen = false
    private var presentationRequestID = UUID()
    private enum GestureMode {
        case opening
        case closing
    }
    private var gestureMode: GestureMode?
    private var isGestureActive: Bool { gestureMode != nil }
    private var ignoresCurrentGesture = false
    private var gestureProgress: CGFloat = 0
    private var gestureLatched = false
    private var quickLookItem: AppPreviewItem?
    private var sharingPicker: NSSharingServicePicker?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var settingsSubscriptions = Set<AnyCancellable>()
    private var previousApp: NSRunningApplication?
    private var isHiding = false
    private var hideSession = UUID()
    private var hideFallbackWorkItem: DispatchWorkItem?
    private let loginAgentLabel = "com.inklight.lightpad.login"

    private struct ActivePress {
        let entryID: String
        let startIndex: Int
        let startedInEditingMode: Bool
        let startedOnFolderTitle: Bool
        let startPoint: CGPoint
        var latestPoint: CGPoint
        var holdWorkItem: DispatchWorkItem?
        var didEnterEditing = false
        var isDragging = false
        var cancelled = false
    }

    private var launchDebug: Bool {
        CommandLine.arguments.contains("--launch-debug")
    }

    private var spaceDebugEnabled: Bool {
        CommandLine.arguments.contains("--space-debug")
    }

    private var launcherPresentationAction: LauncherPresentationAction {
        let currentWindow = window
        return LauncherPresentationPolicy.action(
            isVisible: currentWindow?.isVisible ?? false,
            isOnActiveSpace: currentWindow?.isOnActiveSpace ?? false,
            isTransitioning: isPreparingToShow
                || isHiding
                || isLaunching
                || isGestureActive
        )
    }

    private func windowSpaceSummary(_ target: LauncherWindow? = nil) -> String {
        guard let target = target ?? window else { return "window=none" }
        let launcherWindowCount = NSApp.windows.filter { $0 is LauncherWindow }.count
        return "window=\(target.windowNumber) visible=\(target.isVisible) onActiveSpace=\(target.isOnActiveSpace) collectionBehavior=\(target.collectionBehavior.rawValue) appActive=\(NSApp.isActive) launcherWindows=\(launcherWindowCount)"
    }

    private lazy var spaceDebugLogURL: URL = {
        let supportDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        return supportDirectory
            .appendingPathComponent("LightPad", isDirectory: true)
            .appendingPathComponent("space-debug.log")
    }()

    private func spaceDebugLog(_ message: @autoclosure () -> String) {
        guard spaceDebugEnabled else { return }
        let text = message()
        let url = spaceDebugLogURL
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let line = "\(Date().timeIntervalSince1970) \(text)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
        NSLog("LightPad space debug: %@", text)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A launcher must not pass its own Electron/Node launch switches to
        // target apps. See LaunchEnvironment for the rationale.
        LaunchEnvironment.sanitizeProcessEnvironment()
        NSApp.setActivationPolicy(.accessory)

        if CommandLine.arguments.contains("--list-apps") {
            let apps = AppScanner()
                .scanSync(includeIcons: false)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for app in apps {
                print("\(app.name)\t\(app.url.path)")
            }
            print("TOTAL\t\(apps.count)")
            exit(0)
        }

        if let searchQuery = argumentValue(for: "--search") {
            let apps = AppScanner().scanSync(includeIcons: false)
            let results = SearchEngine.search(query: searchQuery, apps: apps) { _ in 0 }
            for app in results.prefix(12) {
                print("\(app.name)\t\(app.url.path)")
            }
            print("TOTAL\t\(results.count)")
            exit(0)
        }

        model.onLaunchRequested = { [weak self] item in
            self?.launch(item)
        }
        model.onDismissRequested = { [weak self] in
            self?.hide(restorePrevious: true, source: "dismiss")
        }
        model.onShowInfoRequested = { [weak self] item in
            self?.showInfoInFinder(for: item)
        }
        model.onQuickLookRequested = { [weak self] item in
            self?.showQuickLook(for: item)
        }
        model.onShareRequested = { [weak self] item in
            self?.share(item)
        }
        pageTransitionCancellable = model.$activeTab
            .dropFirst()
            .sink { [weak self] _ in
                self?.resetPageTransition()
            }

        buildMainMenu()
        observeApplicationEvents()
        installKeyMonitor()
        installRightClickMonitor()
        installScrollMonitor()
        installPointerMonitor()
        registerInitialHotKey()
        buildStatusItem()
        startGestureMonitor()

        model.refreshRunningApps()
        model.scanIfNeeded(force: true)
        settings.$iconStyle
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.model.scanIfNeeded(force: true)
            }
            .store(in: &settingsSubscriptions)

        if CommandLine.arguments.contains("--open-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.showSettingsWindow()
            }
        } else if !CommandLine.arguments.contains("--background") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.show(source: "launch")
            }
        }

        scheduleSnapshotIfRequested()

        if let testPath = argumentValue(for: "--launch-path") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self else { return }
                self.model.launch(self.debugItem(forPath: testPath))
            }
        }

    }

    private func debugItem(forPath path: String) -> AppItem {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let bundle = Bundle(url: url)
        return model.allApps.first { $0.url.standardizedFileURL == url }
            ?? AppItem(
                id: bundle?.bundleIdentifier ?? path,
                url: url,
                name: url.deletingPathExtension().lastPathComponent,
                bundleIdentifier: bundle?.bundleIdentifier,
                category: AppCategory.category(
                    for: bundle?.object(
                        forInfoDictionaryKey: "LSApplicationCategoryType"
                    ) as? String
                ),
                icon: NSImage(named: NSImage.applicationIconName) ?? NSImage(),
                searchKeys: []
            )
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        let action = launcherPresentationAction
        spaceDebugLog(
            "reopen source=reopen hasVisibleWindows=\(flag) action=\(action) before=\(windowSpaceSummary())"
        )
        if action == .show, settingsWindow?.isVisible != true {
            show(source: "reopen")
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let rightClickMonitor {
            NSEvent.removeMonitor(rightClickMonitor)
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        if let pointerMonitor {
            NSEvent.removeMonitor(pointerMonitor)
        }
        cancelPointerInteraction()
        cancelMergeDwell()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        dismissQuickLook()
        dismissSharingPicker()
        TouchGestureMonitor.shared.stop()
        hotKeyManager.unregister()
    }

    /// Keep one SwiftUI hosting view for the lifetime of the app. Moving it
    /// between fresh NSWindows preserves the search field, scroll position and
    /// other view state while allowing each presentation to own a new window.
    private func launcherHostingViewIfNeeded() -> NSHostingView<LauncherRootView> {
        if let launcherHostingView {
            return launcherHostingView
        }
        let hostingView = NSHostingView(
            rootView: LauncherRootView(
                model: model,
                settings: settings,
                wallpaper: wallpaperModel,
                inertia: scrollInertia,
                interaction: interaction,
                scrollDriver: scrollDriver,
                pageTransition: pageTransition
            )
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        launcherHostingView = hostingView
        return hostingView
    }

    private func makeLauncherWindow(frame: NSRect) -> LauncherWindow {
        let window = LauncherWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.hasShadow = false
        window.level = .popUpMenu
        window.collectionBehavior = LauncherPresentationPolicy.windowCollectionBehavior
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.isRestorable = false
        window.acceptsMouseMovedEvents = true
        window.alphaValue = 0
        window.isExcludedFromWindowsMenu = true
        return window
    }

    /// A fresh NSWindow is created for every presentation on the Space that is
    /// active at that moment. The previous window is ordered out, detached
    /// from the shared hosting view and closed so Windows cannot accumulate.
    @discardableResult
    private func replaceLauncherWindow(
        for screen: NSScreen,
        reason: String
    ) -> LauncherWindow {
        let previousWindow = window
        let previousSummary = windowSpaceSummary(previousWindow)
        let hostingView = launcherHostingViewIfNeeded()

        previousWindow?.orderOut(nil)
        previousWindow?.contentView = nil

        let nextWindow = makeLauncherWindow(frame: screen.frame)
        nextWindow.contentView = hostingView
        self.window = nextWindow

        if let previousWindow {
            // ARC owns launcher windows. Keep isReleasedWhenClosed false;
            // setting it true and calling close() over-releases under ARC.
            previousWindow.close()
        }
        spaceDebugLog(
            "window-replace reason=\(reason) previous=[\(previousSummary)] next=[\(windowSpaceSummary(nextWindow))]"
        )
        return nextWindow
    }

    /// A hidden main menu still powers standard editing shortcuts (⌘C/⌘V/⌘A…)
    /// for the search field in an accessory app.
    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "关于轻启",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "退出轻启",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "轻启")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "轻启 · 左键打开/收起 · 右键菜单 · \(settings.hotKey.display)"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(
            title: "打开启动台（\(settings.hotKey.display)）",
            action: #selector(openFromMenu),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)
        openMenuItem = openItem

        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let rescanItem = NSMenuItem(
            title: "重新扫描应用",
            action: #selector(rescanFromMenu),
            keyEquivalent: ""
        )
        rescanItem.target = self
        menu.addItem(rescanItem)

        let revealItem = NSMenuItem(
            title: "在访达中显示轻启",
            action: #selector(revealAppFromMenu),
            keyEquivalent: ""
        )
        revealItem.target = self
        menu.addItem(revealItem)

        let loginItem = NSMenuItem(
            title: "登录时启动",
            action: #selector(toggleLoginItem),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = FileManager.default.fileExists(atPath: loginAgentURL.path) ? .on : .off
        loginItemMenuItem = loginItem
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(
            title: "关于轻启",
            action: #selector(showAboutPanel),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(
            title: "退出轻启",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusMenu = menu
        statusItem = item
    }

    private func observeApplicationEvents() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self,
                      self.window?.isVisible == true,
                      !self.isHiding,
                      !self.isLaunching,
                      !self.isGestureActive
                else { return }
                self.hide(restorePrevious: false, source: "resign-active")
            }
        )

        observers.append(
            center.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.model.refreshDockPins()
                self?.wallpaperModel.checkAuthorizationAndReloadIfNeeded()
            }
        )

        let workspaceNotifications: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in workspaceNotifications {
            workspaceObservers.append(
                workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.model.refreshRunningApps()
                }
            )
        }
        // Remember the last real foreground app continuously. Sampling only
        // when our launcher opens is not enough: some entry points activate
        // LightPad first, so `frontmostApplication` is already ourselves and
        // a previously saved app from another Space would remain stale.
        for name in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ] {
            workspaceObservers.append(
                workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                    guard let self else { return }
                    let changedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    let frontmost = changedApp ?? NSWorkspace.shared.frontmostApplication
                    if let frontmost, frontmost.processIdentifier != getpid() {
                        self.previousApp = frontmost
                    }
                    if name == NSWorkspace.activeSpaceDidChangeNotification {
                        self.handleActiveSpaceChange()
                    }
                }
            )
        }
    }

    private func handleActiveSpaceChange() {
        spaceDebugLog("space-change \(windowSpaceSummary()) action=\(launcherPresentationAction)")
        guard let window, window.isVisible, !window.isOnActiveSpace else { return }
        discardLauncherAfterSpaceChange()
    }

    /// Switching away from a shown launcher must drop the old presentation
    /// without bringing another Space's app forward. The next invocation
    /// creates a fresh window on the then-active Space.
    private func discardLauncherAfterSpaceChange() {
        spaceDebugLog("space-cleanup start source=active-space-change \(windowSpaceSummary())")
        guard let window else { return }
        hideFallbackWorkItem?.cancel()
        hideFallbackWorkItem = nil
        hideSession = UUID()
        launchWindowTimer?.invalidate()
        launchWindowTimer = nil
        launchOverlayWindow?.orderOut(nil)
        launchOverlayWindow = nil
        launchOverlayImageView = nil
        presentationRequestID = UUID()

        endInteractiveState()
        resetPageTransition()
        dismissQuickLook()
        dismissSharingPicker()

        gestureMode = nil
        gestureLatched = false
        ignoresCurrentGesture = false
        gestureProgress = 0
        gesturePresentationReady = false
        pendingGestureOpen = false
        launchSession = UUID()
        launchTargetApp = nil
        launchStartedAt = nil
        launchTargetActiveAt = nil
        isPreparingToShow = false
        isHiding = false
        isLaunching = false
        isLaunchFading = false
        window.orderOut(nil)
        scrollInertia.reset()
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        model.resetAfterHide()
        spaceDebugLog(
            "space-cleanup done source=active-space-change restoredPrevious=false \(windowSpaceSummary())"
        )
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self,
                  let window = self.window,
                  window.isVisible,
                  !self.isHiding,
                  !self.isLaunching,
                  !self.isGestureActive,
                  event.window === window
            else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func installRightClickMonitor() {
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self,
                  let window = self.window,
                  window.isVisible,
                  !self.isHiding,
                  !self.isLaunching,
                  !self.isGestureActive,
                  event.window === window
            else { return event }

            let location = event.locationInWindow
            let point = CGPoint(x: location.x, y: window.frame.height - location.y)
            if self.isLauncherBackground(at: point) {
                DispatchQueue.main.async { [weak self] in
                    self?.showSettingsWindow()
                }
                return nil
            }
            return event
        }
    }

    private func installScrollMonitor() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self,
                  let window = self.window,
                  window.isVisible,
                  !self.isHiding,
                  !self.isLaunching,
                  !self.isGestureActive,
                  event.window === window
            else { return event }
            if self.settings.paginationEnabled, self.model.isPaginating {
                if self.model.draggingEntryID == nil,
                   !self.model.isRenamingFolder {
                    return self.handlePageTransitionScroll(event)
                } else {
                    self.resetPageTransition()
                }
                return nil
            }
            self.resetPageTransition()
            self.scrollInertia.handleScrollEvent(event)
            return event
        }
    }

    private func handlePageTransitionScroll(_ event: NSEvent) -> NSEvent? {
        guard !pageTransition.isSettling else { return nil }
        if !event.momentumPhase.isEmpty { return nil }

        let phase = event.phase
        if phase.contains(.began) {
            resetPageTransition()
        }

        let delta = PageTransitionController.horizontalDelta(event)
        if pageTransition.isActive {
            pageTransition.update(delta: delta)
        } else if abs(delta) > 0.01 {
            // Swiping fingers right should move the pages right (revealing the
            // previous page from the left); swiping left moves to the next page.
            let direction = delta > 0 ? -1 : 1
            let target = model.currentPage + direction
            if target >= 0, target < model.pageCount {
                pageTransition.begin(direction: direction)
                pageTransition.update(delta: delta)
            }
        }

        if !phase.isEmpty {
            if phase.contains(.cancelled) {
                settlePageTransition(commit: false)
            } else if phase.contains(.ended) {
                settlePageTransition()
            }
        } else if abs(delta) > 0.01 {
            schedulePageSettle()
        }
        return nil
    }

    private func schedulePageSettle() {
        cancelPageSettle()
        let work = DispatchWorkItem { [weak self] in
            self?.settlePageTransition()
        }
        pageIdleSettleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func cancelPageSettle() {
        pageIdleSettleWorkItem?.cancel()
        pageIdleSettleWorkItem = nil
    }

    private func cancelPageCommit() {
        pageCommitWorkItem?.cancel()
        pageCommitWorkItem = nil
    }

    private func resetPageTransition() {
        cancelPageSettle()
        cancelPageCommit()
        pageTransition.reset()
    }

    private func settlePageTransition(commit: Bool? = nil) {
        cancelPageSettle()
        guard pageTransition.isActive, !pageTransition.isSettling else { return }
        let shouldCommit = commit ?? (pageTransition.progress >= 0.35)
        let direction = pageTransition.direction
        let startTab = model.activeTab
        let startPage = model.currentPage
        let duration = 0.24
        withAnimation(.easeOut(duration: duration)) {
            pageTransition.beginSettling(to: shouldCommit ? 1 : 0)
        }

        cancelPageCommit()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pageCommitWorkItem = nil
            guard self.pageTransition.isActive,
                  self.pageTransition.isSettling,
                  self.pageTransition.direction == direction,
                  self.model.activeTab == startTab,
                  self.model.currentPage == startPage,
                  self.model.isPaginating
            else {
                self.resetPageTransition()
                return
            }
            if shouldCommit {
                let target = self.model.currentPage + direction
                if target >= 0, target < self.model.pageCount {
                    if direction > 0 {
                        self.model.nextPage()
                    } else {
                        self.model.previousPage()
                    }
                }
            }
            self.pageTransition.reset()
        }
        pageCommitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func installPointerMonitor() {
        pointerMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handlePointerEvent(event)
        }
    }

    private func handlePointerEvent(_ event: NSEvent) -> NSEvent? {
        guard let window,
              window.isVisible,
              !isHiding,
              !isLaunching,
              !isGestureActive,
              !isPreparingToShow,
              event.window === window
        else { return event }

        let point = launcherPoint(for: event, in: window)
        let layout = currentGridLayout()
        switch event.type {
        case .leftMouseDown:
            return handleLeftMouseDown(event, at: point, layout: layout)
        case .leftMouseDragged:
            return handleLeftMouseDragged(event, at: point, layout: layout)
        case .leftMouseUp:
            return handleLeftMouseUp(event, at: point, layout: layout)
        default:
            return event
        }
    }

    private func launcherPoint(for event: NSEvent, in window: LauncherWindow) -> CGPoint {
        let location = event.locationInWindow
        return CGPoint(x: location.x, y: window.frame.height - location.y)
    }

    private func currentGridLayout() -> LauncherMetrics.GridLayout {
        let viewportWidth = window?.frame.width ?? 0
        return LauncherMetrics.layout(
            viewportWidth: viewportWidth,
            iconSize: CGFloat(settings.iconSize)
        )
    }

    private func currentHeaderRect() -> CGRect {
        LauncherMetrics.searchBarRect(viewportWidth: window?.frame.width ?? 0)
    }

    private func entryIndex(
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout
    ) -> Int? {
        LauncherMetrics.itemIndex(
            at: point,
            itemCount: model.visibleEntries.count,
            layout: layout,
            scrollOffset: model.viewportScrollOffset
        )
    }

    private func isPointOverFolderTitle(
        at point: CGPoint,
        index: Int,
        layout: LauncherMetrics.GridLayout
    ) -> Bool {
        LauncherMetrics.labelFrame(
            for: index,
            layout: layout,
            scrollOffset: model.viewportScrollOffset
        )?.contains(point) == true
    }

    private func activeRenameField() -> NSTextField? {
        guard let field = model.focus.renameField, field.currentEditor() != nil else {
            return nil
        }
        return field
    }

    private func activeRenameFieldContains(_ point: CGPoint) -> Bool {
        guard let field = activeRenameField(),
              let contentView = field.window?.contentView
        else { return false }
        let rectInWindow = field.convert(field.bounds, to: nil)
        let topLeftRect = CGRect(
            x: rectInWindow.minX,
            y: contentView.bounds.height - rectInWindow.maxY,
            width: rectInWindow.width,
            height: rectInWindow.height
        )
        return topLeftRect.contains(point)
    }

    @discardableResult
    private func finishActiveRenameIfNeeded() -> Bool {
        let hasRename = model.renamingFolderID != nil || activeRenameField() != nil
        guard hasRename else { return false }
        if activeRenameField() != nil {
            window?.makeFirstResponder(nil)
        }
        model.commitRenameFolder()
        return true
    }

    private func endInteractiveState() {
        finishActiveRenameIfNeeded()
        cancelPointerInteraction()
        model.endEditing()
        swallowNextMouseUp = false
    }

    private func handleLeftMouseDown(
        _ event: NSEvent,
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout
    ) -> NSEvent? {
        guard let window else { return event }
        swallowNextMouseUp = false
        if event.modifierFlags.contains(.control) {
            if !activeRenameFieldContains(point) {
                finishActiveRenameIfNeeded()
            }
            return event
        }
        if activeRenameFieldContains(point) {
            return event
        }
        if activePress != nil || interaction.dragEntry != nil {
            cancelPointerInteraction()
        }
        if model.renamingFolderID != nil || activeRenameField() != nil {
            finishActiveRenameIfNeeded()
        }
        if currentHeaderRect().contains(point) {
            if !model.isShowingFolder {
                endInteractiveState()
            }
            return event
        }
        if model.showsTabBar,
           LauncherMetrics.tabBarBandRect(
               viewportWidth: window.frame.width,
               viewportHeight: window.frame.height
           ).contains(point) {
            if model.isEditing || model.renamingFolderID != nil {
                endInteractiveState()
            }
            return event
        }
        if let index = entryIndex(at: point, layout: layout),
           let entry = model.entry(at: index) {
            let titleHit = entry.isFolder
                && isPointOverFolderTitle(at: point, index: index, layout: layout)
            if model.isEditing {
                startPress(
                    entry: entry,
                    index: index,
                    point: point,
                    startedInEditingMode: true,
                    startedOnFolderTitle: titleHit,
                    delay: 0.35
                )
                return event
            }
            if !model.isSearching {
                startPress(
                    entry: entry,
                    index: index,
                    point: point,
                    startedInEditingMode: false,
                    startedOnFolderTitle: titleHit,
                    delay: 2.0
                )
            }
            return event
        }

        if model.isShowingFolder || model.isEditing {
            let wasShowingFolder = model.isShowingFolder
            let wasEditing = model.isEditing
            endInteractiveState()
            if wasShowingFolder {
                model.closeFolder()
            }
            if wasShowingFolder || wasEditing {
                model.focus.focusSearchField()
            }
            swallowNextMouseUp = true
            return nil
        }
        // In normal mode a click on empty launcher space dismisses the
        // launcher. The SwiftUI background used to receive this, but the
        // full-size grid ScrollView swallowed clicks inside its viewport.
        // Keep the empty-state views (which contain buttons) interactive and
        // leave the editing/folder branches above as the only edit-mode exits.
        if !model.visibleEntries.isEmpty,
           let dismiss = model.onDismissRequested,
           isLauncherBackground(at: point) {
            dismiss()
            return nil
        }
        return event
    }

    private func startPress(
        entry: LauncherEntry,
        index: Int,
        point: CGPoint,
        startedInEditingMode: Bool,
        startedOnFolderTitle: Bool,
        delay: TimeInterval
    ) {
        var press = ActivePress(
            entryID: entry.id,
            startIndex: index,
            startedInEditingMode: startedInEditingMode,
            startedOnFolderTitle: startedOnFolderTitle,
            startPoint: point,
            latestPoint: point
        )
        let work = DispatchWorkItem { [weak self] in
            self?.holdTimerFired(entryID: entry.id)
        }
        press.holdWorkItem = work
        activePress = press
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func holdTimerFired(entryID: String) {
        guard var press = activePress,
              press.entryID == entryID,
              !press.cancelled
        else { return }

        if press.startedInEditingMode {
            press.holdWorkItem = nil
            activePress = press
            guard !press.isDragging else { return }
            startDragging(press: press, at: press.latestPoint, layout: currentGridLayout())
            return
        }

        guard !model.isSearching,
              model.visibleEntries.contains(where: { $0.id == entryID })
        else {
            activePress?.cancelled = true
            return
        }
        model.beginEditing()
        guard model.isEditing else {
            activePress?.cancelled = true
            return
        }
        window?.makeFirstResponder(nil)
        press.didEnterEditing = true
        press.holdWorkItem = nil
        activePress = press
    }

    private func handleLeftMouseDragged(
        _ event: NSEvent,
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout
    ) -> NSEvent? {
        guard var press = activePress else { return event }
        press.latestPoint = point

        if press.isDragging {
            activePress = press
            updateDrag(at: point, layout: layout, allowDwell: true)
            return nil
        }

        let movement = hypot(
            point.x - press.startPoint.x,
            point.y - press.startPoint.y
        )

        if press.startedInEditingMode {
            activePress = press
            if press.holdWorkItem == nil {
                startDragging(press: press, at: point, layout: layout)
            }
            return nil
        }

        if press.didEnterEditing {
            activePress = press
            if movement > 6 {
                startDragging(press: press, at: point, layout: layout)
            }
            return nil
        }

        if movement > 10 {
            press.holdWorkItem?.cancel()
            press.holdWorkItem = nil
            press.cancelled = true
        }
        activePress = press
        return event
    }

    private func handleLeftMouseUp(
        _ event: NSEvent,
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout
    ) -> NSEvent? {
        if swallowNextMouseUp {
            swallowNextMouseUp = false
            return nil
        }
        guard var press = activePress else { return event }
        activePress = nil
        press.holdWorkItem?.cancel()
        press.holdWorkItem = nil

        let movement = hypot(
            point.x - press.startPoint.x,
            point.y - press.startPoint.y
        )

        if press.isDragging {
            finishDragging(at: point, layout: layout)
            return nil
        }

        if press.startedInEditingMode {
            var entryToActivate: LauncherEntry?
            var entryToRename: LauncherEntry?
            if !press.cancelled, movement <= 8,
               let index = entryIndex(at: point, layout: layout),
               index == press.startIndex,
               let entry = model.entry(at: index),
               entry.id == press.entryID {
                if entry.isFolder,
                   press.startedOnFolderTitle,
                   isPointOverFolderTitle(at: point, index: index, layout: layout) {
                    entryToRename = entry
                } else {
                    entryToActivate = entry
                }
            }
            clearDragState()
            if let entryToRename {
                model.beginRenamingFolder(entryToRename.id)
            } else if let entryToActivate {
                activateEntry(entryToActivate)
            }
            return nil
        }

        if !press.cancelled, movement <= 8, press.startedOnFolderTitle,
           let index = entryIndex(at: point, layout: layout),
           index == press.startIndex,
           let entry = model.entry(at: index),
           entry.id == press.entryID,
           entry.isFolder,
           isPointOverFolderTitle(at: point, index: index, layout: layout) {
            clearDragState()
            model.beginRenamingFolder(entry.id)
            return nil
        }

        if press.cancelled || press.didEnterEditing {
            clearDragState()
        }
        if press.didEnterEditing {
            return nil
        }
        return event
    }

    private func startDragging(
        press: ActivePress,
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout
    ) {
        guard model.isEditing,
              !model.isSearching,
              let index = model.visibleEntries.firstIndex(where: { $0.id == press.entryID }),
              let entry = model.entry(at: index)
        else { return }
        interactiveDragBegin(entry: entry, at: point, layout: layout)
        activePress?.isDragging = true
    }

    private func interactiveDragBegin(
        entry: LauncherEntry,
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout
    ) {
        model.draggingEntryID = entry.id
        model.folderPreviewTargetID = nil
        cancelMergeDwell()
        interaction.begin(entry: entry, point: point, targetIndex: nil)
        updateDrag(at: point, layout: layout, allowDwell: true)
        startDragAutoScrollTimerIfNeeded()
    }

    private func updateDrag(
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout,
        allowDwell: Bool
    ) {
        guard let window else { return }
        guard let dragEntry = interaction.dragEntry else { return }
        if interaction.dragPoint != point {
            interaction.dragPoint = point
        }
        let inTabBarBand = model.showsTabBar
            && LauncherMetrics.tabBarBandRect(
                viewportWidth: window.frame.width,
                viewportHeight: window.frame.height
            ).contains(point)
        let tabTarget = inTabBarBand
            ? customTabDropTarget(for: dragEntry, at: point)
            : nil
        if model.tabDropTarget != tabTarget {
            model.tabDropTarget = tabTarget
        }
        if inTabBarBand {
            if interaction.targetIndex != nil {
                interaction.targetIndex = nil
            }
            cancelMergeDwell()
            return
        }
        let targetIndex = LauncherMetrics.dropIndex(
            at: point,
            itemCount: model.visibleEntries.count,
            layout: layout,
            scrollOffset: model.viewportScrollOffset
        )
        if interaction.targetIndex != targetIndex {
            interaction.targetIndex = targetIndex
        }
        updateMergeState(
            for: dragEntry,
            targetIndex: targetIndex,
            point: point,
            layout: layout,
            allowDwell: allowDwell
        )
    }

    private func customTabDropTarget(
        for entry: LauncherEntry,
        at point: CGPoint
    ) -> LauncherTab? {
        guard let window else { return nil }
        guard let app = entry.appItem,
              model.tabSettings.editingEnabled,
              model.showsCustomTab,
              model.tabs.last == .custom,
              model.showsTabBar,
              !model.isInCustomTab(app.id)
        else { return nil }
        let frames = LauncherTabBarMetrics.frames(
            titles: model.tabTitles,
            viewportWidth: window.frame.width,
            viewportHeight: window.frame.height
        )
        guard let customFrame = frames.last,
              customFrame.rect.contains(point)
        else { return nil }
        return .custom
    }

    private func updateMergeState(
        for dragEntry: LauncherEntry,
        targetIndex: Int?,
        point: CGPoint,
        layout: LauncherMetrics.GridLayout,
        allowDwell: Bool
    ) {
        guard dragEntry.appItem != nil,
              !model.isShowingFolder,
              model.activeTab != .custom,
              let targetIndex,
              let targetEntry = model.entry(at: targetIndex),
              let targetApp = targetEntry.appItem,
              targetEntry.id != dragEntry.id,
              let iconFrame = LauncherMetrics.frames(
                  for: targetIndex,
                  layout: layout,
                  scrollOffset: model.viewportScrollOffset
              )?.icon,
              iconFrame.contains(point)
        else {
            cancelMergeDwell()
            return
        }

        if interaction.folderPreview?.targetEntryID == targetEntry.id {
            return
        }
        if mergeHoverTargetID == targetEntry.id {
            if allowDwell { return }
            mergeDwellWorkItem?.cancel()
            mergeDwellWorkItem = nil
            mergeHoverTargetID = nil
            return
        }

        cancelMergeDwell()
        guard allowDwell else { return }
        mergeHoverTargetID = targetEntry.id
        let targetID = targetEntry.id
        let targetAppID = targetApp.id
        let sourceID = dragEntry.id
        let work = DispatchWorkItem { [weak self] in
            self?.mergeDwellFired(
                targetAppID: targetAppID,
                targetID: targetID,
                sourceID: sourceID
            )
        }
        mergeDwellWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func mergeDwellFired(
        targetAppID: String,
        targetID: String,
        sourceID: String
    ) {
        mergeDwellWorkItem = nil
        guard activePress?.isDragging == true,
              let dragEntry = interaction.dragEntry,
              dragEntry.id == sourceID,
              dragEntry.appItem != nil,
              !model.isShowingFolder,
              model.activeTab != .custom,
              let targetIndex = model.visibleEntries.firstIndex(where: { $0.id == targetID }),
              let targetEntry = model.entry(at: targetIndex),
              targetEntry.appItem?.id == targetAppID,
              mergeHoverTargetID == targetID,
              let iconFrame = LauncherMetrics.frames(
                  for: targetIndex,
                  layout: currentGridLayout(),
                  scrollOffset: model.viewportScrollOffset
              )?.icon,
              iconFrame.contains(interaction.dragPoint)
        else {
            if mergeHoverTargetID == targetID {
                mergeHoverTargetID = nil
            }
            return
        }

        let preview = FolderMergePreview(
            targetEntryID: targetID,
            appIDs: [targetAppID, sourceID]
        )
        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
            model.folderPreviewTargetID = targetID
            interaction.folderPreview = preview
        }
    }

    private func finishDragging(
        at point: CGPoint,
        layout: LauncherMetrics.GridLayout
    ) {
        guard let dragEntry = interaction.dragEntry else {
            clearDragState()
            return
        }
        updateDrag(at: point, layout: layout, allowDwell: false)
        if model.tabDropTarget == .custom, let app = dragEntry.appItem {
            model.addAppToCustomTab(app.id)
            clearDragState()
            return
        }
        let targetIndex = interaction.targetIndex
        let targetEntry = targetIndex.flatMap { model.entry(at: $0) }
        let sourceIsApp = dragEntry.appItem != nil
        var action: (() -> Void)?

        if let preview = interaction.folderPreview,
           let targetEntry,
           targetEntry.id == preview.targetEntryID,
           sourceIsApp,
           !model.isShowingFolder,
           model.activeTab != .custom,
           let targetIndex,
           let iconFrame = LauncherMetrics.frames(
               for: targetIndex,
               layout: layout,
               scrollOffset: model.viewportScrollOffset
           )?.icon,
           iconFrame.contains(point) {
            action = { [weak self] in
                self?.model.createFolder(
                    targetAppID: targetEntry.id,
                    draggedAppID: dragEntry.id
                )
            }
        } else if sourceIsApp,
                  !model.isShowingFolder,
                  model.activeTab != .custom,
                  let targetEntry,
                  targetEntry.isFolder,
                  let folder = targetEntry.folder,
                  let targetIndex,
                  let iconFrame = LauncherMetrics.frames(
                      for: targetIndex,
                      layout: layout,
                      scrollOffset: model.viewportScrollOffset
                  )?.icon,
                  iconFrame.contains(point) {
            action = { [weak self] in
                self?.model.addAppToFolder(
                    appID: dragEntry.id,
                    folderID: folder.id
                )
            }
        } else if let targetIndex {
            action = { [weak self] in
                self?.model.moveDraggedEntry(
                    id: dragEntry.id,
                    toVisualIndex: targetIndex
                )
            }
        }

        if let action {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                action()
            }
        }
        clearDragState()
    }

    private func activateEntry(_ entry: LauncherEntry) {
        switch entry {
        case .app(let item):
            model.launch(item)
        case .folder(let folder):
            model.openFolder(folder.id)
        }
    }

    private func clearDragState() {
        cancelMergeDwell()
        stopDragAutoScrollTimer()
        interaction.reset()
        model.draggingEntryID = nil
        model.folderPreviewTargetID = nil
        model.tabDropTarget = nil
    }

    private func cancelPointerInteraction() {
        activePress?.holdWorkItem?.cancel()
        activePress = nil
        cancelMergeDwell()
        stopDragAutoScrollTimer()
        interaction.reset()
        model.draggingEntryID = nil
        model.folderPreviewTargetID = nil
        model.tabDropTarget = nil
    }

    private func cancelMergeDwell() {
        mergeDwellWorkItem?.cancel()
        mergeDwellWorkItem = nil
        mergeHoverTargetID = nil
        if interaction.folderPreview != nil || model.folderPreviewTargetID != nil {
            withAnimation(.easeOut(duration: 0.12)) {
                interaction.folderPreview = nil
                model.folderPreviewTargetID = nil
            }
        }
    }

    private func startDragAutoScrollTimerIfNeeded() {
        stopDragAutoScrollTimer()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.dragAutoScrollTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        dragAutoScrollTimer = timer
    }

    private func stopDragAutoScrollTimer() {
        dragAutoScrollTimer?.invalidate()
        dragAutoScrollTimer = nil
        resetDragPageEdge()
    }

    private func dragAutoScrollTick() {
        guard interaction.dragEntry != nil,
              activePress?.isDragging == true,
              model.tabDropTarget == nil
        else {
            if interaction.dragEntry == nil
                || activePress?.isDragging != true {
                stopDragAutoScrollTimer()
            }
            return
        }
        guard let window else { return }
        if model.isPaginating {
            handleDragPageEdge(at: interaction.dragPoint)
            return
        }
        let point = interaction.dragPoint
        if model.showsTabBar,
           LauncherMetrics.tabBarBandRect(
               viewportWidth: window.frame.width,
               viewportHeight: window.frame.height
           ).contains(point) {
            return
        }
        let margin: CGFloat = 90
        let step: CGFloat = 16
        let height = window.frame.height
        var direction: CGFloat = 0
        if point.y < margin {
            direction = -1
        } else if point.y > height - margin {
            direction = 1
        }
        guard direction != 0 else { return }
        let target = max(0, model.viewportScrollOffset + direction * step)
        scrollDriver.scroll(to: target)
        updateDrag(at: point, layout: currentGridLayout(), allowDwell: true)
    }

    /// While editing and dragging in pagination mode, holding the pointer near
    /// the left/right edge turns to the previous/next page. The short dwell
    /// prevents an icon that starts near an edge from flipping a page by
    /// accident. Each edge entry turns one page; leave the edge and return to
    /// turn another page.
    private func handleDragPageEdge(at point: CGPoint) {
        guard model.isPaginating,
              model.isEditing,
              activePress?.isDragging == true
        else {
            resetDragPageEdge()
            return
        }

        guard let window else { return }
        let height = window.frame.height
        let gridBottom = model.showsTabBar
            ? LauncherMetrics.tabBarTop(viewportHeight: height)
            : height
        guard point.y >= LauncherMetrics.gridTopInset,
              point.y <= gridBottom
        else {
            resetDragPageEdge()
            return
        }

        let margin: CGFloat = 90
        let direction: Int
        if point.x <= margin {
            direction = -1
        } else if point.x >= window.frame.width - margin {
            direction = 1
        } else {
            resetDragPageEdge()
            return
        }

        let now = CACurrentMediaTime()
        if dragPageEdgeDirection != direction {
            dragPageEdgeDirection = direction
            dragPageEdgeArmedAt = now
            dragPageEdgeConsumed = false
            return
        }
        guard !dragPageEdgeConsumed else { return }
        guard now - dragPageEdgeArmedAt >= 0.28 else { return }
        dragPageEdgeArmedAt = now

        let target = model.currentPage + direction
        guard target >= 0, target < model.pageCount else {
            dragPageEdgeConsumed = true
            return
        }

        resetPageTransition()
        cancelMergeDwell()
        if direction > 0 {
            model.nextPage()
        } else {
            model.previousPage()
        }
        dragPageEdgeConsumed = true
        updateDrag(at: point, layout: currentGridLayout(), allowDwell: true)
    }

    private func resetDragPageEdge() {
        dragPageEdgeDirection = 0
        dragPageEdgeArmedAt = 0
        dragPageEdgeConsumed = false
    }

    private func isLauncherBackground(at point: CGPoint) -> Bool {
        guard let window else { return false }
        let size = window.frame.size
        if !model.isShowingFolder,
           LauncherMetrics.searchBarRect(viewportWidth: size.width).contains(point) {
            return false
        }

        // The header outside the search field and the whole footer band are
        // blank for settings even while scrolled content passes underneath.
        if point.y < LauncherMetrics.gridTopInset {
            return true
        }
        if model.showsTabBar,
           LauncherMetrics.tabBarBandRect(
               viewportWidth: size.width,
               viewportHeight: size.height
           ).contains(point) {
            return false
        }
        if model.isPaginating {
            // Pages already end at the tab bar; only the footer band remains
            // blank for the settings gesture.
            if point.y > size.height
                - LauncherMetrics.footerBottomPadding
                - LauncherMetrics.footerHeight {
                return true
            }
        } else if point.y > size.height - LauncherMetrics.gridBottomClearance {
            return true
        }

        let layout = LauncherMetrics.layout(
            viewportWidth: size.width,
            iconSize: CGFloat(settings.iconSize)
        )
        return LauncherMetrics.itemIndex(
            at: point,
            itemCount: model.visibleEntries.count,
            layout: layout,
            scrollOffset: model.viewportScrollOffset
        ) == nil
    }

    private func startGestureMonitor() {
        TouchGestureMonitor.shared.start { [weak self] phase in
            self?.handleGesturePhase(phase)
        }
    }

    private func handleGesturePhase(_ phase: TouchPinchPhase) {
        switch phase {
        case .changed(let pinch):
            handleGestureChanged(pinch)
        case .ended(let pinch):
            handleGestureEnded(pinch)
        }
    }

    private func handleGestureChanged(_ pinch: CGFloat) {
        if gestureMode == nil {
            guard !ignoresCurrentGesture else { return }
            guard settings.fourFingerGestureEnabled else { return }

            let currentWindow = window
            let action = LauncherPresentationPolicy.action(
                isVisible: currentWindow?.isVisible ?? false,
                isOnActiveSpace: currentWindow?.isOnActiveSpace ?? false,
                isTransitioning: isHiding || isLaunching
            )
            switch action {
            case .ignore:
                ignoresCurrentGesture = true
                return
            case .hide:
                guard pinch <= -0.015 else { return }
                beginGestureClosing()
            case .show:
                guard pinch >= 0.015 else { return }
                beginGestureOpening()
            }
        }

        switch gestureMode {
        case .opening:
            updateGestureOpening(progress: pinch)
        case .closing:
            updateGestureClosing(progress: -pinch)
        case .none:
            break
        }
    }

    private func handleGestureEnded(_ pinch: CGFloat) {
        ignoresCurrentGesture = false
        guard let mode = gestureMode else { return }
        switch mode {
        case .opening:
            endGestureOpening(completed: pinch >= 0.4)
        case .closing:
            endGestureClosing(completed: pinch <= -0.4)
        }
    }

    private func beginGestureOpening() {
        guard !isHiding, !isLaunching, gestureMode == nil else { return }
        guard let screen = screenUnderMouse() else { return }
        spaceDebugLog("gesture-open source=gesture before=\(windowSpaceSummary())")
        if isPreparingToShow {
            cancelPendingShow()
        }
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != getpid() {
            previousApp = frontmost
        }
        gestureMode = .opening
        gestureProgress = 0
        gestureLatched = false
        gesturePresentationReady = false
        pendingGestureOpen = false

        model.prepareForShow()
        let window = replaceLauncherWindow(for: screen, reason: "gesture")
        window.ignoresMouseEvents = true
        window.setFrame(screen.frame, display: true)
        window.alphaValue = 0
        prepareWallpaper(for: screen, requestPermission: false) { [weak self] in
            self?.finishGestureOpeningPreparation()
        }
    }

    private func finishGestureOpeningPreparation() {
        guard let window else { return }
        if gestureMode == .opening {
            gesturePresentationReady = true
            window.orderFrontRegardless()
            window.contentView?.layoutSubtreeIfNeeded()
            let alpha = gestureLatched ? 1 : gestureProgress
            window.alphaValue = alpha
            model.presentationProgress = alpha
            spaceDebugLog("gesture-preview shown \(windowSpaceSummary())")
        } else if pendingGestureOpen {
            pendingGestureOpen = false
            gesturePresentationReady = true
            presentOpenedGestureLauncher()
        }
    }

    private func presentOpenedGestureLauncher() {
        guard let window else { return }
        gestureProgress = 1
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.ignoresMouseEvents = false
        withAnimation(.easeOut(duration: 0.22)) {
            model.presentationProgress = 1
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }
        model.focus.focusSearchField()
        spaceDebugLog("gesture-presented current=[\(windowSpaceSummary())]")
    }

    private func cancelPendingGesturePresentation() {
        guard pendingGestureOpen else { return }
        guard let window else {
            pendingGestureOpen = false
            gesturePresentationReady = false
            presentationRequestID = UUID()
            model.resetAfterHide()
            return
        }
        pendingGestureOpen = false
        gesturePresentationReady = false
        presentationRequestID = UUID()
        window.alphaValue = 0
        model.presentationProgress = 0
        model.resetAfterHide()
    }

    private func beginGestureClosing() {
        guard !isHiding, !isLaunching, gestureMode == nil else { return }
        guard let window else { return }
        gestureMode = .closing
        gestureProgress = 0
        gestureLatched = false
        window.ignoresMouseEvents = true
    }

    private func updateGestureOpening(progress: CGFloat) {
        guard gestureMode == .opening, let window else { return }
        let clamped = max(0, min(1, progress))

        if clamped >= 1 {
            gestureProgress = 1
            gestureLatched = true
            window.alphaValue = 1
            model.presentationProgress = 1
            return
        }
        guard !gestureLatched else { return }

        gestureProgress = clamped
        window.alphaValue = clamped
        model.presentationProgress = clamped
    }

    private func updateGestureClosing(progress: CGFloat) {
        guard gestureMode == .closing, let window else { return }
        let clamped = max(0, min(1, progress))

        if clamped >= 1 {
            gestureProgress = 1
            gestureLatched = true
            window.alphaValue = 0
            model.presentationProgress = 0
            return
        }
        guard !gestureLatched else { return }

        gestureProgress = clamped
        window.alphaValue = 1 - clamped
        model.presentationProgress = 1 - clamped
    }

    private func endGestureOpening(completed: Bool) {
        guard gestureMode == .opening, let window else { return }
        let shouldOpen = completed || gestureLatched
        gestureMode = nil
        gestureLatched = false

        if !gesturePresentationReady {
            // The gesture finished before the pre-presentation wallpaper
            // capture completed. Present as soon as the capture finishes.
            if shouldOpen {
                pendingGestureOpen = true
                gestureProgress = 1
            } else {
                pendingGestureOpen = false
                gestureProgress = 0
                window.alphaValue = 0
                model.presentationProgress = 0
                model.resetAfterHide()
                presentationRequestID = UUID()
            }
            return
        }

        if shouldOpen {
            presentOpenedGestureLauncher()
        } else {
            gestureProgress = 0
            hide(restorePrevious: false, source: "gesture-cancel")
        }
        gesturePresentationReady = false
    }

    private func endGestureClosing(completed: Bool) {
        guard gestureMode == .closing, let window else { return }
        let shouldClose = completed || gestureLatched
        gestureMode = nil
        gestureLatched = false
        gestureProgress = 0

        if shouldClose {
            hide(restorePrevious: true, source: "gesture-close")
        } else {
            window.ignoresMouseEvents = false
            withAnimation(.easeOut(duration: 0.22)) {
                model.presentationProgress = 1
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        }
    }

    private func cancelGesturePreview() {
        guard let mode = gestureMode else {
            cancelPendingGesturePresentation()
            return
        }
        guard let window else { return }
        gestureMode = nil
        gestureLatched = false
        gestureProgress = 0
        let wasReady = gesturePresentationReady
        gesturePresentationReady = false
        pendingGestureOpen = false
        if !wasReady {
            presentationRequestID = UUID()
        }

        switch mode {
        case .opening:
            if wasReady {
                hide(restorePrevious: false, source: "gesture-interrupt")
            } else {
                window.alphaValue = 0
                model.presentationProgress = 0
                model.resetAfterHide()
            }
        case .closing:
            window.ignoresMouseEvents = false
            withAnimation(.easeOut(duration: 0.22)) {
                model.presentationProgress = 1
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        }
    }

    private func showInfoInFinder(for item: AppItem) {
        hide(restorePrevious: false, source: "show-info")

        let selector = Selector(("_activateFinderShowingInfoForURLs:"))
        let workspace = NSWorkspace.shared
        if workspace.responds(to: selector) {
            workspace.perform(selector, with: [item.url])
        } else {
            NSLog("LightPad: Finder info selector unavailable, revealing in Finder")
            workspace.activateFileViewerSelecting([item.url])
        }
    }

    private func showQuickLook(for item: AppItem) {
        quickLookItem = AppPreviewItem(url: item.url)
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let raisedLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)
        panel.level = raisedLevel
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
        panel.level = raisedLevel
    }

    private func dismissQuickLook() {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared()
        else {
            quickLookItem = nil
            return
        }
        if panel.isVisible {
            panel.orderOut(nil)
        }
        panel.dataSource = nil
        panel.delegate = nil
        quickLookItem = nil
    }

    private func share(_ item: AppItem) {
        guard let window, let contentView = window.contentView else { return }
        sharingPicker?.close()
        let screenPoint = NSEvent.mouseLocation
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let viewPoint = contentView.convert(windowPoint, from: nil)
        let picker = NSSharingServicePicker(items: [item.url])
        sharingPicker = picker
        picker.show(
            relativeTo: NSRect(x: viewPoint.x, y: viewPoint.y, width: 1, height: 1),
            of: contentView,
            preferredEdge: .minY
        )
    }

    private func dismissSharingPicker() {
        sharingPicker?.close()
        sharingPicker = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel) -> Int {
        quickLookItem == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel, previewItemAt index: Int) -> QLPreviewItem {
        quickLookItem ?? AppPreviewItem(url: URL(fileURLWithPath: "/"))
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object is QLPreviewPanel else { return }
        quickLookItem = nil
        if NSApp.isActive,
           let window,
           window.isVisible,
           !isHiding,
           !isLaunching,
           !isGestureActive {
            window.makeKeyAndOrderFront(nil)
            model.focus.focusSearchField()
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if !modifiers.isEmpty { return false }

        if let editor = model.focus.searchField?.currentEditor() as? NSTextView,
           editor.hasMarkedText() {
            return false
        }

        // Let the rename field editor handle Return, Escape, caret movement
        // and IME composition itself.
        if let renameField = model.focus.renameField,
           renameField.currentEditor() != nil {
            return false
        }

        switch event.keyCode {
        case 53: // Escape
            if event.isARepeat { return true }
            if model.isShowingFolder {
                endInteractiveState()
                model.closeFolder()
                model.focus.focusSearchField()
                return true
            }
            if model.isEditing {
                endInteractiveState()
                model.focus.focusSearchField()
                return true
            }
            if model.isRenamingFolder {
                endInteractiveState()
                return true
            }
            hide(restorePrevious: true, source: "escape")
            return true
        case 36, 76: // Return, keypad Enter
            if model.selectionIndex != nil {
                model.launchSelected()
            }
            return true
        case 126: // Up
            model.moveSelection(dx: 0, dy: -1)
            return true
        case 125: // Down
            model.moveSelection(dx: 0, dy: 1)
            return true
        case 123: // Left
            model.moveSelection(dx: -1, dy: 0)
            return true
        case 124: // Right
            model.moveSelection(dx: 1, dy: 0)
            return true
        case 48: // Tab
            model.moveSelection(dx: 1, dy: 0)
            return true
        case 115: // Home
            model.selectFirst()
            return true
        case 119: // End
            model.selectLast()
            return true
        case 116: // Page Up
            model.moveSelectionByPage(-1)
            return true
        case 121: // Page Down
            model.moveSelectionByPage(1)
            return true
        default:
            return false
        }
    }

    private func show(source: String) {
        let action = launcherPresentationAction
        spaceDebugLog("show-request source=\(source) action=\(action) before=\(windowSpaceSummary())")
        guard action == .show else { return }
        cancelPendingGesturePresentation()

        guard let screen = screenUnderMouse() else { return }
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != getpid() {
            previousApp = frontmost
        }
        isPreparingToShow = true
        model.prepareForShow()
        let window = replaceLauncherWindow(for: screen, reason: "show:\(source)")
        window.setFrame(screen.frame, display: true)
        window.alphaValue = 0
        window.ignoresMouseEvents = true

        // Capture while the launcher window is still hidden. The wallpaper
        // window is not rendered behind our full-screen launcher.
        prepareWallpaper(for: screen, requestPermission: true) { [weak self] in
            self?.presentPreparedLauncher(screen: screen)
        }
    }

    private func presentPreparedLauncher(screen: NSScreen) {
        guard isPreparingToShow,
              !isHiding,
              !isLaunching,
              !isGestureActive,
              let window
        else {
            isPreparingToShow = false
            return
        }
        isPreparingToShow = false
        window.setFrame(screen.frame, display: true)
        window.alphaValue = 0
        window.ignoresMouseEvents = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKey()
        window.contentView?.layoutSubtreeIfNeeded()
        spaceDebugLog("presented current=[\(windowSpaceSummary())]")

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.42
            context.timingFunction = CAMediaTimingFunction(
                controlPoints: 0.22, 1.0, 0.36, 1.0
            )
            window.animator().alphaValue = 1
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isVisible == true, !self.isHiding else { return }
            withAnimation(.easeOut(duration: 0.44)) {
                self.model.presentationProgress = 1
            }
        }

        model.focus.focusSearchField()
    }

    private func cancelPendingShow() {
        guard isPreparingToShow else { return }
        isPreparingToShow = false
        presentationRequestID = UUID()
        guard let window else {
            model.resetAfterHide()
            return
        }
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        model.resetAfterHide()
    }

    /// Captures the wallpaper before presentation, but never lets a slow
    /// screen capture block the launcher. If the capture misses the window it
    /// continues in the background and can still warm the next presentation.
    private func prepareWallpaper(
        for screen: NSScreen,
        requestPermission: Bool,
        timeout: TimeInterval = 0.35,
        completion: @escaping () -> Void
    ) {
        final class CompletionState {
            var finished = false
        }
        let requestID = UUID()
        presentationRequestID = requestID
        let state = CompletionState()
        let finish = { [weak self] in
            guard let self,
                  self.presentationRequestID == requestID,
                  !state.finished
            else { return }
            state.finished = true
            completion()
        }
        wallpaperModel.prepareForPresentation(
            for: screen,
            requestPermission: requestPermission,
            blurStrength: settings.backgroundBlur
        ) {
            DispatchQueue.main.async(execute: finish)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: finish)
    }

    private func hide(restorePrevious: Bool, source: String) {
        spaceDebugLog(
            "hide-request source=\(source) restorePrevious=\(restorePrevious) before=\(windowSpaceSummary())"
        )
        guard let window,
              window.isVisible,
              !isHiding,
              !isLaunching,
              !isGestureActive
        else { return }
        endInteractiveState()
        resetPageTransition()
        isHiding = true
        let session = UUID()
        hideSession = session
        hideFallbackWorkItem?.cancel()
        let fallback = DispatchWorkItem { [weak self] in
            guard let self,
                  self.isHiding,
                  self.hideSession == session
            else { return }
            self.finishHiding(restorePrevious: restorePrevious, source: source)
        }
        hideFallbackWorkItem = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: fallback)
        window.ignoresMouseEvents = true
        dismissQuickLook()
        dismissSharingPicker()

        withAnimation(.easeInOut(duration: 0.32)) {
            model.presentationProgress = 0
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.32
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                self?.finishHiding(restorePrevious: restorePrevious, source: source)
            }
        })
    }

    private func finishHiding(restorePrevious: Bool, source: String) {
        hideFallbackWorkItem?.cancel()
        hideFallbackWorkItem = nil
        guard isHiding else { return }
        guard let window else {
            isHiding = false
            model.resetAfterHide()
            return
        }
        window.orderOut(nil)
        scrollInertia.reset()
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        isHiding = false
        model.resetAfterHide()

        // Do not use NSApp.hide(nil) for focus restoration. Earlier releases
        // found that unhiding the launcher after NSApp.hide could leave its
        // window unable to appear on other Spaces. Each presentation now uses
        // a fresh window, but keeping application visibility untouched avoids
        // that system-level transition entirely.
        var restoredPreviousApp = false
        if restorePrevious,
           let previousApp,
           !previousApp.isTerminated,
           previousApp.processIdentifier != getpid() {
            previousApp.activate(options: [])
            restoredPreviousApp = true
        }
        spaceDebugLog(
            "hidden source=\(source) restorePrevious=\(restorePrevious) restoredPreviousApp=\(restoredPreviousApp) after=\(windowSpaceSummary())"
        )
    }

    private func toggleLauncher(source: String) {
        let action = launcherPresentationAction
        spaceDebugLog("toggle source=\(source) action=\(action) before=\(windowSpaceSummary())")
        switch action {
        case .ignore:
            return
        case .hide:
            hide(restorePrevious: true, source: source)
        case .show:
            show(source: source)
        }
    }

    @objc private func toggle() {
        toggleLauncher(source: "toggle")
    }

    private func launch(_ item: AppItem) {
        guard let window, !isHiding, !isLaunching, !isGestureActive else { return }

        endInteractiveState()
        isLaunching = true
        isLaunchFading = false
        launchSession = UUID()
        let session = launchSession
        launchStartedAt = Date()
        launchTargetApp = nil
        launchTargetActiveAt = nil
        window.ignoresMouseEvents = true
        if launchDebug {
            NSLog("LightPad launch debug: starting \(item.url.path)")
        }
        model.launchingItemID = item.id

        if let iconRect = iconRect(for: item) {
            beginLaunchOverlay(icon: item.icon, from: iconRect)
        }

        // Keep the launcher on screen while the icon pulses. It only fades
        // once the target app actually has a window on screen (or after the
        // fallback for apps that never expose a standard window).
        startLaunchWatcher(for: item, session: session)

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: item.url, configuration: configuration) { [weak self] app, error in
            guard let self else { return }
            DispatchQueue.main.async {
                guard session == self.launchSession, self.isLaunching else { return }
                if let error {
                    NSLog("LightPad: failed to open \(item.url.path): \(error.localizedDescription)")
                    self.finishLaunch(success: false, session: session)
                } else {
                    self.launchTargetApp = app
                }
            }
        }
    }

    private func startLaunchWatcher(for item: AppItem, session: UUID) {
        launchWindowTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.checkLaunchProgress(for: item, session: session)
        }
        RunLoop.main.add(timer, forMode: .common)
        launchWindowTimer = timer
    }

    private func checkLaunchProgress(for item: AppItem, session: UUID) {
        guard isLaunching, !isLaunchFading, session == launchSession else {
            launchWindowTimer?.invalidate()
            launchWindowTimer = nil
            return
        }

        if targetWindowVisible(for: item) {
            // Give the clicked icon a moment to enlarge before fading, even
            // when the app was already running and its window is already up.
            if let startedAt = launchStartedAt,
               Date().timeIntervalSince(startedAt) < 0.28 {
                return
            }
            if launchDebug {
                NSLog("LightPad launch debug: target window visible")
            }
            finishLaunch(success: true, session: session)
            return
        }

        let pids = targetProcessIDs(for: item)
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           pids.contains(frontmost.processIdentifier) {
            if launchTargetActiveAt == nil {
                launchTargetActiveAt = Date()
            }
            // Some apps (menu-bar utilities, helpers) never expose a standard
            // window. Once they have been frontmost for a moment, fade rather
            // than keeping the launcher up until the timeout.
            if let activeAt = launchTargetActiveAt,
               Date().timeIntervalSince(activeAt) > 1.5 {
                if launchDebug {
                    NSLog("LightPad launch debug: target frontmost fallback")
                }
                finishLaunch(success: true, session: session)
                return
            }
        } else {
            launchTargetActiveAt = nil
        }

        if let startedAt = launchStartedAt,
           Date().timeIntervalSince(startedAt) > 6.0 {
            if launchDebug {
                NSLog("LightPad launch debug: timeout fallback")
            }
            finishLaunch(success: true, session: session)
        }
    }

    private func targetProcessIDs(for item: AppItem) -> Set<pid_t> {
        var pids = Set<pid_t>()
        if let app = launchTargetApp, !app.isTerminated {
            pids.insert(app.processIdentifier)
        }
        if let bundleIdentifier = item.bundleIdentifier {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier) {
                pids.insert(app.processIdentifier)
            }
        } else {
            let targetURL = item.url.standardizedFileURL
            for app in NSWorkspace.shared.runningApplications {
                if app.bundleURL?.standardizedFileURL == targetURL {
                    pids.insert(app.processIdentifier)
                }
            }
        }
        pids.remove(getpid())
        return pids
    }

    private func targetWindowVisible(for item: AppItem) -> Bool {
        let pids = targetProcessIDs(for: item)
        guard !pids.isEmpty,
              let windows = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID
              ) as? [[String: Any]]
        else { return false }

        for info in windows {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pids.contains(ownerPID)
            else { continue }
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else { continue }
            if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
               alpha <= 0.01 {
                continue
            }
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  width >= 180,
                  height >= 120
            else { continue }
            return true
        }
        return false
    }

    private func finishLaunch(success: Bool, session: UUID) {
        guard isLaunching, session == launchSession, !isLaunchFading else { return }
        launchWindowTimer?.invalidate()
        launchWindowTimer = nil
        launchStartedAt = nil
        launchTargetActiveAt = nil
        guard let window else {
            isLaunching = false
            launchSession = UUID()
            return
        }

        if !success {
            if launchDebug {
                NSLog("LightPad launch debug: failed")
            }
            launchTargetApp = nil
            window.ignoresMouseEvents = false
            isLaunching = false
            launchSession = UUID()
            fadeOutLaunchOverlay()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            model.focus.focusSearchField()
            return
        }

        isLaunchFading = true
        if launchDebug {
            NSLog("LightPad launch debug: fading launcher")
        }
        spaceDebugLog("launch-hide source=launch-fade before=\(windowSpaceSummary())")
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.36
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = 0
            if let overlay = self.launchOverlayWindow {
                overlay.animator().alphaValue = 0
            }
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self, session == self.launchSession else { return }
                guard let window = self.window else {
                    self.isLaunching = false
                    self.isLaunchFading = false
                    self.launchSession = UUID()
                    self.model.resetAfterHide()
                    return
                }
                self.launchOverlayWindow?.orderOut(nil)
                self.launchOverlayWindow = nil
                self.launchOverlayImageView = nil
                window.orderOut(nil)
                self.scrollInertia.reset()
                window.alphaValue = 1
                window.ignoresMouseEvents = false
                self.isLaunching = false
                self.isLaunchFading = false
                self.isHiding = false
                self.launchTargetApp = nil
                self.launchSession = UUID()
                self.model.resetAfterHide()
                self.spaceDebugLog(
                    "launch-hidden source=launch-fade after=\(self.windowSpaceSummary())"
                )
            }
        })
    }

    private func fadeOutLaunchOverlay() {
        guard let overlay = launchOverlayWindow else {
            launchOverlayImageView = nil
            model.launchingItemID = nil
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            overlay.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                overlay.orderOut(nil)
                if self?.launchOverlayWindow === overlay {
                    self?.launchOverlayWindow = nil
                    self?.launchOverlayImageView = nil
                }
                self?.model.launchingItemID = nil
            }
        })
    }

    private func iconRect(for item: AppItem) -> CGRect? {
        guard let window else { return nil }
        guard let index = model.visibleEntries.firstIndex(where: {
            $0.appItem?.id == item.id
        }) else { return nil }
        let viewport = window.frame.size
        let iconSize = CGFloat(settings.iconSize)
        let layout = LauncherMetrics.layout(
            viewportWidth: viewport.width,
            iconSize: iconSize
        )
        guard let frames = LauncherMetrics.frames(
            for: index,
            layout: layout,
            scrollOffset: model.viewportScrollOffset
        ) else { return nil }

        return LauncherMetrics.launchIconRect(
            icon: frames.icon,
            iconSize: iconSize,
            isSelected: model.selectionIndex == index
        )
    }

    private func beginLaunchOverlay(icon: NSImage, from sourceRect: CGRect) {
        guard let window else { return }
        launchOverlayWindow?.orderOut(nil)
        launchOverlayWindow = nil
        launchOverlayImageView = nil

        let frame = window.frame
        let overlay = LaunchTransitionWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.ignoresMouseEvents = true
        overlay.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        overlay.collectionBehavior = LauncherPresentationPolicy.windowCollectionBehavior
        overlay.animationBehavior = .none
        overlay.isReleasedWhenClosed = false
        overlay.hidesOnDeactivate = false

        let container = FlippedOverlayView(frame: CGRect(origin: .zero, size: frame.size))
        overlay.contentView = container

        let imageView = NSImageView(frame: sourceRect)
        imageView.image = icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        if let layer = imageView.layer {
            layer.shadowColor = NSColor.white.cgColor
            layer.shadowOpacity = 0.35
            layer.shadowRadius = 14
            layer.shadowOffset = .zero

            // Brightness/opacity pulse while the system brings the app window
            // forward. The icon stays in place and only grows slightly.
            let glow = CABasicAnimation(keyPath: "shadowOpacity")
            glow.fromValue = 0.20
            glow.toValue = 0.75
            glow.duration = 0.22
            glow.autoreverses = true
            glow.repeatCount = .infinity
            glow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(glow, forKey: "lightpad.launchGlow")

            let flicker = CABasicAnimation(keyPath: "opacity")
            flicker.fromValue = 1.0
            flicker.toValue = 0.72
            flicker.duration = 0.16
            flicker.autoreverses = true
            flicker.repeatCount = .infinity
            flicker.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(flicker, forKey: "lightpad.launchFlicker")
        }
        container.addSubview(imageView)
        imageView.frame = sourceRect
        container.layoutSubtreeIfNeeded()

        overlay.orderFrontRegardless()
        launchOverlayWindow = overlay
        launchOverlayImageView = imageView

        let targetRect = LauncherMetrics.launchOverlayRect(from: sourceRect)
        let targetSide = targetRect.width
        imageView.frame = targetRect
        if let layer = imageView.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: sourceRect.midX, y: sourceRect.midY)
            CATransaction.commit()

            // Do not animate `NSView.frame` here. For a layer-backed
            // NSImageView inside a flipped container, AppKit starts that
            // animation from vertically mirrored coordinates for its first
            // presentation frames, making the icon jump across the grid.
            // Keeping the frame fixed and animating only its layer scale
            // grows the icon around its own center from the first frame.
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = sourceRect.width / targetSide
            grow.toValue = 1.0
            grow.duration = 0.22
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(grow, forKey: "lightpad.launchGrow")
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            guard let statusItem, let statusMenu else { return }
            loginItemMenuItem?.state = FileManager.default.fileExists(atPath: loginAgentURL.path) ? .on : .off
            statusItem.menu = statusMenu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            toggleLauncher(source: "status-item")
        }
    }

    @objc private func openFromMenu() {
        DispatchQueue.main.async { [weak self] in
            self?.show(source: "menu")
        }
    }

    @objc private func openSettingsFromMenu() {
        DispatchQueue.main.async { [weak self] in
            self?.showSettingsWindow()
        }
    }

    @objc private func rescanFromMenu() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.model.scanIfNeeded(force: true)
            self.show(source: "rescan-menu")
        }
    }

    @objc private func revealAppFromMenu() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    @objc private func showAboutPanel() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.8.29"
        let credits = NSAttributedString(
            string: "轻量的 macOS 启动台\n全局快捷键 \(settings.hotKey.display)",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "轻启",
            .applicationVersion: version,
            .version: version,
            .credits: credits
        ])
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private var loginAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(loginAgentLabel).plist")
    }

    @objc private func toggleLoginItem() {
        DispatchQueue.main.async { [weak self] in
            self?.performToggleLoginItem()
        }
    }

    private func performToggleLoginItem() {
        let fileManager = FileManager.default
        let url = loginAgentURL
        do {
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
                loginItemMenuItem?.state = .off
                return
            }

            if !isInsideApplicationsFolder() {
                let alert = NSAlert()
                alert.messageText = "建议先把“轻启”移到“应用程序”文件夹"
                alert.informativeText = "登录时启动会记住应用当前所在位置；移动应用后，需要重新开关一次此选项。"
                alert.addButton(withTitle: "仍要启用")
                alert.addButton(withTitle: "取消")
                NSApp.activate(ignoringOtherApps: true)
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }

            let executableURL = Bundle.main.executableURL
                ?? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/LightPad")
            let plist: [String: Any] = [
                "Label": loginAgentLabel,
                "ProgramArguments": [executableURL.path, "--background"],
                "RunAtLoad": true,
                "ProcessType": "Interactive",
                "LimitLoadToSessionType": "Aqua"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            loginItemMenuItem?.state = .on
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "无法修改登录项"
            alert.runModal()
        }
    }

    private func isInsideApplicationsFolder() -> Bool {
        let path = Bundle.main.bundleURL.standardizedFileURL.path
        let userApplications = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApplications + "/")
    }

    private func screenUnderMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func registerInitialHotKey() {
        let candidates = [settings.hotKey] + HotKeyConfig.fallbackHotKeys.filter { $0 != settings.hotKey }
        for candidate in candidates {
            if hotKeyManager.register(config: candidate, onTrigger: { [weak self] in
                self?.toggleLauncher(source: "hotkey")
            }) {
                if candidate != settings.hotKey {
                    settings.setHotKey(candidate)
                    NSLog("LightPad: stored hotkey was occupied, using \(candidate.display)")
                }
                return
            }
        }
        NSLog("LightPad: no global hotkey could be registered")
    }

    private func applyHotKeyFromSettings(_ config: HotKeyConfig) -> String? {
        guard config.isValid else {
            return "请使用包含 ⌃、⌥ 或 ⌘ 的快捷键（F1–F20 可单独使用）。"
        }

        let previous = settings.hotKey
        if hotKeyManager.register(config: config, onTrigger: { [weak self] in
            self?.toggleLauncher(source: "hotkey")
        }) {
            settings.setHotKey(config)
            updateHotKeyPresentation()
            return nil
        }

        _ = hotKeyManager.register(config: previous, onTrigger: { [weak self] in
            self?.toggleLauncher(source: "hotkey")
        })
        return "注册失败：这个快捷键可能已被系统或其他应用占用，请换一个。"
    }

    private func updateHotKeyPresentation() {
        openMenuItem?.title = "打开启动台（\(settings.hotKey.display)）"
        statusItem?.button?.toolTip = "轻启 · 左键打开/收起 · 右键菜单 · \(settings.hotKey.display)"
    }

    private func showSettingsWindow() {
        guard !isLaunching else { return }
        endInteractiveState()
        cancelPendingGesturePresentation()
        if isPreparingToShow {
            cancelPendingShow()
        }
        if isGestureActive {
            cancelGesturePreview()
        }
        if let window, window.isVisible, !isHiding {
            hide(restorePrevious: false, source: "settings")
        }
        if settingsWindow == nil {
            createSettingsWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.makeFirstResponder(nil)
    }

    private func createSettingsWindow() {
        let rootView = SettingsView(
            settings: settings,
            wallpaper: wallpaperModel,
            model: model,
            onApplyHotKey: { [weak self] config in
                self?.applyHotKeyFromSettings(config) ?? "无法应用快捷键。"
            },
            onResetHotKey: { [weak self] in
                self?.applyHotKeyFromSettings(.defaultHotKey) ?? "无法应用快捷键。"
            },
            onRestartApp: { [weak self] in
                self?.restartApplication()
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 340),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "轻启设置"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentView = hostingView

        hostingView.layoutSubtreeIfNeeded()
        let fittingSize = hostingView.fittingSize
        if fittingSize.width > 0, fittingSize.height > 0 {
            window.setContentSize(
                NSSize(width: max(500, fittingSize.width), height: max(300, fittingSize.height))
            )
        }
        window.center()
        settingsWindow = window
    }

    private func restartApplication() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL,
            configuration: configuration
        ) { _, error in
            guard error == nil else { return }
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

}

private final class LaunchTransitionWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class FlippedOverlayView: NSView {
    override var isFlipped: Bool { true }
}

private final class AppPreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    let previewItemTitle: String?

    init(url: URL) {
        previewItemURL = url
        previewItemTitle = FileManager.default.displayName(atPath: url.path)
        super.init()
    }
}

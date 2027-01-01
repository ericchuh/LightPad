import AppKit

final class AppScanner {
    private let roots: [URL]
    private let preferredLanguages: [String]

    init() {
        let fileManager = FileManager.default
        let paths = [
            "/Applications",
            "/System/Applications",
            "/System/Library/CoreServices/Applications",
            NSHomeDirectory() + "/Applications"
        ]
        roots = paths
            .filter { fileManager.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        preferredLanguages = Locale.preferredLanguages
    }

    func scan(completion: @escaping ([AppItem]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let items = self.scanSync(includeIcons: true)
            completion(items)
        }
    }

    func scanSync(includeIcons: Bool) -> [AppItem] {
        let urls = discoverAppURLs()
        let selfBundleID = Bundle.main.bundleIdentifier ?? "com.inklight.lightpad"
        let selfURL = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        var items: [AppItem] = []
        var seenBundleIDs = Set<String>()

        for url in urls {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            if resolved == selfURL { continue }
            guard let info = loadInfo(at: url) else { continue }
            if isHiddenAgent(info) { continue }
            if let packageType = info["CFBundlePackageType"] as? String, packageType != "APPL" {
                continue
            }
            let bundleID = info["CFBundleIdentifier"] as? String
            if bundleID == selfBundleID { continue }
            if let bundleID, !seenBundleIDs.insert(bundleID).inserted { continue }

            let item = autoreleasepool { () -> AppItem in
                let name = displayName(for: url, info: info)
                let rawNames: [String?] = [
                    name,
                    info["CFBundleDisplayName"] as? String,
                    info["CFBundleName"] as? String,
                    url.deletingPathExtension().lastPathComponent
                ]
                var searchKeys: [AppSearchKey] = []
                var seenKeys = Set<AppSearchKey>()
                for rawName in rawNames.compactMap({ $0 }) where !rawName.isEmpty {
                    let key = SearchEngine.searchKey(for: rawName)
                    if seenKeys.insert(key).inserted {
                        searchKeys.append(key)
                    }
                }

                let icon: NSImage
                if includeIcons {
                    icon = NSWorkspace.shared.icon(forFile: url.path)
                    icon.size = NSSize(width: 256, height: 256)
                } else {
                    icon = NSImage(size: NSSize(width: 256, height: 256))
                }

                return AppItem(
                    id: url.standardizedFileURL.path,
                    url: url,
                    name: name,
                    bundleIdentifier: bundleID,
                    category: AppCategory.category(
                        for: info["LSApplicationCategoryType"] as? String
                    ),
                    icon: icon,
                    searchKeys: searchKeys
                )
            }
            items.append(item)
        }
        return items
    }

    private func discoverAppURLs() -> [URL] {
        let fileManager = FileManager.default
        let selfURL = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        var result: [URL] = []
        var seen = Set<String>()

        for root in roots {
            let rootDepth = root.standardizedFileURL.pathComponents.count
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            var visited = 0
            for case let url as URL in enumerator {
                visited += 1
                if visited > 120_000 { break }
                let depth = url.standardizedFileURL.pathComponents.count - rootDepth
                if depth > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                guard url.pathExtension.lowercased() == "app" else { continue }
                enumerator.skipDescendants()
                let resolved = url.resolvingSymlinksInPath().standardizedFileURL
                if resolved == selfURL { continue }
                if seen.insert(resolved.path).inserted {
                    result.append(url)
                }
            }
        }
        return result
    }

    private func loadInfo(at url: URL) -> [String: Any]? {
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        else { return nil }
        return plist as? [String: Any]
    }

    private func isHiddenAgent(_ info: [String: Any]) -> Bool {
        if boolValue(info["LSUIElement"]) || boolValue(info["LSBackgroundOnly"]) {
            return true
        }
        return false
    }

    private func boolValue(_ raw: Any?) -> Bool {
        switch raw {
        case let value as Bool:
            return value
        case let value as String:
            return value == "1" || value.lowercased() == "true" || value.lowercased() == "yes"
        case let value as NSNumber:
            return value.boolValue
        default:
            return false
        }
    }

    private func displayName(for url: URL, info: [String: Any]) -> String {
        if let chineseName = chineseSystemAppName(for: url) {
            return chineseName
        }
        if let localized = localizedDisplayName(for: url) {
            return localized
        }
        if let displayName = info["CFBundleDisplayName"] as? String, !displayName.isEmpty {
            return displayName
        }
        if let bundleName = info["CFBundleName"] as? String, !bundleName.isEmpty {
            return bundleName
        }
        return url.deletingPathExtension().lastPathComponent
    }

    private func localizedDisplayName(for url: URL) -> String? {
        guard let bundle = Bundle(url: url) else { return nil }
        guard let best = Bundle.preferredLocalizations(
            from: bundle.localizations,
            forPreferences: preferredLanguages
        ).first else { return nil }

        let stringsURL = url.appendingPathComponent("Contents/Resources/\(best).lproj/InfoPlist.strings")
        guard let data = try? Data(contentsOf: stringsURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any]
        else { return nil }

        if let displayName = dictionary["CFBundleDisplayName"] as? String, !displayName.isEmpty {
            return displayName
        }
        if let bundleName = dictionary["CFBundleName"] as? String, !bundleName.isEmpty {
            return bundleName
        }
        return nil
    }

    private func chineseSystemAppName(for url: URL) -> String? {
        let prefersChinese = preferredLanguages.contains { $0.lowercased().hasPrefix("zh") }
        guard prefersChinese else { return nil }
        let path = url.standardizedFileURL.path
        guard path.hasPrefix("/System/Applications/")
            || path.hasPrefix("/System/Library/CoreServices/Applications/")
        else { return nil }
        let baseName = url.deletingPathExtension().lastPathComponent
        return Self.systemAppChineseNames[baseName]
    }

    private static let systemAppChineseNames: [String: String] = [
        // /System/Applications
        "Apps": "应用",
        "Automator": "自动操作",
        "Books": "图书",
        "Calculator": "计算器",
        "Calendar": "日历",
        "Chess": "国际象棋",
        "Clock": "时钟",
        "Contacts": "通讯录",
        "Dictionary": "词典",
        "FindMy": "查找",
        "Font Book": "字体册",
        "Freeform": "无边记",
        "Games": "游戏",
        "Home": "家庭",
        "Image Capture": "图像捕捉",
        "Image Playground": "图像乐园",
        "Journal": "日记",
        "Mail": "邮件",
        "Maps": "地图",
        "Messages": "信息",
        "Mission Control": "调度中心",
        "Music": "音乐",
        "News": "新闻",
        "Notes": "备忘录",
        "Passwords": "密码",
        "Phone": "电话",
        "Photos": "照片",
        "Podcasts": "播客",
        "Preview": "预览",
        "Reminders": "提醒事项",
        "Shortcuts": "快捷指令",
        "Stickies": "便笺",
        "Stocks": "股市",
        "System Settings": "系统设置",
        "TextEdit": "文本编辑",
        "Time Machine": "时间机器",
        "Tips": "提示",
        "TV": "视频",
        "VoiceMemos": "语音备忘录",
        "Weather": "天气",
        // /System/Applications/Utilities
        "Activity Monitor": "活动监视器",
        "AirPort Utility": "AirPort 实用工具",
        "Audio MIDI Setup": "音频 MIDI 设置",
        "Bluetooth File Exchange": "蓝牙文件交换",
        "ColorSync Utility": "ColorSync 实用工具",
        "Console": "控制台",
        "Digital Color Meter": "数码测色计",
        "Disk Utility": "磁盘工具",
        "Magnifier": "放大器",
        "Migration Assistant": "迁移助理",
        "Print Center": "打印中心",
        "Screen Sharing": "屏幕共享",
        "Screenshot": "截屏",
        "Script Editor": "脚本编辑器",
        "System Information": "系统信息",
        "Terminal": "终端",
        "VoiceOver Utility": "VoiceOver 实用工具",
        // /System/Library/CoreServices/Applications
        "About This Mac": "关于本机",
        "Archive Utility": "归档实用工具",
        "Desk View": "桌面视图",
        "Directory Utility": "目录实用工具",
        "DVD Player": "DVD 播放程序",
        "Expansion Slot Utility": "扩展插槽实用工具",
        "Feedback Assistant": "反馈助理",
        "Folder Actions Setup": "文件夹操作设置",
        "iOS App Installer": "iOS App 安装器",
        "Keychain Access": "钥匙串访问",
        "Ticket Viewer": "票据查看器",
        "Wireless Diagnostics": "无线诊断"
    ]
}

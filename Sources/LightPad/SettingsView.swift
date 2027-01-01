import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var wallpaper: WallpaperModel
    @ObservedObject var model: LauncherModel
    let onApplyHotKey: (HotKeyConfig) -> String?
    let onResetHotKey: () -> String?
    let onRestartApp: () -> Void

    @State private var isRecording = false
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var showClearCustomTabConfirmation = false
    @FocusState private var customTabNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("全局快捷键")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .help(globalHotKeyHelp)
                    Spacer()
                    Button("恢复默认") {
                        resetHotKey()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .help("恢复为 \(HotKeyConfig.defaultHotKey.display)")
                }

                Button(action: toggleRecording) {
                    HStack(spacing: 12) {
                        Text(isRecording ? "请按下新的快捷键…" : settings.hotKey.display)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                        Spacer()
                        Text(isRecording ? "Esc 取消" : "点击录制")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isRecording ? Color.accentColor : Color(nsColor: .separatorColor),
                                lineWidth: isRecording ? 2 : 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .background(
                    HotKeyRecorder(
                        isRecording: isRecording,
                        onKeyDown: handleKeyDown,
                        onCancel: cancelRecording
                    )
                    .frame(width: 1, height: 1)
                )

                messageRow
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("外观")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认外观") {
                        settings.resetAppearance()
                        errorMessage = nil
                        successMessage = "外观已恢复默认"
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }

                sliderRow(
                    title: "背景亮度",
                    value: brightnessBinding,
                    range: 0...1,
                    help: brightnessHelp
                ) { value in
                    "\(Int((value * 100).rounded()))%"
                }

                sliderRow(
                    title: "通透感",
                    value: transparencyBinding,
                    range: 0...1,
                    help: transparencyHelp
                ) { value in
                    "\(Int((value * 100).rounded()))%"
                }

                sliderRow(
                    title: "毛玻璃强度",
                    value: $settings.backgroundBlur,
                    range: 0...1,
                    help: blurHelp
                ) { value in
                    "\(Int((value * 100).rounded()))%"
                }

                sliderRow(
                    title: "图标大小",
                    value: $settings.iconSize,
                    range: 72...112,
                    step: 4,
                    help: iconSizeHelp
                ) { value in
                    "\(Int(value.rounded())) pt"
                }
            }

            Divider()

            tabSection

            Divider()

            paginationSection

            Divider()

            screenRecordingSection

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text("四指手势（合拢打开 / 散开退出）")
                        .font(.system(size: 13, weight: .medium))
                        .help(fourFingerGestureHelp)

                    Spacer(minLength: 0)

                    Toggle("", isOn: $settings.fourFingerGestureEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("四指手势（合拢打开 / 散开退出）")
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "circle.lefthalf.filled")
                    Text("图标风格")
                }
                .font(.system(size: 13, weight: .medium))
                .help(iconStyleHelp)

                Picker("图标风格", selection: $settings.iconStyle) {
                    ForEach(IconStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                Text("轻启 \(appVersionText)")
                Spacer(minLength: 0)
                Text("本地启动台 · macOS 辅助应用")
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .help("轻启 \(appVersionText)，一个纯本地的 macOS 启动台替代应用。")
        }
        .padding(24)
        .frame(width: 500, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            wallpaper.checkAuthorizationAndReloadIfNeeded()
        }
        .onDisappear {
            model.commitCustomTabName()
        }
        .alert("清空自定义标签？", isPresented: $showClearCustomTabConfirmation) {
            Button("清空", role: .destructive) {
                model.clearCustomTabApps()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将移出自定义标签中的全部应用，不会卸载应用，也不会影响其他标签。")
        }
    }

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (version, build) {
        case let (version?, build?):
            return "v\(version) (\(build))"
        case let (version?, nil):
            return "v\(version)"
        default:
            return "开发版"
        }
    }

    private var globalHotKeyHelp: String {
        "点击按钮后按下新的组合键；需包含 ⌃、⌥ 或 ⌘（F1–F20 可单独使用）。快捷键保存在本机。避免使用系统自带快捷键（如 ⌘Space、⌃Space、⌃⌘Space、⌘Tab），也避免与豆包等常驻应用重复，系统可能会优先响应。"
    }

    private var brightnessHelp: String {
        "调整不透明模糊壁纸的明暗。50% 对应首次使用本版本时保存的亮度；设置会在下一次打开启动台时生效。"
    }

    private var transparencyHelp: String {
        "控制不透明模糊壁纸上的遮罩浓度；数值越高越通透。50% 对应首次保存的通透感，背景不会透出其他窗口。设置会在下一次打开启动台时生效。"
    }

    private var blurHelp: String {
        "控制壁纸的模糊程度。默认 60%；0% 为清晰壁纸，100% 为原先的模糊强度。设置会在下一次打开启动台时生效。"
    }

    private var iconSizeHelp: String {
        "调整图标大小。图标变小时每排列数会自动增加，上下间距与左右间距保持一致。设置会在下一次打开启动台时生效。"
    }

    private var fourFingerGestureHelp: String {
        "四指合拢唤起启动台，随手指幅度渐现，抬起时完全打开；启动台打开时四指散开会随幅度渐隐退出。若系统手势同时触发，可在系统设置里关闭系统的“显示启动台 / 显示应用程序”手势，或关闭此开关。"
    }

    private var iconStyleHelp: String {
        "默认跟随系统；也可以手动选择深色、透明或色调。手动选择会调用系统对应的图标外观，只影响轻启，不改动系统设置；透明为单色图标，色调为彩色图标。切换后会在后台重新读取图标，下次打开启动台时显示。"
    }

    private var tabsHelp: String {
        "标签页位于底部说明栏上方。固定标签包括“全部”“常用”和系统分类。“全部”归档本机全部应用；分类按应用的系统分类信息归档，文件夹按内容归类，夹内应用全部属于同一分类时进入该分类，混合分类的文件夹归入“其他”，夹内应用不会在分类标签中重复显示。"
    }

    private var tabEditingHelp: String {
        "开启后可在设置中新增、命名、清空或删除一个自定义标签，并调整“常用”和自定义标签的显示数量；也可以在启动台中右键应用选择“加入自定义标签”，或在编辑状态把应用拖到自定义标签上。开启后还可在自定义标签内长按图标进入编辑并拖动调整顺序。系统固定标签（全部、常用和各分类）不能重命名。关闭后自定义标签仍会按“显示自定义标签”开关决定是否出现，但不能编辑内容、名称或数量。"
    }

    private var favoritesLimitHelp: String {
        "“常用”按轻启记录的启动次数从高到低排列，次数相同时优先最近使用的应用。默认显示使用频率最高的 20 个应用；从未使用过的应用不会补位。"
    }

    private var customTabNameHelp: String {
        "自定义标签的名称，可以修改。名称留空或与系统固定标签重名时会回退为“自定义”。"
    }

    private var customTabVisibilityHelp: String {
        "控制自定义标签是否出现在启动台标签栏。隐藏不会删除标签、名称或已加入的应用；重新打开后会恢复显示。此开关不受“标签编辑功能”关闭影响。"
    }

    private var clearCustomTabHelp: String {
        "清空自定义标签中的全部应用。应用本身、其他标签和本机目录都不会受影响。"
    }

    private var customTabLimitHelp: String {
        "自定义标签最多显示设置数量的应用，按加入自定义标签的先后顺序排列。"
    }

    private var tabSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("标签")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .help(tabsHelp)

            HStack(spacing: 12) {
                Text("标签编辑功能")
                    .font(.system(size: 12, weight: .medium))
                    .help(tabEditingHelp)
                Spacer(minLength: 0)
                Toggle("", isOn: tabEditingBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("标签编辑功能")
            }

            HStack(spacing: 12) {
                Text("常用标签显示数量")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 132, alignment: .leading)
                    .help(favoritesLimitHelp)
                Stepper(value: favoritesLimitBinding, in: 1...100) {
                    Text("\(model.tabSettings.favoritesLimit) 个")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .trailing)
                }
                .disabled(!model.tabSettings.editingEnabled)
                Spacer(minLength: 0)
            }

            if model.hasCustomTab {
                HStack(spacing: 12) {
                    Text("显示自定义标签")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 132, alignment: .leading)
                        .help(customTabVisibilityHelp)
                    Toggle("", isOn: customTabVisibilityBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("显示自定义标签")
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 12) {
                Text("自定义标签名称")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 132, alignment: .leading)
                    .help(customTabNameHelp)
                TextField("尚未添加", text: customTabNameBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .disabled(
                        !model.tabSettings.editingEnabled || !model.hasCustomTab
                    )
                    .focused($customTabNameFocused)
                    .onSubmit {
                        model.commitCustomTabName()
                    }
                    .onChange(of: customTabNameFocused) { _, focused in
                        if !focused {
                            model.commitCustomTabName()
                        }
                    }
            }

            HStack(spacing: 12) {
                Text("自定义标签显示数量")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 132, alignment: .leading)
                    .help(customTabLimitHelp)
                Stepper(value: customTabLimitBinding, in: 1...100) {
                    Text(
                        "\(model.tabSettings.customTab?.iconLimit ?? CustomLauncherTab.defaultIconLimit) 个"
                    )
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
                }
                .disabled(
                    !model.tabSettings.editingEnabled || !model.hasCustomTab
                )
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                if let custom = model.tabSettings.customTab {
                    Text("已加入 \(custom.appIDs.count) 个应用")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("清空图标") {
                        showClearCustomTabConfirmation = true
                    }
                    .controlSize(.small)
                    .disabled(
                        !model.tabSettings.editingEnabled
                            || custom.appIDs.isEmpty
                    )
                    .help(clearCustomTabHelp)
                    Button("删除自定义标签") {
                        model.removeCustomTab()
                    }
                    .controlSize(.small)
                    .disabled(!model.tabSettings.editingEnabled)
                } else {
                    Text("尚未添加自定义标签")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("新增自定义标签") {
                        model.createCustomTab()
                    }
                    .controlSize(.small)
                    .disabled(!model.tabSettings.editingEnabled)
                }
            }
        }
    }

    private var tabEditingBinding: Binding<Bool> {
        Binding(
            get: { model.tabSettings.editingEnabled },
            set: { model.setTabEditingEnabled($0) }
        )
    }

    private var favoritesLimitBinding: Binding<Int> {
        Binding(
            get: { model.tabSettings.favoritesLimit },
            set: { model.setFavoritesLimit($0) }
        )
    }

    private var customTabNameBinding: Binding<String> {
        Binding(
            get: { model.tabSettings.customTab?.name ?? "" },
            set: { model.setCustomTabName($0) }
        )
    }

    private var customTabVisibilityBinding: Binding<Bool> {
        Binding(
            get: { model.tabSettings.customTabVisible },
            set: { model.setCustomTabVisible($0) }
        )
    }

    private var customTabLimitBinding: Binding<Int> {
        Binding(
            get: {
                model.tabSettings.customTab?.iconLimit
                    ?? CustomLauncherTab.defaultIconLimit
            },
            set: { model.setCustomTabIconLimit($0) }
        )
    }

    private var paginationHelp: String {
        "开启后，启动台标签内的应用改为分页显示，在触控板上双指左右滑动翻页，不再上下滚动；不显示页码或页点。每次重新打开启动台都从第一页开始，各标签在本次打开期间独立记住自己的页码。搜索和文件夹视图仍保持上下滚动。关闭后恢复为正常的上下滑动模式。"
    }

    private var paginationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("分页")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .help(paginationHelp)

            HStack(spacing: 12) {
                Text("分页模式（左右滑动翻页）")
                    .font(.system(size: 12, weight: .medium))
                    .help(paginationHelp)
                Spacer(minLength: 0)
                Toggle("", isOn: $settings.paginationEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("分页模式")
            }
        }
    }

    private var screenRecordingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(
                            wallpaper.isScreenRecordingAuthorized
                                ? Color.green
                                : Color.orange
                        )
                        .frame(width: 8, height: 8)
                    Text(
                        "屏幕录制：\(wallpaper.isScreenRecordingAuthorized ? "已授权" : "未授权")"
                    )
                    .font(.system(size: 13, weight: .medium))
                }
                .help(screenRecordingDescription)

                Spacer()
                Button("重新检测") {
                    wallpaper.checkAuthorizationAndReloadIfNeeded()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }

            HStack(spacing: 10) {
                if !wallpaper.isScreenRecordingAuthorized {
                    Button("请求屏幕录制权限…") {
                        wallpaper.requestScreenRecordingPermission()
                    }
                }
                Button("打开系统设置…") {
                    wallpaper.openScreenRecordingSettings()
                }
                Button("重新启动轻启") {
                    onRestartApp()
                }
            }
            .controlSize(.small)
        }
    }

    private var screenRecordingDescription: String {
        if wallpaper.isScreenRecordingAuthorized {
            if wallpaper.isUsingCapturedWallpaper {
                return "正在使用当前桌面壁纸生成不透明模糊背景；每次打开启动台前重新获取，不会采集其他窗口、桌面图标或 Dock。"
            }
            return "已授权，正在读取当前桌面壁纸。若背景仍是默认壁纸，请稍候或重新启动轻启。"
        }
        if wallpaper.hasRequestedPermission {
            return "当前使用系统壁纸文件。请在「系统设置 › 隐私与安全性 › 屏幕录制」中允许轻启。系统通常要求完全退出并重新打开轻启后授权才生效；如果系统里已有旧的轻启条目，请先删除旧条目后再授权当前版本。"
        }
        return "当前使用系统壁纸文件。点击「请求屏幕录制权限…」授权；轻启只读取桌面壁纸，不读取其他窗口内容。若已手动授权仍显示未授权，请点击「重新启动轻启」。"
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil,
        help: String,
        display: @escaping (Double) -> String
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 76, alignment: .leading)
                .help(help)

            if let step {
                Slider(value: value, in: range, step: step)
            } else {
                Slider(value: value, in: range)
            }

            Text(display(value.wrappedValue))
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
    }

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { settings.backgroundBrightnessControl },
            set: { settings.backgroundBrightnessControl = $0 }
        )
    }

    private var transparencyBinding: Binding<Double> {
        Binding(
            get: { settings.backgroundTransparencyControl },
            set: { settings.backgroundTransparencyControl = $0 }
        )
    }

    @ViewBuilder
    private var messageRow: some View {
        Group {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
            } else if let successMessage {
                Label(successMessage, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Color.clear.frame(height: 16)
            }
        }
        .font(.system(size: 12))
        .frame(height: 18, alignment: .leading)
    }

    private func toggleRecording() {
        if isRecording {
            isRecording = false
            return
        }
        errorMessage = nil
        successMessage = nil
        isRecording = true
    }

    private func cancelRecording() {
        isRecording = false
        errorMessage = nil
    }

    private func handleKeyDown(_ event: NSEvent) {
        guard let config = HotKeyConfig.make(from: event) else {
            errorMessage = "这个按键不支持，请换一个。"
            successMessage = nil
            return
        }
        guard config.isValid else {
            errorMessage = "请同时按住 ⌃、⌥ 或 ⌘ 中的一个（F1–F20 可以单独使用）。"
            successMessage = nil
            return
        }
        if let error = onApplyHotKey(config) {
            errorMessage = error
            successMessage = nil
            return
        }
        errorMessage = nil
        successMessage = "已生效：\(config.display)"
        isRecording = false
    }

    private func resetHotKey() {
        isRecording = false
        errorMessage = nil
        successMessage = nil
        if let error = onResetHotKey() {
            errorMessage = error
        } else {
            successMessage = "已恢复默认：\(HotKeyConfig.defaultHotKey.display)"
        }
    }
}

private struct HotKeyRecorder: NSViewRepresentable {
    let isRecording: Bool
    let onKeyDown: (NSEvent) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        context.coordinator.view = view
        context.coordinator.onKeyDown = onKeyDown
        context.coordinator.onCancel = onCancel
        context.coordinator.setRecording(isRecording)
        return view
    }

    func updateNSView(_ nsView: RecorderView, context: Context) {
        context.coordinator.onKeyDown = onKeyDown
        context.coordinator.onCancel = onCancel
        context.coordinator.setRecording(isRecording)
    }

    final class RecorderView: NSView {}

    final class Coordinator {
        weak var view: NSView?
        var onKeyDown: ((NSEvent) -> Void)?
        var onCancel: (() -> Void)?
        private var monitor: Any?
        private var isRecording = false

        func setRecording(_ value: Bool) {
            guard value != isRecording else { return }
            isRecording = value

            if value {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                    guard let self, self.isRecording else { return event }
                    guard let window = self.view?.window, event.window === window else { return event }
                    if event.keyCode == 53 {
                        self.onCancel?()
                        return nil
                    }
                    self.onKeyDown?(event)
                    return nil
                }
            } else if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

# 开发与构建

本文面向修改代码、构建和调试轻启的开发者。日常使用见 [USAGE.md](USAGE.md)。

## 环境要求

- macOS 15 或更新版本。
- Swift 5.9+ 与 Command Line Tools；当前开发机使用 Swift 6.4.4。
- 当前已验证构建架构为 Apple Silicon（arm64）；Intel 尚未验证。
- 重新生成 Liquid Glass 图标需要 Xcode 26+；日常构建不需要完整 Xcode。

项目没有第三方 Swift 包依赖，也不需要在运行时联网。

### 已验证环境与 CI

- 当前开发机：macOS 27.4（arm64）。
- GitHub Actions：`.github/workflows/ci.yml` 当前在 `macos-15-intel` runner 上运行单元测试、构建和 codesign 校验；此前已在 macOS 15.8.3 arm64 上通过。切换 runner 是为了避开 macOS arm64 hosted runner 的容量排队，macOS 15 的测试与构建内容不变。CI 不覆盖界面、屏幕录制、私有触控框架或 Dock 操作。
- Intel（x86_64）：由 CI 运行单元测试、构建和签名校验；完整界面和运行时行为尚未验证。

当前开发机上的手工验证还覆盖了真实 Dock 固定项的添加/移出（已恢复原固定项）和登录项的启用/关闭（已恢复为未启用）；这些路径不会被单元测试自动执行。发布前的人工检查清单仍见 [ROADMAP.md](ROADMAP.md) 中待验证的项目。

macOS 15 的 CI 结果以 [Actions](https://github.com/ericchuh/LightPad/actions/workflows/ci.yml) 的实际运行记录为准；不要仅凭部署目标推断所有系统集成能力。

## 构建

在项目根目录执行：

```bash
./Scripts/build.sh
```

生成的应用位于 `dist/轻启.app`。脚本会完成：

1. `swift build -c release`
2. 组装 `.app` 结构
3. 复制 `Info.plist` 与应用图标
4. ad-hoc 签名（`codesign --sign -`）
5. 验证签名并使用固定的 designated requirement `identifier "com.inklight.lightpad"`
6. 刷新 Finder 元数据

> 该脚本只用于**本机构建和开发**。它不执行 Developer ID 签名、公证或通用二进制打包，因此生成的 `.app` 不是面向其他 Mac 的正式二进制发布物。

### SDK 兼容说明

`Scripts/build.sh` 和 `Scripts/test.sh` 支持通过 `LIGHTPAD_SDK` 指定 SDK。未指定时，脚本会优先使用本机同时存在的 `/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`（如果存在），否则回退到 `xcrun --show-sdk-path`。

如果 Command Line Tools 的编译器与默认 SDK 版本不匹配，可能看到 `failed to build module 'Swift'` 或 `SDK is not supported by the compiler`。此时可显式指定一个匹配的 SDK：

```bash
LIGHTPAD_SDK="/path/to/MacOSX.sdk" ./Scripts/build.sh
```

### 关于签名与屏幕录制授权

ad-hoc 签名使用固定 designated requirement（`identifier "com.inklight.lightpad"`），目的是让本机后续重建仍然对应同一个屏幕录制授权条目。如果系统里保留了旧构建的 cdhash 条目，或某个版本一直显示未授权，需要先在系统设置中删除旧的“轻启”授权条目或重置屏幕录制权限，再对当前构建授权并完全退出、重新打开应用。

这只是本机开发便利方案，不等于正式分发所需的签名与公证。请参阅 [SECURITY.md](../SECURITY.md)。

## 测试

```bash
./Scripts/test.sh
```

测试使用 Debug 构建和 Swift Testing。当前共有 **42 项测试 / 9 个 suite**，覆盖搜索排序、标签与布局迁移、启动动画几何、启动环境清理、Dock 偏好写入安全、壁纸窗口候选校验和启动台桌面呈现策略。

测试不启动界面，也不读取或修改真实的 `com.apple.dock` 偏好；Dock 测试使用内存中的模拟存储和临时测试应用包。测试会临时设置并恢复测试进程内的 `ELECTRON_RUN_AS_NODE`，除此之外不修改本机偏好设置或用户数据。

## 应用图标

轻启使用 Icon Composer 的 Liquid Glass 图标：`Resources/AppIcon.icon` 是图标源文件，包含斜切光迹 L、浮起的金色应用小方块，以及 Default / Dark / Tinted / Clear 四种系统外观所需的玻璃层和颜色配置。正式构建使用已经编译好的 `Resources/Assets.car` 和 `Resources/AppIcon.icns`，所以只构建应用本身只需要 Command Line Tools。

修改 `Resources/AppIcon.icon` 后，需要 Xcode 26 或更高版本重新生成图标产物：

```bash
./Scripts/compile_icon.sh
```

脚本会通过 `actool` 生成 `Resources/Assets.car` 和 `Resources/AppIcon.icns`，并通过 Icon Composer 的 `ictool` 刷新 `Resources/AppIcon.png`。`Assets.car` 供 macOS 26 及更高版本读取系统图标外观，`AppIcon.icns` 作为旧系统回退。只重新打包应用时不需要运行这个脚本。

## 开发调试参数

二进制支持以下开发用参数，正式使用不会用到。v0.8.28 起，截图和壁纸调试不再由 UserDefaults 中的隐藏键触发，必须显式传入命令行参数。

```bash
./dist/轻启.app/Contents/MacOS/LightPad --list-apps
./dist/轻启.app/Contents/MacOS/LightPad --search wx
./dist/轻启.app/Contents/MacOS/LightPad --snapshot /tmp/lightpad.png --snapshot-delay 3
./dist/轻启.app/Contents/MacOS/LightPad --snapshot /tmp/wx.png --snapshot-query wx
./dist/轻启.app/Contents/MacOS/LightPad --open-settings --snapshot /tmp/settings.png
./dist/轻启.app/Contents/MacOS/LightPad --launch-path "/System/Applications/Calculator.app" --launch-debug
./dist/轻启.app/Contents/MacOS/LightPad --background
./dist/轻启.app/Contents/MacOS/LightPad --background --space-debug
```

- `--list-apps`：打印扫描到的应用与路径。
- `--search <词>`：打印搜索结果排序（不含图标）。
- `--snapshot <路径>`：等待界面稳定后保存窗口自身截图；必须显式传入路径。可配合 `--snapshot-query`、`--snapshot-selection`、`--snapshot-delay`。
- `--open-settings`：启动后直接打开设置窗口，可配合 `--snapshot` 使用。
- `--launch-path <应用包路径>`：启动后自动走一次图标启动流程（不经过应用网格）。
- `--launch-debug`：配合 `--launch-path` 打印目标窗口检测与淡出时机。
- `--background`：启动但不显示窗口（登录项使用）。
- `--space-debug`：记录每次唤起与收起的触发来源、窗口编号、`isVisible`、`isOnActiveSpace`、`collectionBehavior`，以及切换桌面时的清理情况；写入 `~/Library/Application Support/LightPad/space-debug.log` 并同时输出到标准错误（`NSLog`）。仅显式传入时启用，正常启动不会创建或写入该日志。
- `--no-screen-recording-request`：启动时不触发系统屏幕录制权限请求。
- `--wallpaper-debug`：把壁纸权限检查、候选窗口和文件后备结果写入 `~/Library/Application Support/LightPad/wallpaper-debug.log`。

`--launch-path` 和 `--snapshot` 等参数会执行与正常使用不同的路径；测试或排查时不要同时运行另一个正在使用的轻启实例。

用 `swift build` 或直接执行 `.app/Contents/MacOS/LightPad` 时，进程会继承当前终端或沙盒环境。正常使用请双击 `.app`，或使用 LaunchServices 打开。v0.8.27 起会在启动时移除从父进程继承的 `ELECTRON_RUN_AS_NODE`，避免 Electron 目标应用被误当作 Node 运行。详见 [LaunchEnvironment.swift](../Sources/LightPad/LaunchEnvironment.swift)。

## 目录结构

```
LightPad/
├── Package.swift
├── README.md
├── LICENSE
├── CHANGELOG.md
├── PRIVACY.md
├── SECURITY.md
├── CONTRIBUTING.md
├── Sources/LightPad/
│   ├── main.swift
│   ├── AppDelegate.swift             窗口、全局热键、状态栏、登录项、手势与启动流程
│   ├── AppDelegate+Snapshot.swift    窗口截图与调试参数辅助
│   ├── LaunchEnvironment.swift       启动应用前清理继承的 Electron 启动变量
│   ├── LauncherWindow.swift          启动台覆盖窗口
│   ├── LauncherView.swift            启动台布局、渐隐叠层与选中动效
│   ├── LauncherMetrics.swift         共享网格几何、命中测试与启动动画定位
│   ├── LauncherModel.swift           应用列表、选中、过滤、运行状态、布局与文件夹
│   ├── LauncherOrdering.swift        标签排序的纯函数（可独立测试）
│   ├── LauncherLayout.swift          布局与文件夹的持久化数据结构
│   ├── LauncherTabs.swift            标签页与分类设置
│   ├── LauncherInteraction.swift     拖动、落点与文件夹预览共享状态
│   ├── AppSettings.swift             快捷键模型、设置存储、手势开关与图标风格
│   ├── AppItem.swift                 应用数据模型
│   ├── AppScanner.swift              应用发现、名称本地化与图标
│   ├── SearchEngine.swift            拼音 / 首字母 / 模糊搜索与排序
│   ├── UsageStore.swift              使用频次记录
│   ├── SettingsView.swift            设置窗口与快捷键录制
│   ├── SearchField.swift             聚焦搜索框与输入法处理
│   ├── FolderNameField.swift         文件夹标题编辑框与焦点处理
│   ├── HotKeyManager.swift           Carbon 全局快捷键
│   ├── DockManager.swift             Dock 固定项读取、安全写入与刷新
│   ├── WallpaperModel.swift          壁纸读取/捕获、vImage 模糊与打开前刷新
│   ├── TouchGestureMonitor.swift     原始触控读取与四指捏合进度
│   ├── ScrollInertiaController.swift 滚动速度采样与小幅惯性请求
│   ├── PageTransitionController.swift 分页过渡状态
│   └── FocusCoordinator.swift        搜索框聚焦协调
├── Resources/
│   ├── Info.plist
│   ├── AppIcon.icon/                 Liquid Glass 图标源文件
│   ├── Assets.car                    macOS 26+ 自适应图标编译产物
│   ├── AppIcon.icns                  旧系统回退图标
│   └── AppIcon.png                   README 预览图
├── Scripts/
│   ├── build.sh
│   ├── test.sh
│   └── compile_icon.sh
├── Tests/LightPadTests/              Swift Testing 单元测试
├── docs/
│   ├── USAGE.md
│   ├── DESIGN.md
│   ├── DEVELOPMENT.md
│   └── ROADMAP.md
└── .gitignore
```

`dist/`、`.build/`、`.tmp/` 和各种 Swift 缓存属于本机构建产物，不纳入版本管理。

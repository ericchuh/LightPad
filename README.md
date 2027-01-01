# 轻启 LightPad

[![CI](https://github.com/ericchuh/LightPad/actions/workflows/ci.yml/badge.svg)](https://github.com/ericchuh/LightPad/actions/workflows/ci.yml)

一个为 macOS 定制、原生 Swift 编写的启动台替代应用。目标是比旧版启动台更轻、更快、更符合键鼠与触控板的高频操作，同时保留全屏模糊壁纸带来的沉浸感。

![应用图标](Resources/AppIcon.png)

> 上方为 Default 外观预览；实际 Dock / Finder 中的图标会跟随系统图标风格变化。
>
> **当前版本：v0.8.29。发布形式：源码（source-only）。** 项目目前不提供预签名或公证的官方二进制下载包。请从本仓库源码构建；跨 Mac 的二进制发布仍需要 Developer ID 签名、公证和额外验证，详见 [当前限制](#当前限制) 与 [SECURITY.md](SECURITY.md)。

仓库地址：<https://github.com/ericchuh/LightPad>

## 主要能力

- 原生 SwiftUI + AppKit，无 Electron、WebView 或第三方依赖；当前版本不发起网络请求，也没有遥测和账号系统。
- 全局快捷键、菜单栏入口和四指触控板手势唤起启动台；启动台只在当前唤起它的桌面显示，切换桌面时自动收起、不跟随，也不会把当前桌面切走。
- 中文名、全拼、拼音首字母、英文别名和模糊搜索；支持键盘导航和中文输入法组合输入。
- "全部 / 常用 / 分类 / 自定义标签"、文件夹、长按编辑、拖动排序和可选分页模式。
- 应用扫描、运行状态、右键操作、快速查看、分享、Dock 固定和退出应用。
- 不透明模糊壁纸背景；屏幕录制权限只用于获取桌面壁纸窗口，未授权时自动回退到壁纸文件。
- 外观、标签、快捷键、Dock 固定、布局和文件夹顺序都保存在本机。

完整功能与交互取舍见 [docs/DESIGN.md](docs/DESIGN.md)，逐项操作说明见 [docs/USAGE.md](docs/USAGE.md)。

## 系统要求

- macOS 15 或更新版本。
- 当前完整运行与界面验证为 Apple Silicon（arm64）；Intel（x86_64）由 CI 运行测试与构建，尚未做界面验证。
- Swift 5.9+ 与 Command Line Tools。只重新生成 Liquid Glass 图标时需要 Xcode 26+。
- 当前版本没有外部 Swift 包依赖；可以在离线环境构建和运行。

### 已验证环境

- 当前本机：macOS 27.4（arm64），已完成构建、运行、启动路径、真实 Dock 添加/移出和登录项开关验证，以及主显示器桌面 1 / 桌面 2 之间的多轮真实唤起、收起和跨桌面自动收起验证。
- macOS 15：GitHub Actions 当前使用 `macos-15-intel` runner 运行构建与单元测试；此前已在 macOS 15.8.3 arm64 runner 上通过。不覆盖界面、屏幕录制、私有手势和 Dock 操作。结果见 [Actions](https://github.com/ericchuh/LightPad/actions/workflows/ci.yml)。
- Intel（x86_64）：由 CI 运行单元测试、构建和签名校验；完整界面和运行时行为尚未验证。

## 从源码构建

克隆本仓库后，在项目根目录执行：

```bash
git clone https://github.com/ericchuh/LightPad.git
cd LightPad
./Scripts/build.sh
open dist/轻启.app
```

构建产物位于 `dist/轻启.app`。构建脚本会进行 release 编译、组装 `.app`、复制图标、ad-hoc 签名并验证固定的 designated requirement。它**不是**面向公开分发的 Developer ID / 公证脚本。SDK 兼容、签名与权限说明、图标生成和调试参数见 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)。

运行测试：

```bash
./Scripts/test.sh
```

当前共有 **42 项测试 / 9 个 suite**，覆盖搜索、标签和布局迁移、启动动画几何、启动环境清理、Dock 安全写入、壁纸候选校验和启动台桌面呈现策略。测试不会修改真实的 Dock 偏好或用户数据。

## 快速使用

- 首次打开会显示一次启动台，之后作为菜单栏辅助应用常驻，不在 Dock 中显示运行图标。建议把 `dist/轻启.app` 移到“应用程序”文件夹后再长期使用；开启“登录时启动”前也应先移动，移动后需要重新开关一次该选项。
- 默认全局快捷键是 `⌥⇧Space`；也可点击菜单栏图标打开启动台，右键菜单栏图标进入设置、重新扫描、登录时启动等。
- 在任意桌面唤起都只显示在当前桌面；切换桌面时启动台会收起，之后可从新桌面再次唤起。
- 打开启动台后直接输入即可搜索；`↑`、`↓`、`←`、`→` 移动选择，`↩` 打开，`esc` 收起。
- 点击图标打开应用；右键图标可显示简介、快速查看、分享、添加/移出 Dock 或退出应用。
- 非编辑状态下点击空白处收起；双指轻点（右键）空白处打开设置。
- 四指合拢打开、四指散开收起；可在设置中关闭。
- 长按图标 2 秒进入编辑，拖动排序；拖到另一图标上停留 1.5 秒可创建文件夹。

完整快捷键、鼠标/触控板行为和设置项见 [docs/USAGE.md](docs/USAGE.md)。

## 权限与隐私

- **屏幕录制**（可选）：只用于在显示启动台前获取当前桌面壁纸窗口，生成模糊背景。没有权限时自动使用系统壁纸文件，不影响其他功能。首次正常打开时会申请一次；也可在设置中查看状态、请求权限、重新检测或打开系统设置。
- 不申请辅助功能、自动化、麦克风或摄像头权限；没有联网、遥测、崩溃上报或第三方分析 SDK。
- 应用扫描会读取 `/Applications`、`/System/Applications`、`/System/Library/CoreServices/Applications` 和 `~/Applications` 中的应用元数据与图标；这些信息只在本机使用。
- 本机保存设置、布局、使用记录和可选的 Dock 备份；关于每个路径、权限、调试日志和清除方式，请阅读 [PRIVACY.md](PRIVACY.md)。
- Dock 固定项只在用户明确操作时修改；v0.8.28 起，读取失败或写入校验失败时不会修改或重启 Dock。登录时启动只会在用户开启该项时写入用户级 LaunchAgent。

安全相关问题和已知设计边界见 [SECURITY.md](SECURITY.md)。

## 当前限制

- 当前只提供源码；没有官方公证二进制、自动更新或通用二进制发布物。本机构建使用 ad-hoc 签名，不能代替 Developer ID 签名和公证。
- 四指手势使用私有 `MultitouchSupport` 框架，不面向 Mac App Store；如果系统自己的启动台手势同时开启，可能两个界面一起触发，建议在系统设置中关闭系统手势或关闭轻启的四指手势。
- 部分能力依赖系统内部行为：图标风格设置、Finder "显示简介"入口、已弃用的窗口捕获函数。未来 macOS 可能改变这些行为；不可用时会尽量降级。
- 应用不使用 App Sandbox，却需要请求屏幕录制权限并执行 Dock / LaunchAgent 写入；请只运行信任来源的源码构建。
- Dock 添加/移出会修改 `com.apple.dock` 的 `persistent-apps` 并短暂重启 Dock；登录项通过 LaunchAgent 实现。迁移到 `SMAppService` 仍在后续计划中。
- 多显示器下，动态壁纸的窗口捕获目前只针对主显示器；其他显示器使用壁纸文件。
- 设置中的部分外观与手势参数仍需要实机调校；性能优化没有做自动化 Instruments 回归。
- 当前界面和文档以中文为主，尚未提供完整英文文档。
- 更详细的后续计划见 [docs/ROADMAP.md](docs/ROADMAP.md)。

## 开发与文档

- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)：环境要求、构建、测试、SDK 兼容、图标生成、调试参数和目录结构。
- [docs/USAGE.md](docs/USAGE.md)：完整操作说明、菜单栏功能与设置项说明。
- [docs/DESIGN.md](docs/DESIGN.md)：功能细节与交互设计说明。
- [docs/ROADMAP.md](docs/ROADMAP.md)：后续优先级与分发准备。
- [CHANGELOG.md](CHANGELOG.md)：版本记录。
- [PRIVACY.md](PRIVACY.md)：本机数据、权限和清除方式。
- [SECURITY.md](SECURITY.md)：漏洞报告方式和已知安全边界。
- [CONTRIBUTING.md](CONTRIBUTING.md)：贡献流程、测试隔离和代码约定。

## 许可证

除非另有说明，本仓库的代码、文档和原创图标素材均采用 [MIT 许可证](LICENSE)。

Copyright © 2026 InkLight

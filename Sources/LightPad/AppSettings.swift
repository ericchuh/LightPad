import AppKit
import Carbon
import Combine

struct HotKeyConfig: Codable, Equatable {
    var keyCode: UInt32
    var control: Bool
    var option: Bool
    var shift: Bool
    var command: Bool
    var display: String

    var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if control { value |= UInt32(controlKey) }
        if option { value |= UInt32(optionKey) }
        if shift { value |= UInt32(shiftKey) }
        if command { value |= UInt32(cmdKey) }
        return value
    }

    var hasActivationModifier: Bool {
        control || option || command
    }

    var isFunctionKey: Bool {
        Self.functionKeyNames[keyCode] != nil
    }

    /// Shift-only shortcuts are too easy to trigger while typing; function keys are fine alone.
    var isValid: Bool {
        hasActivationModifier || isFunctionKey
    }

    static let defaultHotKey = HotKeyConfig(
        keyCode: UInt32(kVK_Space),
        control: false,
        option: true,
        shift: true,
        command: false,
        display: "⌥⇧Space"
    )

    static let fallbackHotKeys: [HotKeyConfig] = [
        HotKeyConfig(
            keyCode: UInt32(kVK_Space),
            control: true,
            option: false,
            shift: true,
            command: false,
            display: "⌃⇧Space"
        ),
        HotKeyConfig(
            keyCode: UInt32(kVK_Space),
            control: true,
            option: true,
            shift: true,
            command: false,
            display: "⌃⌥⇧Space"
        ),
        HotKeyConfig(
            keyCode: UInt32(kVK_Space),
            control: true,
            option: false,
            shift: true,
            command: true,
            display: "⌃⇧⌘Space"
        )
    ]

    static func make(from event: NSEvent) -> HotKeyConfig? {
        guard let keyName = keyName(for: event) else { return nil }
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let display = modifierSymbols(
            control: flags.contains(.control),
            option: flags.contains(.option),
            shift: flags.contains(.shift),
            command: flags.contains(.command)
        ) + keyName
        return HotKeyConfig(
            keyCode: UInt32(event.keyCode),
            control: flags.contains(.control),
            option: flags.contains(.option),
            shift: flags.contains(.shift),
            command: flags.contains(.command),
            display: display
        )
    }

    private static func modifierSymbols(
        control: Bool,
        option: Bool,
        shift: Bool,
        command: Bool
    ) -> String {
        var symbols = ""
        if control { symbols += "⌃" }
        if option { symbols += "⌥" }
        if shift { symbols += "⇧" }
        if command { symbols += "⌘" }
        return symbols
    }

    private static func keyName(for event: NSEvent) -> String? {
        switch event.keyCode {
        case 49:
            return "Space"
        case 36, 76:
            return "↩"
        case 48:
            return "⇥"
        case 51:
            return "⌫"
        case 117:
            return "⌦"
        case 123:
            return "←"
        case 124:
            return "→"
        case 125:
            return "↓"
        case 126:
            return "↑"
        case 115:
            return "↖"
        case 119:
            return "↘"
        case 116:
            return "⇞"
        case 121:
            return "⇟"
        default:
            if let functionName = functionKeyNames[UInt32(event.keyCode)] {
                return functionName
            }
            guard let characters = event.charactersIgnoringModifiers,
                  !characters.isEmpty,
                  characters.unicodeScalars.allSatisfy({ scalar in
                      !CharacterSet.controlCharacters.contains(scalar)
                  })
            else { return nil }
            return characters.uppercased()
        }
    }

    private static let functionKeyNames: [UInt32: String] = [
        122: "F1",
        120: "F2",
        99: "F3",
        118: "F4",
        96: "F5",
        97: "F6",
        98: "F7",
        100: "F8",
        101: "F9",
        109: "F10",
        103: "F11",
        111: "F12",
        105: "F13",
        107: "F14",
        113: "F15",
        106: "F16",
        64: "F17",
        79: "F18",
        80: "F19",
        90: "F20"
    ]
}

enum IconStyle: String, CaseIterable, Identifiable {
    case system
    case dark
    case clear
    case tinted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system:
            return "跟随系统"
        case .dark:
            return "深色"
        case .clear:
            return "透明"
        case .tinted:
            return "色调"
        }
    }

    /// `AppleIconAppearanceTheme` is read by NSWorkspace from the app's own
    /// defaults first, so these overrides only affect this process.
    var appearanceOverride: String? {
        switch self {
        case .system:
            return nil
        case .dark:
            // The app labels the system's tinted single-color appearance as
            // “深色” and the system's colorful appearance as “色调”.
            return SystemIconTheme.interfaceStyle == "Dark" ? "TintedDark" : "TintedLight"
        case .clear:
            return SystemIconTheme.interfaceStyle == "Dark" ? "ClearDark" : "ClearLight"
        case .tinted:
            return "Dark"
        }
    }

    var isMonochrome: Bool {
        switch self {
        case .clear:
            return true
        case .dark, .tinted:
            return false
        case .system:
            return SystemIconTheme.rawValue.hasPrefix("Clear")
        }
    }
}

final class AppSettings: ObservableObject {
    @Published private(set) var hotKey: HotKeyConfig
    @Published var backgroundBrightness: Double {
        didSet {
            let clamped = min(max(backgroundBrightness, -1), 1)
            if clamped != backgroundBrightness {
                backgroundBrightness = clamped
                return
            }
            defaults.set(backgroundBrightness, forKey: StorageKey.backgroundBrightness)
        }
    }
    @Published var backgroundTransparency: Double {
        didSet {
            let clamped = min(max(backgroundTransparency, 0), 1)
            if clamped != backgroundTransparency {
                backgroundTransparency = clamped
                return
            }
            defaults.set(backgroundTransparency, forKey: StorageKey.backgroundTransparency)
        }
    }
    @Published var backgroundBlur: Double {
        didSet {
            let clamped = min(max(backgroundBlur, 0), 1)
            if clamped != backgroundBlur {
                backgroundBlur = clamped
                return
            }
            defaults.set(backgroundBlur, forKey: StorageKey.backgroundBlur)
        }
    }
    @Published var iconStyle: IconStyle {
        didSet {
            defaults.set(iconStyle.rawValue, forKey: StorageKey.iconStyle)
        }
    }
    @Published var iconSize: Double {
        didSet {
            let clamped = min(max(iconSize, 72), 112)
            if clamped != iconSize {
                iconSize = clamped
                return
            }
            defaults.set(iconSize, forKey: StorageKey.iconSize)
        }
    }
    @Published var fourFingerGestureEnabled: Bool {
        didSet {
            defaults.set(fourFingerGestureEnabled, forKey: StorageKey.fourFingerGesture)
        }
    }
    @Published var paginationEnabled: Bool {
        didSet {
            defaults.set(paginationEnabled, forKey: StorageKey.paginationEnabled)
        }
    }

    private let defaults: UserDefaults
    private let hotKeyStorageKey = "hotKeyConfig"
    private var brightnessCenter: Double
    private var transparencyCenter: Double

    /// The sliders are centered on the values the user had when this version
    /// first ran. Their 50% point is the previous setting; the travel is
    /// deliberately narrower than the old -100%...+100% range. The span is
    /// also limited by the distance to the ends of the valid range so the
    /// whole slider remains usable.
    private var brightnessSpan: Double {
        max(0.05, min(0.8, 2 * (brightnessCenter + 1), 2 * (1 - brightnessCenter)))
    }

    /// 50% still means the value saved on first launch, but the two directions
    /// are allowed to have different lengths so opacity can be increased
    /// further without giving up the original anchor.
    private static let transparencyUpperLimit = 0.8

    private var transparencyLowerSpan: Double {
        max(0.05, 2 * transparencyCenter)
    }

    private var transparencyUpperSpan: Double {
        max(0.05, 2 * (Self.transparencyUpperLimit - transparencyCenter))
    }

    private enum StorageKey {
        static let backgroundBrightness = "backgroundBrightness"
        static let backgroundTransparency = "backgroundTransparency"
        static let backgroundBlur = "backgroundBlur"
        static let iconStyle = "iconStyle"
        static let iconSize = "iconSize"
        static let fourFingerGesture = "fourFingerGestureEnabled"
        static let paginationEnabled = "paginationEnabled"
        static let brightnessCenter = "backgroundBrightnessCenter"
        static let transparencyCenter = "backgroundTransparencyCenter"
        static let appearanceCenterVersion = "appearanceCenterVersion"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: hotKeyStorageKey),
           let decoded = try? JSONDecoder().decode(HotKeyConfig.self, from: data),
           !decoded.display.isEmpty {
            hotKey = decoded
        } else {
            hotKey = .defaultHotKey
        }
        let storedBrightness = min(max(defaults.object(forKey: StorageKey.backgroundBrightness) as? Double ?? 0.15, -1), 1)
        let storedTransparency = min(max(defaults.object(forKey: StorageKey.backgroundTransparency) as? Double ?? 0.6, 0), 1)
        backgroundBrightness = storedBrightness
        backgroundTransparency = storedTransparency
        backgroundBlur = min(
            max(defaults.object(forKey: StorageKey.backgroundBlur) as? Double ?? 0.6, 0),
            1
        )
        iconStyle = IconStyle(
            rawValue: defaults.string(forKey: StorageKey.iconStyle) ?? ""
        ) ?? .system
        if defaults.integer(forKey: StorageKey.appearanceCenterVersion) >= 1,
           let savedBrightnessCenter = defaults.object(forKey: StorageKey.brightnessCenter) as? Double,
           let savedTransparencyCenter = defaults.object(forKey: StorageKey.transparencyCenter) as? Double {
            brightnessCenter = min(max(savedBrightnessCenter, -1), 1)
            transparencyCenter = min(max(savedTransparencyCenter, 0), 1)
        } else {
            brightnessCenter = storedBrightness
            transparencyCenter = storedTransparency
            defaults.set(brightnessCenter, forKey: StorageKey.brightnessCenter)
            defaults.set(transparencyCenter, forKey: StorageKey.transparencyCenter)
            defaults.set(1, forKey: StorageKey.appearanceCenterVersion)
        }
        iconSize = min(max(defaults.object(forKey: StorageKey.iconSize) as? Double ?? 96, 72), 112)
        fourFingerGestureEnabled = defaults.object(forKey: StorageKey.fourFingerGesture) as? Bool ?? true
        paginationEnabled = defaults.object(forKey: StorageKey.paginationEnabled) as? Bool ?? false
    }

    var backgroundBrightnessControl: Double {
        get {
            min(max(0.5 + (backgroundBrightness - brightnessCenter) / brightnessSpan, 0), 1)
        }
        set {
            backgroundBrightness = min(
                max(brightnessCenter + (newValue - 0.5) * brightnessSpan, -1),
                1
            )
        }
    }

    var backgroundTransparencyControl: Double {
        get {
            if backgroundTransparency >= transparencyCenter {
                let span = transparencyUpperSpan
                return min(
                    max(0.5 + (backgroundTransparency - transparencyCenter) / span, 0.5),
                    1
                )
            }
            let span = transparencyLowerSpan
            return min(
                max(0.5 + (backgroundTransparency - transparencyCenter) / span, 0),
                0.5
            )
        }
        set {
            let clampedControl = min(max(newValue, 0), 1)
            if clampedControl >= 0.5 {
                backgroundTransparency = min(
                    max(
                        transparencyCenter + (clampedControl - 0.5) * transparencyUpperSpan,
                        transparencyCenter
                    ),
                    Self.transparencyUpperLimit
                )
            } else {
                backgroundTransparency = min(
                    max(
                        transparencyCenter + (clampedControl - 0.5) * transparencyLowerSpan,
                        0
                    ),
                    transparencyCenter
                )
            }
        }
    }

    /// The search caret mirrors the icon style: Clear icons are monochrome,
    /// while Dark and Tinted icons are colored.
    var searchCursorColor: NSColor {
        iconStyle.isMonochrome ? .white : .controlAccentColor
    }

    func setHotKey(_ config: HotKeyConfig) {
        hotKey = config
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: hotKeyStorageKey)
        }
    }

    func resetAppearance() {
        brightnessCenter = 0.15
        transparencyCenter = 0.6
        defaults.set(brightnessCenter, forKey: StorageKey.brightnessCenter)
        defaults.set(transparencyCenter, forKey: StorageKey.transparencyCenter)
        defaults.set(1, forKey: StorageKey.appearanceCenterVersion)
        backgroundBrightness = 0.15
        backgroundTransparency = 0.6
        backgroundBlur = 0.6
        iconSize = 96
        iconStyle = .system
    }
}

enum SystemIconTheme {
    private static var globalDomain: [String: Any] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
    }

    static var rawValue: String {
        (globalDomain["AppleIconAppearanceTheme"] as? String) ?? "Default"
    }

    static var interfaceStyle: String {
        (globalDomain["AppleInterfaceStyle"] as? String) ?? "Light"
    }

    /// Changes whenever the look of system icons is likely to change.
    static var signature: String {
        "\(rawValue)|\(interfaceStyle)"
    }

    static var displayName: String {
        switch rawValue {
        case "ClearLight":
            return "通透（浅色）"
        case "ClearDark":
            return "通透（深色）"
        case "TintedLight", "TintedDark":
            return "着色"
        case "Dark":
            return "深色"
        case "Default":
            return "默认"
        default:
            return rawValue
        }
    }
}

enum IconAppearance {
    static let styleDefaultsKey = "iconStyle"
    static let appearanceDefaultsKey = "AppleIconAppearanceTheme"

    static var savedStyle: IconStyle {
        IconStyle(
            rawValue: UserDefaults.standard.string(forKey: styleDefaultsKey) ?? ""
        ) ?? .system
    }

    static var signature: String {
        "\(savedStyle.rawValue)|\(SystemIconTheme.signature)"
    }

    static func applySavedStyle(force: Bool = false) {
        apply(style: savedStyle, force: force)
    }

    /// Reads the system's icon renderer for the requested appearance without
    /// changing the system-wide setting. NSWorkspace consults the app's own
    /// defaults before the global domain.
    static func apply(style: IconStyle, force: Bool = false) {
        let desired = style.appearanceOverride
        let defaults = UserDefaults.standard
        let current = defaults.string(forKey: appearanceDefaultsKey)
        if !force, current == desired {
            return
        }
        if let desired {
            defaults.set(desired, forKey: appearanceDefaultsKey)
        } else {
            defaults.removeObject(forKey: appearanceDefaultsKey)
        }
        defaults.synchronize()

        let workspace = NSWorkspace.shared
        let handler = Selector(("_iconAppearanceConfigurationDidChange:"))
        if workspace.responds(to: handler) {
            _ = workspace.perform(handler, with: nil)
        } else {
            NotificationCenter.default.post(
                name: Notification.Name("NSWorkspaceIconAppearanceConfigurationDidChangeNotification"),
                object: workspace
            )
        }
    }
}

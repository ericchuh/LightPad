import AppKit
import Accelerate
import AVFoundation
import Combine
import CoreGraphics
import Darwin
import ImageIO
import ScreenCaptureKit

private typealias WallpaperWindowImageFunction = @convention(c) (
    CGRect, UInt32, UInt32, UInt32
) -> Unmanaged<CGImage>?

private final class ScreenCaptureKitBox: @unchecked Sendable {
    var content: SCShareableContent?
    var image: CGImage?
    var error: String?
}

/// Produces an opaque, blurred wallpaper for the launcher. The launcher no
/// longer blurs the live windows behind it; the background is always a
/// wallpaper image, so other apps and their icons never show through.
///
/// When Screen Recording is available, the desktop wallpaper window is
/// captured so dynamic/animated wallpapers keep moving. Without that
/// permission, the system wallpaper file is loaded and blurred instead.
final class WallpaperModel: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var isScreenRecordingAuthorized = CGPreflightScreenCaptureAccess()
    @Published private(set) var isUsingCapturedWallpaper = false
    @Published private(set) var hasRequestedPermission = false

    private let queue = DispatchQueue(label: "com.inklight.lightpad.wallpaper", qos: .utility)
    private var screen: NSScreen?
    private var displayID: CGDirectDisplayID?
    private var generation = 0
    private var isRefreshing = false
    private var currentRefreshCompletions: [() -> Void] = []
    private var nextRefreshCompletions: [() -> Void] = []
    private var needsAnotherRefresh = false
    private var lastSourceURL: URL?
    private var lastFingerprint: UInt64?
    private var currentBlurStrength = 0.6
    private var lastBlurStrength: Double?
    private var lastCapturedWindowID: CGWindowID?
    private var hasRequestedThisLaunch = false

    private static var debugEnabled: Bool {
        CommandLine.arguments.contains("--wallpaper-debug")
    }

    private static func debugLog(_ message: String) {
        guard debugEnabled else { return }
        NSLog("LightPad wallpaper debug: \(message)")
        let supportDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        let directory = supportDirectory.appendingPathComponent("LightPad", isDirectory: true)
        let url = directory.appendingPathComponent("wallpaper-debug.log")
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let line = "\(Date().timeIntervalSince1970) \(message)\n"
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
    }

    private static let windowImageFunction: WallpaperWindowImageFunction? = {
        guard let handle = dlopen(
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
            RTLD_LAZY
        ), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            return nil
        }
        return unsafeBitCast(symbol, to: WallpaperWindowImageFunction.self)
    }()

    init() {}

    /// Refreshes the wallpaper while the launcher window is still hidden.
    /// The WindowManager wallpaper window is not rendered while covered by a
    /// full-screen launcher, so capture must happen before ordering the
    /// launcher front. The completion runs on the main thread.
    func prepareForPresentation(
        for screen: NSScreen,
        requestPermission: Bool,
        blurStrength: Double,
        completion: @escaping () -> Void
    ) {
        updateScreen(screen)
        let clampedBlur = min(max(blurStrength, 0), 1)
        currentBlurStrength = clampedBlur
        let authorized = syncAuthorizationState()
        if requestPermission {
            requestScreenRecordingIfNeeded()
        }
        let primaryDisplayID = NSScreen.screens.first.map { Self.displayID(of: $0) }
        let canCapture = authorized && displayID == primaryDisplayID
        let fallbackURL = NSWorkspace.shared.desktopImageURL(for: screen)
        let needsRefresh = canCapture
            || image == nil
            || fallbackURL != lastSourceURL
            || clampedBlur != lastBlurStrength
        if needsRefresh {
            refresh(completion: completion)
        } else {
            completion()
        }
    }

    private func updateScreen(_ screen: NSScreen) {
        let id = Self.displayID(of: screen)
        let changed = id != displayID || self.screen?.frame.size != screen.frame.size
        self.screen = screen
        self.displayID = id
        if changed {
            generation += 1
            lastSourceURL = nil
            lastFingerprint = nil
            lastCapturedWindowID = nil
        }
    }

    /// Called when the settings window appears or the app becomes active.
    /// If permission was granted in System Settings while this process was
    /// running, this picks it up without requiring a relaunch.
    func checkAuthorizationAndReloadIfNeeded() {
        let wasAuthorized = isScreenRecordingAuthorized
        let authorized = syncAuthorizationState()
        if authorized, !wasAuthorized {
            refresh(completion: nil)
        }
    }

    /// Explicit user action from the settings window.
    func requestScreenRecordingPermission() {
        hasRequestedPermission = true
        guard !CGPreflightScreenCaptureAccess() else {
            syncAuthorizationState()
            return
        }
        if Self.debugEnabled { Self.debugLog("user requested screen recording permission") }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let granted = CGRequestScreenCaptureAccess()
            DispatchQueue.main.async {
                if Self.debugEnabled {
                    Self.debugLog("permission request returned \(granted), preflight=\(CGPreflightScreenCaptureAccess())")
                }
                self?.checkAuthorizationAndReloadIfNeeded()
            }
        }
    }

    func openScreenRecordingSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    @discardableResult
    private func syncAuthorizationState() -> Bool {
        let authorized = CGPreflightScreenCaptureAccess()
        if isScreenRecordingAuthorized != authorized {
            isScreenRecordingAuthorized = authorized
        }
        return authorized
    }

    private func requestScreenRecordingIfNeeded() {
        guard !CommandLine.arguments.contains("--no-screen-recording-request") else { return }
        guard !CGPreflightScreenCaptureAccess() else { return }
        guard !hasRequestedThisLaunch else { return }
        hasRequestedThisLaunch = true
        hasRequestedPermission = true
        if Self.debugEnabled { Self.debugLog("automatic screen recording permission request") }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let granted = CGRequestScreenCaptureAccess()
            DispatchQueue.main.async {
                if Self.debugEnabled {
                    Self.debugLog("permission request returned \(granted), preflight=\(CGPreflightScreenCaptureAccess())")
                }
                self?.checkAuthorizationAndReloadIfNeeded()
            }
        }
    }

    private func refresh(completion: (() -> Void)?) {
        guard let screen else {
            completion?()
            return
        }
        if isRefreshing {
            needsAnotherRefresh = true
            if let completion {
                nextRefreshCompletions.append(completion)
            }
            return
        }
        if let completion {
            currentRefreshCompletions.append(completion)
        }
        currentRefreshCompletions.append(contentsOf: nextRefreshCompletions)
        nextRefreshCompletions.removeAll()
        syncAuthorizationState()

        let screenFrame = screen.frame
        let screenID = displayID
        let currentGeneration = generation
        let targetPixelSize = CGSize(
            width: max(1, Int(screenFrame.width * 0.5)),
            height: max(1, Int(screenFrame.height * 0.5))
        )
        let primaryDisplayID = NSScreen.screens.first.map { Self.displayID(of: $0) }
        let useCapture = CGPreflightScreenCaptureAccess() && screenID == primaryDisplayID
        let wallpaperURL = NSWorkspace.shared.desktopImageURL(for: screen)
        if Self.debugEnabled {
            Self.debugLog(
                "preflight=\(CGPreflightScreenCaptureAccess()) useCapture=\(useCapture) screenID=\(screenID.map(String.init) ?? "nil") primary=\(primaryDisplayID ?? 0) url=\(wallpaperURL?.path ?? "nil")"
            )
        }
        let previousFingerprint = lastFingerprint
        let previousWindowID = lastCapturedWindowID
        let blurStrength = currentBlurStrength
        let previousBlurStrength = lastBlurStrength
        let hadCapturedImage = isUsingCapturedWallpaper
        let hadImage = image != nil
        let screenBounds = Self.cgScreenBounds(for: screen)
        isRefreshing = true

        queue.async { [weak self] in
            guard let self else { return }

            var source: CGImage?
            var capturedWindowID: CGWindowID?
            var usedCapture = false
            if useCapture {
                var capture: (image: CGImage?, windowID: CGWindowID?) = (nil, nil)
                capture.image = Self.captureWallpaperWithScreenCaptureKit(
                    screenID: screenID ?? CGMainDisplayID(),
                    targetPixelSize: targetPixelSize
                )
                if capture.image == nil {
                    let legacyCapture = Self.captureDesktopWallpaper(
                        screenBounds: screenBounds,
                        preferredWindowID: previousWindowID
                    )
                    capture = legacyCapture
                }
                source = capture.image
                capturedWindowID = capture.windowID
                usedCapture = source != nil
                if Self.debugEnabled {
                    Self.debugLog(
                        "capture image=\(source != nil) window=\(capturedWindowID.map(String.init) ?? "nil")"
                    )
                }
            }
            // If a capture fails while the launcher is visible, keep the last
            // good captured wallpaper instead of replacing it with the system
            // wallpaper file (which is often just the default wallpaper).
            let allowFallback = !useCapture || !hadCapturedImage
            if source == nil, allowFallback, let url = wallpaperURL {
                let maxPixel = max(Int(targetPixelSize.width), Int(targetPixelSize.height))
                source = Self.loadWallpaperFallback(url: url, maxPixel: maxPixel)
                if Self.debugEnabled {
                    Self.debugLog("fallback file image=\(source != nil)")
                }
            } else if source == nil, Self.debugEnabled {
                Self.debugLog("capture failed; keeping previous captured wallpaper")
            }

            guard let source else {
                DispatchQueue.main.async {
                    self.isRefreshing = false
                    self.completeCurrentRefresh()
                }
                return
            }

            let fingerprint = Self.fingerprint(of: source)
            if fingerprint == previousFingerprint,
               blurStrength == previousBlurStrength,
               hadImage {
                DispatchQueue.main.async {
                    self.isRefreshing = false
                    if currentGeneration == self.generation {
                        if usedCapture, let capturedWindowID {
                            self.lastCapturedWindowID = capturedWindowID
                        }
                        self.isUsingCapturedWallpaper = usedCapture
                        self.lastSourceURL = usedCapture ? nil : wallpaperURL
                        self.lastBlurStrength = blurStrength
                    }
                    self.completeCurrentRefresh()
                }
                return
            }

            let blurred = Self.makeBlurredImage(
                from: source,
                targetPixelSize: targetPixelSize,
                blurStrength: blurStrength
            )
            DispatchQueue.main.async {
                self.isRefreshing = false
                if currentGeneration == self.generation, let blurred {
                    self.image = NSImage(
                        cgImage: blurred,
                        size: NSSize(width: screenFrame.width, height: screenFrame.height)
                    )
                    self.lastFingerprint = fingerprint
                    self.lastSourceURL = usedCapture ? nil : wallpaperURL
                    self.lastBlurStrength = blurStrength
                    self.isUsingCapturedWallpaper = usedCapture
                    if usedCapture, let capturedWindowID {
                        self.lastCapturedWindowID = capturedWindowID
                    }
                }
                self.completeCurrentRefresh()
            }
        }
    }

    private func completeCurrentRefresh() {
        isRefreshing = false
        currentRefreshCompletions.append(contentsOf: nextRefreshCompletions)
        nextRefreshCompletions.removeAll()
        if needsAnotherRefresh {
            needsAnotherRefresh = false
            refresh(completion: nil)
            return
        }
        let completions = currentRefreshCompletions
        currentRefreshCompletions.removeAll()
        for completion in completions {
            completion()
        }
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Converts the Cocoa (bottom-left) screen frame into the top-left global
    /// coordinate space used by CGWindowList window bounds.
    private static func cgScreenBounds(for screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        return CGRect(
            x: screen.frame.minX,
            y: primaryHeight - screen.frame.maxY,
            width: screen.frame.width,
            height: screen.frame.height
        )
    }

    private static func loadWallpaperFallback(url: URL, maxPixel: Int) -> CGImage? {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue {
                if let still = stillImageFile(inDirectory: url), let image = loadImageFile(url: still, maxPixel: maxPixel) {
                    return image
                }
                if let video = videoFile(inDirectory: url), let image = extractVideoFrame(url: video, maxPixel: maxPixel) {
                    return image
                }
                return nil
            }
        }

        if url.pathExtension.lowercased() == "madesktop",
           let descriptor = NSDictionary(contentsOf: url),
           let thumbnailPath = descriptor["thumbnailPath"] as? String {
            let thumbnail = URL(fileURLWithPath: thumbnailPath)
            if let image = loadImageFile(url: thumbnail, maxPixel: maxPixel) {
                return image
            }
        }

        if let image = loadImageFile(url: url, maxPixel: maxPixel) {
            return image
        }

        if videoExtensions.contains(url.pathExtension.lowercased()) {
            return extractVideoFrame(url: url, maxPixel: maxPixel)
        }
        return nil
    }

    private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "hevc"]
    private static let imageExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png", "tiff", "tif", "webp"]

    private static func stillImageFile(inDirectory directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return nil }
        for case let url as URL in enumerator {
            if imageExtensions.contains(url.pathExtension.lowercased()) {
                return url
            }
        }
        return nil
    }

    private static func videoFile(inDirectory directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return nil }
        for case let url as URL in enumerator {
            if videoExtensions.contains(url.pathExtension.lowercased()) {
                return url
            }
        }
        return nil
    }

    private static func loadImageFile(url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Dynamic/desktop-picture wallpapers can be video files. ImageIO cannot
    /// decode those, so grab a frame with AVFoundation instead.
    private static func extractVideoFrame(url: URL, maxPixel: Int) -> CGImage? {
        final class ResultBox: @unchecked Sendable {
            var image: CGImage?
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        Task.detached(priority: .utility) {
            defer { semaphore.signal() }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
            do {
                let result = try await generator.image(
                    at: CMTime(seconds: 1, preferredTimescale: 600)
                )
                box.image = result.image
            } catch {
                box.image = nil
            }
        }
        _ = semaphore.wait(timeout: .now() + 4)
        return box.image
    }

    private static func makeBlurredImage(
        from source: CGImage,
        targetPixelSize: CGSize,
        blurStrength: Double
    ) -> CGImage? {
        let width = max(1, Int(targetPixelSize.width))
        let height = max(1, Int(targetPixelSize.height))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bytesPerRow = width * 4
        let totalBytes = bytesPerRow * height
        let sourceBuffer = UnsafeMutableRawPointer.allocate(byteCount: totalBytes, alignment: 16)
        let destinationBuffer = UnsafeMutableRawPointer.allocate(byteCount: totalBytes, alignment: 16)
        defer {
            sourceBuffer.deallocate()
            destinationBuffer.deallocate()
        }
        guard let context = CGContext(
            data: sourceBuffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let sourceSize = CGSize(width: source.width, height: source.height)
        let scale = max(CGFloat(width) / sourceSize.width, CGFloat(height) / sourceSize.height)
        let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let drawRect = CGRect(
            x: (CGFloat(width) - drawSize.width) / 2,
            y: (CGFloat(height) - drawSize.height) / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        context.draw(source, in: drawRect)

        var sourceImage = vImage_Buffer(
            data: sourceBuffer,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: bytesPerRow
        )
        var destinationImage = vImage_Buffer(
            data: destinationBuffer,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: bytesPerRow
        )
        let background: [UInt8] = [4, 4, 5, 255]
        let kernel = blurKernel(for: blurStrength)
        var blurSucceeded = true
        if kernel > 1 {
            for _ in 0..<3 {
                let error = vImageBoxConvolve_ARGB8888(
                    &sourceImage,
                    &destinationImage,
                    nil,
                    0,
                    0,
                    kernel,
                    kernel,
                    background,
                    vImage_Flags(kvImageEdgeExtend)
                )
                if error != kvImageNoError {
                    blurSucceeded = false
                    break
                }
                swap(&sourceImage, &destinationImage)
            }
        }

        let finalPointer: UnsafeMutableRawPointer
        if blurSucceeded, let dataPointer = sourceImage.data {
            finalPointer = dataPointer
        } else {
            finalPointer = sourceBuffer
        }
        let data = Data(bytes: finalPointer, count: totalBytes)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    /// 0 = no blur, 100% = the original heavy blur (kernel 41, three passes).
    private static func blurKernel(for strength: Double) -> UInt32 {
        let clamped = min(max(strength, 0), 1)
        let raw = 1 + Int((clamped * 40).rounded())
        return UInt32(raw % 2 == 0 ? raw + 1 : raw)
    }

    private static func fingerprint(of image: CGImage) -> UInt64 {
        let size = 16
        var data = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(
            data: &data,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return hash
    }

    struct DesktopWallpaperCandidate: Equatable {
        let windowID: CGWindowID
        let layer: Int
        let ownerName: String
    }

    /// Filters the window list to desktop-level wallpaper candidates and puts
    /// a previously used window first only when it still satisfies every
    /// condition. A recycled window ID can therefore never bypass the
    /// layer/coverage/owner checks.
    static func orderedDesktopWallpaperCandidates(
        from windowList: [[String: Any]],
        screenBounds: CGRect,
        ownPID: pid_t,
        desktopLevel: Int,
        preferredWindowID: CGWindowID?
    ) -> [DesktopWallpaperCandidate] {
        var candidates: [DesktopWallpaperCandidate] = []
        for info in windowList {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID != ownPID,
                  let ownerName = info[kCGWindowOwnerName as String] as? String,
                  ownerName != "访达",
                  ownerName != "Finder",
                  let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer <= desktopLevel,
                  let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  alpha > 0.5,
                  let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let boundsInfo = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (boundsInfo["X"] as? NSNumber)?.doubleValue,
                  let y = (boundsInfo["Y"] as? NSNumber)?.doubleValue,
                  let width = (boundsInfo["Width"] as? NSNumber)?.doubleValue,
                  let height = (boundsInfo["Height"] as? NSNumber)?.doubleValue
            else { continue }
            let bounds = CGRect(x: x, y: y, width: width, height: height)
            let intersection = bounds.intersection(screenBounds)
            let coverage = (intersection.width * intersection.height)
                / max(screenBounds.width * screenBounds.height, 1)
            guard coverage >= 0.5 else { continue }
            candidates.append(
                DesktopWallpaperCandidate(
                    windowID: number,
                    layer: layer,
                    ownerName: ownerName
                )
            )
        }

        candidates.sort { $0.layer > $1.layer }
        if let preferredWindowID,
           let index = candidates.firstIndex(where: { $0.windowID == preferredWindowID }) {
            let preferred = candidates.remove(at: index)
            candidates.insert(preferred, at: 0)
        }
        return candidates
    }

    private static func captureDesktopWallpaper(
        screenBounds: CGRect,
        preferredWindowID: CGWindowID?
    ) -> (image: CGImage?, windowID: CGWindowID?) {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly],
            kCGNullWindowID
        ) as? [[String: Any]] else { return (nil, nil) }

        let candidates = orderedDesktopWallpaperCandidates(
            from: windows,
            screenBounds: screenBounds,
            ownPID: getpid(),
            desktopLevel: Int(CGWindowLevelForKey(.desktopWindow)),
            preferredWindowID: preferredWindowID
        )
        if debugEnabled {
            debugLog(
                "candidates=\(candidates.map { "\($0.windowID)@\($0.layer):\($0.ownerName)" }.joined(separator: ","))"
            )
        }
        for candidate in candidates {
            guard let image = captureWindow(id: candidate.windowID) else { continue }
            if !isFlat(image) {
                return (image, candidate.windowID)
            }
            if debugEnabled {
                debugLog("window \(candidate.windowID) flat")
            }
        }
        return (nil, nil)
    }

    private static func captureWindow(id: CGWindowID) -> CGImage? {
        guard let function = windowImageFunction,
              let imageRef = function(
                  .null,
                  CGWindowListOption.optionIncludingWindow.rawValue,
                  id,
                  CGWindowImageOption.boundsIgnoreFraming
                      .union(.nominalResolution)
                      .rawValue
              )
        else { return nil }
        return imageRef.takeRetainedValue()
    }

    /// ScreenCaptureKit fallback for when the deprecated
    /// CGWindowListCreateImage path is unavailable. Only the wallpaper window
    /// is captured (Finder's desktop icon window and the Dock are skipped).
    private static func captureWallpaperWithScreenCaptureKit(
        screenID: CGDirectDisplayID,
        targetPixelSize: CGSize
    ) -> CGImage? {
        let box = ScreenCaptureKitBox()
        let contentSemaphore = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
            box.content = content
            if let error {
                box.error = error.localizedDescription
            }
            contentSemaphore.signal()
        }
        guard contentSemaphore.wait(timeout: .now() + 8) == .success else {
            if debugEnabled { debugLog("sck content timeout") }
            return nil
        }
        guard let content = box.content else {
            if debugEnabled { debugLog("sck content error=\(box.error ?? "nil")") }
            return nil
        }
        guard let display = content.displays.first(where: { $0.displayID == screenID }) else {
            if debugEnabled { debugLog("sck display missing") }
            return nil
        }

        let candidates = content.windows.filter { window in
            guard window.windowLayer < 0 else { return false }
            let bundle = window.owningApplication?.bundleIdentifier ?? ""
            let name = window.owningApplication?.applicationName ?? ""
            if bundle == "com.apple.finder" || bundle == "com.apple.dock" {
                return false
            }
            if name == "Finder" || name == "访达" || name == "Dock" {
                return false
            }
            return window.frame.width >= display.frame.width * 0.9
                && window.frame.height >= display.frame.height * 0.9
        }.sorted { $0.windowLayer > $1.windowLayer }

        if debugEnabled {
            let summary = candidates.map {
                "\($0.windowID)@\($0.windowLayer):\($0.owningApplication?.applicationName ?? "nil")"
            }
            debugLog("sck candidates=\(summary.joined(separator: ","))")
        }

        for window in candidates {
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let configuration = SCStreamConfiguration()
            configuration.width = max(1, Int(targetPixelSize.width))
            configuration.height = max(1, Int(targetPixelSize.height))
            configuration.showsCursor = false
            box.image = nil
            let imageSemaphore = DispatchSemaphore(value: 0)
            SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            ) { image, error in
                box.image = image
                if let error {
                    box.error = error.localizedDescription
                }
                imageSemaphore.signal()
            }
            guard imageSemaphore.wait(timeout: .now() + 8) == .success,
                  let image = box.image,
                  !isFlat(image)
            else {
                if debugEnabled {
                    debugLog("sck capture failed for \(window.windowID): \(box.error ?? "flat")")
                }
                continue
            }
            if debugEnabled {
                debugLog("sck captured window=\(window.windowID)")
            }
            return image
        }
        return nil
    }

    /// Screen capture returns a flat placeholder when permission is missing
    /// or when a window has no visible content. Treat those as invalid so the
    /// wallpaper file fallback can take over.
    private static func isFlat(_ image: CGImage) -> Bool {
        let size = 24
        var data = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(
            data: &data,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return true }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        var minSum = 765
        var maxSum = 0
        for index in stride(from: 0, to: data.count, by: 4) {
            let sum = Int(data[index]) + Int(data[index + 1]) + Int(data[index + 2])
            minSum = min(minSum, sum)
            maxSum = max(maxSum, sum)
        }
        return maxSum - minSum < 12
    }
}

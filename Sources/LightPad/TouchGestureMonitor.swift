import CoreFoundation
import CoreGraphics
import Darwin
import Foundation

/// Touch data as delivered by the private `MultitouchSupport` framework.
/// Layout matches the framework's `MTTouch` (96 bytes on both Intel and Apple
/// Silicon); only `normalizedX/Y` are needed for pinch detection.
struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var identifier: Int32
    var state: Int32
    var fingerNumber: Int32
    var unknown0: Int32
    var normalizedX: Float
    var normalizedY: Float
    var normalizedVelocityX: Float
    var normalizedVelocityY: Float
    var size: Float
    var unknown1: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var mmX: Float
    var mmY: Float
    var mmVelocityX: Float
    var mmVelocityY: Float
    var unknown2a: Int32
    var unknown2b: Int32
    var unknown3: Float
}

enum TouchPinchPhase {
    /// Positive means fingers are closing in (showing the launcher); negative
    /// means fingers are spreading apart (hiding the launcher).
    case changed(pinch: CGFloat)
    case ended(pinch: CGFloat)
}

/// Reads raw four-finger trackpad touches so the launcher can follow a pinch
/// gesture before the system has decided what the gesture means. This uses the
/// private MultitouchSupport framework via `dlsym`; it does not require
/// accessibility or screen-recording permission.
final class TouchGestureMonitor {
    static let shared = TouchGestureMonitor()

    var onPhase: ((TouchPinchPhase) -> Void)?

    private typealias ContactCallback = @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutableRawPointer?,
        Int32,
        Double,
        Int32,
        UnsafeMutableRawPointer?
    ) -> Int32
    private typealias CreateListFunction = @convention(c) () -> Unmanaged<CFArray>?
    private typealias RegisterFunction = @convention(c) (
        UnsafeMutableRawPointer,
        ContactCallback?,
        UnsafeMutableRawPointer?
    ) -> Void
    private typealias StartFunction = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    private typealias StopFunction = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var deviceList: CFArray?
    private var devices: [UnsafeMutableRawPointer] = []
    private var stopFunction: StopFunction?
    private var started = false

    private var isTracking = false
    private var initialRadius: CGFloat = 0
    private var allowsInward = false
    private var lastPinch: CGFloat = 0

    private init() {}

    func start(onPhase: @escaping (TouchPinchPhase) -> Void) {
        self.onPhase = onPhase
        guard !started else { return }

        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
            RTLD_LAZY
        ) else {
            NSLog("LightPad: MultitouchSupport framework unavailable")
            return
        }
        frameworkHandle = handle

        guard let listSymbol = dlsym(handle, "MTDeviceCreateList"),
              let registerSymbol = dlsym(handle, "MTRegisterContactFrameCallbackWithRefcon"),
              let startSymbol = dlsym(handle, "MTDeviceStart")
        else {
            NSLog("LightPad: MultitouchSupport symbols unavailable")
            return
        }

        let createList = unsafeBitCast(listSymbol, to: CreateListFunction.self)
        let register = unsafeBitCast(registerSymbol, to: RegisterFunction.self)
        let startDevice = unsafeBitCast(startSymbol, to: StartFunction.self)
        stopFunction = dlsym(handle, "MTDeviceStop").map {
            unsafeBitCast($0, to: StopFunction.self)
        }

        guard let list = createList()?.takeRetainedValue() else {
            NSLog("LightPad: no multitouch devices found")
            return
        }
        deviceList = list

        let count = CFArrayGetCount(list)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            devices.append(device)
            register(device, touchFrameCallback, nil)
            startDevice(device, 0)
        }
        started = !devices.isEmpty
        if started {
            NSLog("LightPad: multitouch gesture monitor started on \(devices.count) device(s)")
        }
    }

    func stop() {
        guard started else { return }
        for device in devices {
            stopFunction?(device, 0)
        }
        devices.removeAll()
        started = false
    }

    fileprivate func process(touches: UnsafeMutableRawPointer?, count: Int32) {
        guard count == 4, let rawTouches = touches else {
            if isTracking {
                let pinch = lastPinch
                isTracking = false
                initialRadius = 0
                allowsInward = false
                lastPinch = 0
                DispatchQueue.main.async { [weak self] in
                    self?.onPhase?(.ended(pinch: pinch))
                }
            }
            return
        }
        let touches = rawTouches.assumingMemoryBound(to: MTTouch.self)

        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for index in 0..<4 {
            let touch = touches[index]
            sumX += CGFloat(touch.normalizedX)
            sumY += CGFloat(touch.normalizedY)
        }
        let centerX = sumX / 4
        let centerY = sumY / 4

        var radiusSum: CGFloat = 0
        for index in 0..<4 {
            let touch = touches[index]
            let dx = CGFloat(touch.normalizedX) - centerX
            let dy = CGFloat(touch.normalizedY) - centerY
            radiusSum += sqrt(dx * dx + dy * dy)
        }
        let radius = radiusSum / 4

        if !isTracking {
            // The first frame only records the starting spread. A very small
            // starting spread can still be used for the four-finger spread
            // gesture, but it should not be treated as a pinch-in start.
            guard radius > 0.005 else { return }
            isTracking = true
            initialRadius = radius
            allowsInward = radius >= 0.065
            lastPinch = 0
            return
        }

        guard initialRadius > 0.0001 else { return }
        let denominator = max(initialRadius * 0.55, 0.075)
        var pinch = (initialRadius - radius) / denominator
        if pinch > 0, !allowsInward {
            pinch = 0
        }
        let clamped = max(-1, min(1, pinch))
        lastPinch = clamped
        DispatchQueue.main.async { [weak self] in
            self?.onPhase?(.changed(pinch: clamped))
        }
    }
}

private func touchFrameCallback(
    _ device: UnsafeMutableRawPointer?,
    _ touches: UnsafeMutableRawPointer?,
    _ count: Int32,
    _ timestamp: Double,
    _ frame: Int32,
    _ refcon: UnsafeMutableRawPointer?
) -> Int32 {
    TouchGestureMonitor.shared.process(touches: touches, count: count)
    return 0
}

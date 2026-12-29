import Foundation
import CoreGraphics
import TrackpadGesturesCore

enum BrightnessStatus: Equatable {
    case available
    case unavailable(String)

    var description: String {
        switch self {
        case .available:
            return "Brightness: Built-in Display"
        case .unavailable(let reason):
            return "Brightness: \(reason)"
        }
    }
}

final class BrightnessController {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeBrightnessFn = @convention(c) (CGDirectDisplayID) -> UInt8

    private let frameworkPath = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private var handle: UnsafeMutableRawPointer?

    private var fnGetBrightness: GetBrightnessFn?
    private var fnSetBrightness: SetBrightnessFn?
    private var fnCanChangeBrightness: CanChangeBrightnessFn?
    private var symbolError: String?
    private var accumulator = LevelAccumulator()
    private var activeDisplayID: CGDirectDisplayID?

    var onStatusChanged: ((BrightnessStatus) -> Void)?

    private(set) var status: BrightnessStatus = .unavailable("Checking...") {
        didSet {
            if status != oldValue {
                onStatusChanged?(status)
            }
        }
    }

    init() {
        loadSymbols()
        refreshStatus()
    }

    deinit {
        if let handle = handle {
            dlclose(handle)
        }
    }

    private func loadSymbols() {
        guard let h = dlopen(frameworkPath, RTLD_LAZY) else {
            symbolError = "DisplayServices unavailable"
            return
        }
        handle = h
        fnGetBrightness = resolve("DisplayServicesGetBrightness", in: h)
        fnSetBrightness = resolve("DisplayServicesSetBrightness", in: h)
        fnCanChangeBrightness = resolve("DisplayServicesCanChangeBrightness", in: h)

        if fnGetBrightness == nil || fnSetBrightness == nil {
            symbolError = "DisplayServices symbols missing"
        }
    }

    private func resolve<T>(_ name: String, in handle: UnsafeMutableRawPointer) -> T? {
        guard let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    func discardRunningTarget() {
        accumulator.reset()
        activeDisplayID = nil
    }

    func refreshStatus() {
        if let symbolError = symbolError {
            status = .unavailable(symbolError)
            return
        }
        guard let displayID = builtInDisplayID() else {
            status = .unavailable("Built-in display offline")
            return
        }
        if let canChange = fnCanChangeBrightness, canChange(displayID) == 0 {
            status = .unavailable("Display brightness not adjustable")
            return
        }
        status = .available
    }

    @discardableResult
    func adjustBrightness(by delta: Double) -> Double? {
        guard symbolError == nil,
              let getBrightness = fnGetBrightness,
              let setBrightness = fnSetBrightness else {
            discardRunningTarget()
            refreshStatus()
            return nil
        }
        guard let displayID = builtInDisplayID() else {
            discardRunningTarget()
            refreshStatus()
            return nil
        }
        if let canChange = fnCanChangeBrightness, canChange(displayID) == 0 {
            discardRunningTarget()
            refreshStatus()
            return nil
        }

        if activeDisplayID != displayID {
            accumulator.reset()
            activeDisplayID = displayID
        }

        guard let nextLevel = accumulator.apply(delta: delta, readInitial: {
            var current: Float = 0
            guard getBrightness(displayID, &current) == 0 else {
                status = .unavailable("Failed to read brightness")
                return nil
            }
            return Double(current)
        }) else {
            return nil
        }

        let err = setBrightness(displayID, Float(nextLevel))
        if err != 0 {
            status = .unavailable("Failed to set brightness (err \(err))")
            return nil
        }
        status = .available
        return nextLevel
    }

    private func builtInDisplayID() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            return nil
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else {
            return nil
        }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}

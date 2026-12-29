import Foundation
import CMultitouchBridge
import TrackpadGesturesCore

enum MultitouchStatus: Equatable {
    case active(deviceName: String)
    case unavailable(String)

    var description: String {
        switch self {
        case .active(let name):
            return "Trackpad: \(name)"
        case .unavailable(let reason):
            return "Trackpad: \(reason)"
        }
    }
}

private let multitouchFrameCallback: MTContactCallbackFunction = { _, touches, count, _, _ in
    var samples: [TouchSample] = []
    if let touches = touches, count > 0 {
        let safeCount = min(Int(count), 64)
        samples.reserveCapacity(safeCount)
        let buffer = UnsafeBufferPointer(start: touches, count: safeCount)
        for touch in buffer {
            samples.append(TouchSample(
                id: Int(touch.identifier),
                phase: TouchPhase(rawState: touch.state),
                x: Double(touch.normalizedVector.position.x),
                y: Double(touch.normalizedVector.position.y),
                size: Double(touch.size),
                majorAxis: Double(touch.majorAxis)
            ))
        }
    }
    DispatchQueue.main.async {
        MultitouchBridge.activeInstance?.handleSamplesOnMain(samples)
    }
    return 0
}

final class MultitouchBridge {
    fileprivate static weak var activeInstance: MultitouchBridge?

    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTRegisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallbackFunction) -> Void
    private typealias MTUnregisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallbackFunction) -> Void
    private typealias MTDeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Int32
    private typealias MTDeviceStopFn = @convention(c) (MTDeviceRef) -> Int32
    private typealias MTDeviceBoolFn = @convention(c) (MTDeviceRef) -> UInt8

    private let frameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
    private var handle: UnsafeMutableRawPointer?

    private var fnCreateList: MTDeviceCreateListFn?
    private var fnRegisterCallback: MTRegisterCallbackFn?
    private var fnUnregisterCallback: MTUnregisterCallbackFn?
    private var fnStart: MTDeviceStartFn?
    private var fnStop: MTDeviceStopFn?
    private var fnIsBuiltIn: MTDeviceBoolFn?
    private var fnIsOpaqueSurface: MTDeviceBoolFn?
    private var fnIsRunning: MTDeviceBoolFn?

    private var retainedDeviceList: CFArray?
    private var activeDevice: MTDeviceRef?
    private var isRunning = false
    private var isCallbackRegistered = false
    private var symbolsError: String?

    var onSamples: (([TouchSample]) -> Void)?
    var onStatusChanged: ((MultitouchStatus) -> Void)?

    private(set) var status: MultitouchStatus = .unavailable("Not started") {
        didSet {
            if status != oldValue {
                onStatusChanged?(status)
            }
        }
    }

    init() {
        loadSymbols()
    }

    deinit {
        stop()
        if let handle = handle {
            dlclose(handle)
        }
    }

    private func loadSymbols() {
        guard let h = dlopen(frameworkPath, RTLD_LAZY) else {
            symbolsError = "MultitouchSupport framework unavailable"
            status = .unavailable(symbolsError!)
            return
        }
        handle = h

        fnCreateList = resolve("MTDeviceCreateList", in: h)
        fnRegisterCallback = resolve("MTRegisterContactFrameCallback", in: h)
        fnUnregisterCallback = resolve("MTUnregisterContactFrameCallback", in: h)
        fnStart = resolve("MTDeviceStart", in: h)
        fnStop = resolve("MTDeviceStop", in: h)
        fnIsBuiltIn = resolve("MTDeviceIsBuiltIn", in: h)
        fnIsOpaqueSurface = resolve("MTDeviceIsOpaqueSurface", in: h)
        fnIsRunning = resolve("MTDeviceIsRunning", in: h)

        if fnCreateList == nil || fnRegisterCallback == nil || fnUnregisterCallback == nil || fnStart == nil || fnStop == nil {
            symbolsError = "Required MultitouchSupport symbols missing"
            status = .unavailable(symbolsError!)
        }
    }

    private func resolve<T>(_ name: String, in handle: UnsafeMutableRawPointer) -> T? {
        guard let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    @discardableResult
    func start() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        stop()

        if let symbolsError = symbolsError {
            status = .unavailable(symbolsError)
            return false
        }

        guard let createList = fnCreateList,
              let registerCallback = fnRegisterCallback,
              let startDevice = fnStart else {
            status = .unavailable("MultitouchSupport symbols missing")
            return false
        }

        guard let listUnmanaged = createList() else {
            status = .unavailable("No multitouch devices found")
            return false
        }
        let list = listUnmanaged.takeRetainedValue()
        let count = CFArrayGetCount(list)
        guard count > 0 else {
            status = .unavailable("Built-in trackpad not found")
            return false
        }

        guard let chosen = selectBuiltInTrackpad(from: list, count: count) else {
            status = .unavailable("Built-in trackpad unavailable")
            return false
        }

        retainedDeviceList = list
        activeDevice = chosen
        MultitouchBridge.activeInstance = self

        registerCallback(chosen, multitouchFrameCallback)
        isCallbackRegistered = true

        let startResult = startDevice(chosen, 0)
        if startResult != 0 {
            stop()
            status = .unavailable("Failed to start trackpad (err \(startResult))")
            return false
        }

        isRunning = true
        status = .active(deviceName: "Built-in Trackpad")
        return true
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        isRunning = false
        if MultitouchBridge.activeInstance === self {
            MultitouchBridge.activeInstance = nil
        }

        if let device = activeDevice {
            if isCallbackRegistered {
                fnUnregisterCallback?(device, multitouchFrameCallback)
                isCallbackRegistered = false
            }
            _ = fnStop?(device)
        }
        activeDevice = nil
        retainedDeviceList = nil
    }

    func checkHealth() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isRunning, let device = activeDevice else { return false }
        if let isRunningFn = fnIsRunning, isRunningFn(device) == 0 {
            stop()
            status = .unavailable("Built-in trackpad disconnected")
            return false
        }
        return true
    }

    private func selectBuiltInTrackpad(from list: CFArray, count: CFIndex) -> MTDeviceRef? {
        var candidates: [MTDeviceRef] = []
        for index in 0..<count {
            if let raw = CFArrayGetValueAtIndex(list, index) {
                candidates.append(raw)
            }
        }
        guard !candidates.isEmpty else { return nil }

        if let isBuiltIn = fnIsBuiltIn {
            let builtInDevices = candidates.filter { isBuiltIn($0) != 0 }
            if let isOpaque = fnIsOpaqueSurface {
                if let nonOpaque = builtInDevices.first(where: { isOpaque($0) == 0 }) {
                    return nonOpaque
                }
            }
            if let firstBuiltIn = builtInDevices.first {
                return firstBuiltIn
            }
            return nil
        }

        // Fallback if MTDeviceIsBuiltIn is unavailable: only guess if unambiguous.
        if candidates.count == 1 {
            return candidates[0]
        }
        if let isOpaque = fnIsOpaqueSurface {
            let nonOpaque = candidates.filter { isOpaque($0) == 0 }
            if nonOpaque.count == 1 {
                return nonOpaque[0]
            }
        }
        return nil
    }

    fileprivate func handleSamplesOnMain(_ samples: [TouchSample]) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isRunning else { return }
        onSamples?(samples)
    }
}

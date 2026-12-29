import Foundation
import ApplicationServices
import CoreGraphics

enum EventTapStatus: Equatable {
    case ready
    case permissionDenied
    case failed(String)

    var description: String {
        switch self {
        case .ready:
            return "Input Tap: Active (Accessibility granted)"
        case .permissionDenied:
            return "Accessibility: Required — gestures disabled"
        case .failed(let reason):
            return "Input Tap: \(reason) — gestures disabled"
        }
    }
}

private let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo = userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let monitor = Unmanaged<EventTapMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    return monitor.handleEvent(type: type, event: event)
}

final class EventTapMonitor {
    static let syntheticEventUserData: Int64 = 0x5447_5F53_4545_4B

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private(set) var isCommandDown: Bool = false
    private(set) var shouldSwallowPointerEvents: Bool = false
    private var isPointerDecoupled: Bool = false

    var onCommandChanged: ((Bool) -> Void)?
    var onCancelInput: (() -> Void)?
    var onTapInterrupted: (() -> Void)?
    var onStatusChanged: ((EventTapStatus) -> Void)?

    private(set) var status: EventTapStatus = .permissionDenied {
        didSet {
            if status != oldValue {
                onStatusChanged?(status)
            }
        }
    }

    var isReady: Bool {
        status == .ready && tap != nil
    }

    deinit {
        ensurePointerReleased()
        stop()
    }

    @discardableResult
    func start(promptForPermission: Bool) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        if tap != nil {
            return true
        }

        let trusted: Bool
        if promptForPermission {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let options = [key: true] as CFDictionary
            trusted = AXIsProcessTrustedWithOptions(options)
        } else {
            trusted = AXIsProcessTrusted()
        }

        guard trusted else {
            status = .permissionDenied
            return false
        }

        let eventTypes: [CGEventType] = [
            .keyDown,
            .leftMouseDown,
            .rightMouseDown,
            .otherMouseDown,
            .flagsChanged,
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged
        ]
        var mask: CGEventMask = 0
        for eventType in eventTypes {
            mask |= (1 << eventType.rawValue)
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let createdTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: eventTapCallback,
            userInfo: selfPtr
        ) else {
            status = .failed("Failed to create CGEventTap")
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdTap, 0) else {
            CFMachPortInvalidate(createdTap)
            status = .failed("Failed to create run loop source")
            return false
        }

        tap = createdTap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: createdTap, enable: true)

        isCommandDown = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
        status = .ready
        return true
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        ensurePointerReleased()
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        isCommandDown = false
    }

    func setPointerFrozen(_ frozen: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        shouldSwallowPointerEvents = frozen
        if frozen != isPointerDecoupled {
            CGAssociateMouseAndMouseCursorPosition(frozen ? boolean_t(0) : boolean_t(1))
            isPointerDecoupled = frozen
        }
    }

    func ensurePointerReleased() {
        shouldSwallowPointerEvents = false
        isPointerDecoupled = false
        CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
    }

    fileprivate func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            ensurePointerReleased()
            onTapInterrupted?()
            guard AXIsProcessTrusted() else {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.stop()
                    self.status = .permissionDenied
                }
                return Unmanaged.passUnretained(event)
            }
            if let tap = tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventUserData {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .flagsChanged:
            let cmd = event.flags.contains(.maskCommand)
            if cmd != isCommandDown {
                isCommandDown = cmd
                onCommandChanged?(cmd)
            }
            return Unmanaged.passUnretained(event)

        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown:
            onCancelInput?()
            return Unmanaged.passUnretained(event)

        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if shouldSwallowPointerEvents {
                return nil
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }
}

final class SeekKeyPoster {
    private let source = CGEventSource(stateID: .privateState)
    private var tokens: Double = 3.0
    private let maxTokens: Double = 3.0
    private let refillRatePerSecond: Double = 24.0
    private var lastUpdateTime: TimeInterval = ProcessInfo.processInfo.systemUptime

    init() {
        source?.userData = EventTapMonitor.syntheticEventUserData
    }

    func reset() {
        tokens = maxTokens
        lastUpdateTime = ProcessInfo.processInfo.systemUptime
    }

    /// Synchronously posts up to the rate-limited number of Right/Left Arrow key events
    /// with NO modifier flags, returning the signed step count actually posted.
    func postSteps(_ requestedSteps: Int) -> Int {
        guard requestedSteps != 0 else { return 0 }

        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = max(0, now - lastUpdateTime)
        lastUpdateTime = now
        tokens = min(maxTokens, tokens + elapsed * refillRatePerSecond)

        let desiredCount = abs(requestedSteps)
        let allowedCount = min(desiredCount, Int(tokens.rounded(.down)))
        guard allowedCount > 0 else { return 0 }
        tokens -= Double(allowedCount)

        let keyCode: CGKeyCode = requestedSteps > 0 ? 0x7C : 0x7B // Right Arrow : Left Arrow
        for _ in 0..<allowedCount {
            postArrowKey(keyCode: keyCode)
        }
        return requestedSteps > 0 ? allowedCount : -allowedCount
    }

    private func postArrowKey(keyCode: CGKeyCode) {
        let src = source ?? CGEventSource(stateID: .privateState)
        src?.userData = EventTapMonitor.syntheticEventUserData
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: isDown) else {
                continue
            }
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: EventTapMonitor.syntheticEventUserData)
            event.post(tap: .cgSessionEventTap)
        }
    }
}

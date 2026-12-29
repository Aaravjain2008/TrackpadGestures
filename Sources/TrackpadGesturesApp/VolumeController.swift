import Foundation
import CoreAudio
import TrackpadGesturesCore

enum VolumeStatus: Equatable {
    case available(deviceName: String)
    case unavailable(String)

    var description: String {
        switch self {
        case .available(let name):
            return "Volume: \(name)"
        case .unavailable(let reason):
            return "Volume: \(reason)"
        }
    }
}

final class VolumeController {
    private struct GestureAudioCache {
        let deviceID: AudioObjectID
        let volumeElements: [AudioObjectPropertyElement]
        var pendingUnmuteElements: [AudioObjectPropertyElement]
    }

    private struct PendingVolumeWrite {
        let deviceID: AudioObjectID
        let volumeElements: [AudioObjectPropertyElement]
        let scalar: Float32
        let unmuteElements: [AudioObjectPropertyElement]
    }

    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var accumulator = LevelAccumulator()
    private var gestureCache: GestureAudioCache?

    private let writeQueue = DispatchQueue(label: "com.local.TrackpadGestures.VolumeWrite", qos: .userInteractive)
    private let pendingLock = NSLock()
    private var pendingOrder: [AudioObjectID] = []
    private var pendingByDevice: [AudioObjectID: PendingVolumeWrite] = [:]
    private var isWriteInFlight = false

    var onStatusChanged: ((VolumeStatus) -> Void)?

    private(set) var status: VolumeStatus = .unavailable("Checking...") {
        didSet {
            if status != oldValue {
                onStatusChanged?(status)
            }
        }
    }

    init() {
        registerDefaultDeviceListener()
        refreshStatus()
    }

    deinit {
        if let block = defaultDeviceListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                DispatchQueue.main,
                block
            )
        }
    }

    func discardRunningTarget() {
        dispatchPrecondition(condition: .onQueue(.main))
        accumulator.reset()
        gestureCache = nil
    }

    func refreshStatus() {
        guard let deviceID = defaultOutputDeviceID() else {
            status = .unavailable("No output device")
            return
        }
        let name = deviceName(for: deviceID) ?? "Output Device"
        if settableElements(for: deviceID).isEmpty {
            status = .unavailable("\(name) (no volume control)")
        } else {
            status = .available(deviceName: name)
        }
    }

    func currentVolume() -> Double? {
        guard let deviceID = defaultOutputDeviceID() else { return nil }
        let elements = settableElements(for: deviceID)
        return currentVolume(deviceID: deviceID, elements: elements)
    }

    private func currentVolume(deviceID: AudioObjectID, elements: [AudioObjectPropertyElement]) -> Double? {
        guard !elements.isEmpty else { return nil }

        var sum: Double = 0
        var count = 0
        for element in elements {
            if let scalar = readVolumeScalar(deviceID: deviceID, element: element) {
                sum += Double(scalar)
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return GestureEngine.clampUnit(sum / Double(count))
    }

    @discardableResult
    func adjustVolume(by delta: Double) -> Double? {
        dispatchPrecondition(condition: .onQueue(.main))

        let cache: GestureAudioCache
        if let existing = gestureCache {
            cache = existing
        } else {
            guard let deviceID = defaultOutputDeviceID() else {
                discardRunningTarget()
                refreshStatus()
                return nil
            }
            let elements = settableElements(for: deviceID)
            guard !elements.isEmpty else {
                discardRunningTarget()
                refreshStatus()
                return nil
            }
            let created = GestureAudioCache(
                deviceID: deviceID,
                volumeElements: elements,
                pendingUnmuteElements: mutedSettableElements(for: deviceID)
            )
            gestureCache = created
            cache = created
        }

        guard let nextLevel = accumulator.apply(delta: delta, readInitial: {
            currentVolume(deviceID: cache.deviceID, elements: cache.volumeElements)
        }) else {
            discardRunningTarget()
            refreshStatus()
            return nil
        }

        var unmuteNow: [AudioObjectPropertyElement] = []
        if delta > 0, var mutableCache = gestureCache, !mutableCache.pendingUnmuteElements.isEmpty {
            unmuteNow = mutableCache.pendingUnmuteElements
            mutableCache.pendingUnmuteElements = []
            gestureCache = mutableCache
        }

        enqueueWrite(PendingVolumeWrite(
            deviceID: cache.deviceID,
            volumeElements: cache.volumeElements,
            scalar: Float32(nextLevel),
            unmuteElements: unmuteNow
        ))
        return nextLevel
    }

    private func enqueueWrite(_ write: PendingVolumeWrite) {
        let shouldDispatch: Bool
        pendingLock.lock()
        if let existing = pendingByDevice[write.deviceID] {
            let mergedUnmute = write.unmuteElements.isEmpty ? existing.unmuteElements : write.unmuteElements
            pendingByDevice[write.deviceID] = PendingVolumeWrite(
                deviceID: write.deviceID,
                volumeElements: write.volumeElements,
                scalar: write.scalar,
                unmuteElements: mergedUnmute
            )
        } else {
            pendingOrder.append(write.deviceID)
            pendingByDevice[write.deviceID] = write
        }
        if !isWriteInFlight {
            isWriteInFlight = true
            shouldDispatch = true
        } else {
            shouldDispatch = false
        }
        pendingLock.unlock()

        if shouldDispatch {
            writeQueue.async { [weak self] in
                self?.drainWriteLoop()
            }
        }
    }

    private func drainWriteLoop() {
        while true {
            pendingLock.lock()
            guard !pendingOrder.isEmpty else {
                isWriteInFlight = false
                pendingLock.unlock()
                return
            }
            let nextDeviceID = pendingOrder.removeFirst()
            guard let job = pendingByDevice.removeValue(forKey: nextDeviceID) else {
                pendingLock.unlock()
                continue
            }
            pendingLock.unlock()

            if !job.unmuteElements.isEmpty {
                for element in job.unmuteElements {
                    _ = writeMute(deviceID: job.deviceID, element: element, muted: false)
                }
            }

            var wroteAny = false
            for element in job.volumeElements {
                if writeVolumeScalar(deviceID: job.deviceID, element: element, value: job.scalar) {
                    wroteAny = true
                }
            }

            if !wroteAny {
                pendingLock.lock()
                pendingByDevice.removeValue(forKey: job.deviceID)
                pendingOrder.removeAll { $0 == job.deviceID }
                pendingLock.unlock()

                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if self.gestureCache?.deviceID == job.deviceID {
                        self.discardRunningTarget()
                    }
                    self.refreshStatus()
                }
            }
        }
    }

    private func registerDefaultDeviceListener() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.discardRunningTarget()
            self?.refreshStatus()
        }
        defaultDeviceListenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            DispatchQueue.main,
            block
        )
    }

    private func defaultOutputDeviceID() -> AudioObjectID? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &size,
            &deviceID
        )
        guard err == noErr, deviceID != AudioObjectID(kAudioObjectUnknown) else {
            return nil
        }
        return deviceID
    }

    private func deviceName(for deviceID: AudioObjectID) -> String? {
        var cfName: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err = withUnsafeMutablePointer(to: &cfName) { ptr in
            AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, ptr)
        }
        guard err == noErr, let name = cfName else { return nil }
        return name as String
    }

    private func settableElements(for deviceID: AudioObjectID) -> [AudioObjectPropertyElement] {
        if isVolumeScalarSettable(deviceID: deviceID, element: kAudioObjectPropertyElementMain) {
            return [kAudioObjectPropertyElementMain]
        }

        let channelCount = outputChannelCount(for: deviceID)
        let maxChannel = max(2, min(channelCount, 16))
        var channels: [AudioObjectPropertyElement] = []
        for channel in 1...maxChannel {
            let element = AudioObjectPropertyElement(channel)
            if isVolumeScalarSettable(deviceID: deviceID, element: element) {
                channels.append(element)
            }
        }
        return channels
    }

    private func outputChannelCount(for deviceID: AudioObjectID) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return 2
        }
        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }

        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, rawBuffer) == noErr else {
            return 2
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        )
        var totalChannels = 0
        for buffer in bufferList {
            totalChannels += Int(buffer.mNumberChannels)
        }
        return totalChannels > 0 ? totalChannels : 2
    }

    private func isVolumeScalarSettable(deviceID: AudioObjectID, element: AudioObjectPropertyElement) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr else { return false }
        return settable.boolValue
    }

    private func readVolumeScalar(deviceID: AudioObjectID, element: AudioObjectPropertyElement) -> Float32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &volume) == noErr else {
            return nil
        }
        return volume
    }

    private func writeVolumeScalar(deviceID: AudioObjectID, element: AudioObjectPropertyElement, value: Float32) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var clamped = value
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &clamped) == noErr
    }

    private func mutedSettableElements(for deviceID: AudioObjectID) -> [AudioObjectPropertyElement] {
        let elements: [AudioObjectPropertyElement]
        if isMuteSettable(deviceID: deviceID, element: kAudioObjectPropertyElementMain) {
            elements = [kAudioObjectPropertyElementMain]
        } else {
            let maxChannel = max(2, min(outputChannelCount(for: deviceID), 16))
            elements = (1...maxChannel)
                .map { AudioObjectPropertyElement($0) }
                .filter { isMuteSettable(deviceID: deviceID, element: $0) }
        }

        return elements.filter { element in
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr && muted != 0
        }
    }

    private func writeMute(deviceID: AudioObjectID, element: AudioObjectPropertyElement, muted: Bool) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &value) == noErr
    }

    private func isMuteSettable(deviceID: AudioObjectID, element: AudioObjectPropertyElement) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr else { return false }
        return settable.boolValue
    }
}

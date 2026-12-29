import Foundation
import AppKit
import TrackpadGesturesCore

final class GestureCoordinator {
    private let engine = GestureEngine()
    private let multitouch = MultitouchBridge()
    private let eventTap = EventTapMonitor()
    private let volume = VolumeController()
    private let brightness = BrightnessController()
    private let seekPoster = SeekKeyPoster()
    private let hud = LevelHUD()
    private var netSeekSteps: Int = 0
    private let drawOverlay = DrawOverlay()
    private let macroStore = MacroStore()
    private let recognizer = SymbolRecognizer()
    private let actionRunner = MacroActionRunner()

    private var observers: [NSObjectProtocol] = []
    private var wakeRetryWorkItems: [DispatchWorkItem] = []
    private var isMacroEditorOpen = false

    private(set) var macros: [MacroDefinition] = []
    private(set) var storageWarning: String?

    var onRecordingLivePoints: (([StrokePoint]) -> Void)?
    var onRecordingCompletedStroke: (([StrokePoint]) -> Void)?
    var onRecordingCancelled: (() -> Void)?
    var onActionError: ((String, String) -> Void)?

    var isEnabled: Bool = true {
        didSet {
            if isEnabled != oldValue {
                applyEnabledState()
                onStatusUpdated?()
            }
        }
    }

    var onStatusUpdated: (() -> Void)?

    var overallStatusText: String {
        if !isEnabled {
            return "Status: Paused"
        }
        if !eventTap.isReady {
            return "Status: Disabled (Accessibility required)"
        }
        if case .unavailable = multitouch.status {
            return "Status: Trackpad unavailable"
        }
        return "Status: Active"
    }

    var detailStatusLines: [String] {
        [
            eventTap.status.description,
            multitouch.status.description,
            volume.status.description,
            brightness.status.description,
            "Macros: \(macros.count) configured"
        ]
    }

    init() {
        let loadResult = macroStore.load()
        macros = loadResult.macros
        if let err = loadResult.errorMessage {
            if let backup = loadResult.backupURL {
                storageWarning = "\(err) Backup kept at \(backup.lastPathComponent)."
            } else {
                storageWarning = err
            }
        }
        wireCallbacks()
        registerLifecycleObservers()
    }

    deinit {
        shutdown()
    }

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        _ = eventTap.start(promptForPermission: true)
        applyEnabledState()
        refreshSystemStatus()
    }

    func shutdown() {
        cancelWakeRetries()
        cancelAndReset()
        hud.hideImmediately()
        drawOverlay.hideImmediately()
        multitouch.stop()
        eventTap.stop()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }

    func setMacroEditorOpen(_ open: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        isMacroEditorOpen = open
        if open {
            drawOverlay.hideImmediately()
        }
    }

    func makeActionRunner() -> MacroActionRunner {
        actionRunner
    }

    func upsertMacro(_ macro: MacroDefinition) {
        dispatchPrecondition(condition: .onQueue(.main))
        var updated = macros
        if let idx = updated.firstIndex(where: { $0.id == macro.id }) {
            updated[idx] = macro
        } else {
            updated.append(macro)
        }
        persistMacros(updated)
    }

    func deleteMacro(id: UUID) {
        dispatchPrecondition(condition: .onQueue(.main))
        let updated = macros.filter { $0.id != id }
        persistMacros(updated)
    }

    private func persistMacros(_ updated: [MacroDefinition]) {
        do {
            try macroStore.save(updated)
            macros = updated
            storageWarning = nil
            onStatusUpdated?()
        } catch {
            onActionError?("Failed to Save Macros", error.localizedDescription)
        }
    }

    func refreshSystemStatus() {
        dispatchPrecondition(condition: .onQueue(.main))
        if isEnabled && !eventTap.isReady {
            if eventTap.start(promptForPermission: false) {
                applyEnabledState()
            }
        }
        if isEnabled && eventTap.isReady {
            if case .unavailable = multitouch.status {
                _ = multitouch.start()
            } else if !multitouch.checkHealth() {
                cancelAndReset()
            }
        }
        volume.refreshStatus()
        brightness.refreshStatus()
        onStatusUpdated?()
    }

    private func wireCallbacks() {
        multitouch.onSamples = { [weak self] samples in
            self?.handleTouchSamples(samples)
        }
        multitouch.onStatusChanged = { [weak self] status in
            if case .unavailable = status {
                self?.cancelAndReset()
            }
            self?.onStatusUpdated?()
        }

        eventTap.onCommandChanged = { [weak self] commandDown in
            guard let self = self else { return }
            if !commandDown {
                let update = self.engine.cancelFromInputEvent()
                self.discardGestureTargets()
                self.eventTap.ensurePointerReleased()
                if update.didCancelDraw {
                    self.handleDrawCancelled()
                }
            }
        }
        eventTap.onCancelInput = { [weak self] in
            guard let self = self else { return }
            let update = self.engine.cancelFromInputEvent()
            self.discardGestureTargets()
            self.eventTap.ensurePointerReleased()
            if update.didCancelDraw {
                self.handleDrawCancelled()
            }
        }
        eventTap.onTapInterrupted = { [weak self] in
            self?.cancelAndReset()
        }
        eventTap.onStatusChanged = { [weak self] status in
            if status != .ready {
                self?.cancelAndReset()
                self?.multitouch.stop()
            }
            self?.onStatusUpdated?()
        }

        volume.onStatusChanged = { [weak self] _ in
            self?.onStatusUpdated?()
        }
        brightness.onStatusChanged = { [weak self] _ in
            self?.onStatusUpdated?()
        }
    }

    private func registerLifecycleObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSleep()
        })
        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSleep()
        })
        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWake()
        })
        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWake()
        })
    }

    private func applyEnabledState() {
        dispatchPrecondition(condition: .onQueue(.main))
        if isEnabled {
            if !eventTap.isReady {
                _ = eventTap.start(promptForPermission: false)
            }
            if eventTap.isReady {
                _ = multitouch.start()
            } else {
                cancelAndReset()
                multitouch.stop()
            }
        } else {
            cancelAndReset()
            hud.hideImmediately()
            drawOverlay.hideImmediately()
            multitouch.stop()
        }
    }

    private func handleTouchSamples(_ samples: [TouchSample]) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isEnabled, eventTap.isReady else {
            cancelAndReset()
            return
        }

        let canDraw = !macros.isEmpty || isMacroEditorOpen
        let update = engine.processFrame(
            touches: samples,
            commandDown: eventTap.isCommandDown,
            drawingEnabled: canDraw
        )
        eventTap.setPointerFrozen(update.shouldFreezeCursor)

        if update.didCancelDraw {
            handleDrawCancelled()
        }
        if let completedStroke = update.completedDrawStroke {
            discardGestureTargets()
            handleDrawCompleted(completedStroke)
            return
        }

        guard update.isActive else {
            discardGestureTargets()
            return
        }
        guard let target = update.target else {
            return
        }

        switch target {
        case .volume:
            guard abs(update.delta) > 0 else { return }
            if let level = volume.adjustVolume(by: update.delta) {
                hud.show(kind: .volume, level: level)
            }
        case .brightness:
            guard abs(update.delta) > 0 else { return }
            if let level = brightness.adjustBrightness(by: update.delta) {
                hud.show(kind: .brightness, level: level)
            }
        case .seek:
            guard update.seekSteps != 0 else { return }
            let posted = seekPoster.postSteps(update.seekSteps)
            if posted != 0 {
                netSeekSteps += posted
                hud.show(kind: .seek(lastStepForward: posted > 0), level: Double(netSeekSteps))
            }
        case .draw:
            if isMacroEditorOpen {
                onRecordingLivePoints?(update.drawPoints)
            } else {
                drawOverlay.updateStroke(update.drawPoints)
            }
        }
    }

    private func handleDrawCancelled() {
        if isMacroEditorOpen {
            onRecordingCancelled?()
        } else {
            drawOverlay.hideImmediately()
        }
    }

    private func handleDrawCompleted(_ stroke: [StrokePoint]) {
        if isMacroEditorOpen {
            onRecordingCompletedStroke?(stroke)
            return
        }
        switch recognizer.match(stroke: stroke, against: macros) {
        case .matched(let macro, _):
            drawOverlay.showResult(points: stroke, text: macro.name, matched: true)
            actionRunner.run(macro.action) { [weak self] result in
                if case .failure(let error) = result {
                    self?.onActionError?("Macro \"\(macro.name)\" Failed", error.localizedDescription)
                }
            }
        case .noMatch(_, let reason):
            drawOverlay.showResult(points: stroke, text: reason, matched: false)
        }
    }

    private func handleSleep() {
        cancelWakeRetries()
        cancelAndReset()
        hud.hideImmediately()
        drawOverlay.hideImmediately()
        multitouch.stop()
    }

    private func handleWake() {
        cancelWakeRetries()
        cancelAndReset()
        guard isEnabled else {
            refreshSystemStatus()
            return
        }

        if !eventTap.isReady {
            _ = eventTap.start(promptForPermission: false)
        }
        if eventTap.isReady && !multitouch.start() {
            // Built-in HID trackpad can finish re-enumerating shortly after wake.
            for delay in [0.75, 2.0] {
                let item = DispatchWorkItem { [weak self] in
                    guard let self = self, self.isEnabled, self.eventTap.isReady else { return }
                    if case .unavailable = self.multitouch.status {
                        _ = self.multitouch.start()
                        self.onStatusUpdated?()
                    }
                }
                wakeRetryWorkItems.append(item)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            }
        }
        refreshSystemStatus()
    }

    private func cancelWakeRetries() {
        for item in wakeRetryWorkItems {
            item.cancel()
        }
        wakeRetryWorkItems.removeAll()
    }

    private func cancelAndReset() {
        engine.reset()
        discardGestureTargets()
        drawOverlay.hideImmediately()
        eventTap.ensurePointerReleased()
    }

    private func discardGestureTargets() {
        volume.discardRunningTarget()
        brightness.discardRunningTarget()
        seekPoster.reset()
        netSeekSteps = 0
    }
}

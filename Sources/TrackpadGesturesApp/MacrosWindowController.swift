import AppKit
import UniformTypeIdentifiers
import TrackpadGesturesCore

private final class SymbolThumbnailView: NSView {
    private static let thumbnailRecognizer = SymbolRecognizer()

    var points: [StrokePoint] = [] {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()

        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        border.lineWidth = 1
        border.stroke()

        guard let normalized = Self.thumbnailRecognizer.normalize(points), normalized.count >= 2 else { return }

        let inset = bounds.insetBy(dx: 6, dy: 6)
        let path = NSBezierPath()
        path.lineWidth = 2.0
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        for (index, pt) in normalized.enumerated() {
            let x = inset.midX + pt.x * inset.width
            let y = inset.midY + pt.y * inset.height
            let p = NSPoint(x: x, y: y)
            if index == 0 {
                path.move(to: p)
            } else {
                path.line(to: p)
            }
        }
        NSColor.labelColor.setStroke()
        path.stroke()
    }
}

private final class RecordingCanvasView: NSView {
    var livePoints: [StrokePoint] = [] {
        didSet { needsDisplay = true }
    }
    var onMouseStrokeCompleted: (([StrokePoint]) -> Void)?

    private var mouseStroke: [StrokePoint] = []
    private var isDragging = false

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isDragging = true
        mouseStroke = [normalizedPoint(for: event)]
        livePoints = mouseStroke
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let pt = normalizedPoint(for: event)
        if let last = mouseStroke.last {
            if hypot(pt.x - last.x, pt.y - last.y) > 0.004 {
                mouseStroke.append(pt)
                livePoints = mouseStroke
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        let pt = normalizedPoint(for: event)
        mouseStroke.append(pt)
        let completed = mouseStroke
        mouseStroke = []
        livePoints = completed
        onMouseStrokeCompleted?(completed)
    }

    private func normalizedPoint(for event: NSEvent) -> StrokePoint {
        let loc = convert(event.locationInWindow, from: nil)
        let w = max(1.0, bounds.width)
        let h = max(1.0, bounds.height)
        return StrokePoint(
            x: min(1.0, max(0.0, Double(loc.x / w))),
            y: min(1.0, max(0.0, Double(loc.y / h)))
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.textBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()

        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        border.lineWidth = 1
        border.stroke()

        let inset = bounds.insetBy(dx: 12, dy: 12)
        guard livePoints.count >= 2 else { return }
        let path = NSBezierPath()
        path.lineWidth = 2.75
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        for (index, pt) in livePoints.enumerated() {
            let x = inset.minX + min(1.0, max(0.0, pt.x)) * inset.width
            let y = inset.minY + min(1.0, max(0.0, pt.y)) * inset.height
            let p = NSPoint(x: x, y: y)
            if index == 0 {
                path.move(to: p)
            } else {
                path.line(to: p)
            }
        }
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}

private final class MacroEditorSheetController: NSWindowController {
    private let existingMacros: [MacroDefinition]
    private let editingID: UUID?
    private let recognizer = SymbolRecognizer()
    private let actionRunner: MacroActionRunner
    private let onSave: (MacroDefinition) -> Void

    private var samples: [[StrokePoint]]
    private let canvasView = RecordingCanvasView(frame: .zero)
    private var sampleThumbs: [SymbolThumbnailView] = []
    private let sampleStatusLabel = NSTextField(labelWithString: "")
    private let nameField = NSTextField()
    private let actionPopUp = NSPopUpButton()

    private let appPathField = NSTextField(labelWithString: "No application selected")
    private let chooseAppButton = NSButton(title: "Choose...", target: nil, action: nil)
    private let urlField = NSTextField()
    private let shortcutField = NSTextField()
    private let testButton = NSButton(title: "Test", target: nil, action: nil)
    private var selectedAppPath: String = ""

    init(
        macro: MacroDefinition?,
        existingMacros: [MacroDefinition],
        actionRunner: MacroActionRunner,
        onSave: @escaping (MacroDefinition) -> Void
    ) {
        self.existingMacros = existingMacros
        self.editingID = macro?.id
        self.samples = macro?.samples ?? []
        self.actionRunner = actionRunner
        self.onSave = onSave

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 470),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = macro == nil ? "Add Macro" : "Edit Macro"
        super.init(window: panel)

        buildUI(initialMacro: macro)
        refreshSampleUI(hint: samples.count == MacroDefinition.requiredSampleCount ? "3/3 samples ready." : nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func handleTrackpadLivePoints(_ points: [StrokePoint]) {
        guard samples.count < MacroDefinition.requiredSampleCount else { return }
        canvasView.livePoints = points
    }

    func handleTrackpadCompletedStroke(_ points: [StrokePoint]) {
        acceptRecordedSample(points)
    }

    func handleTrackpadCancelled() {
        canvasView.livePoints = samples.last ?? []
    }

    private func buildUI(initialMacro: MacroDefinition?) {
        guard let contentView = window?.contentView else { return }

        let instructions = NSTextField(labelWithString: "Draw symbol on the trackpad (Command held) or click-drag in the box below (3 samples):")
        instructions.translatesAutoresizingMaskIntoConstraints = false
        instructions.font = .systemFont(ofSize: 12)
        instructions.textColor = .secondaryLabelColor
        instructions.lineBreakMode = .byWordWrapping
        instructions.maximumNumberOfLines = 2

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.onMouseStrokeCompleted = { [weak self] stroke in
            self?.acceptRecordedSample(stroke)
        }

        let thumbsStack = NSStackView()
        thumbsStack.translatesAutoresizingMaskIntoConstraints = false
        thumbsStack.orientation = .vertical
        thumbsStack.spacing = 8
        for _ in 0..<MacroDefinition.requiredSampleCount {
            let thumb = SymbolThumbnailView(frame: .zero)
            thumb.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                thumb.widthAnchor.constraint(equalToConstant: 48),
                thumb.heightAnchor.constraint(equalToConstant: 48)
            ])
            sampleThumbs.append(thumb)
            thumbsStack.addArrangedSubview(thumb)
        }

        let redoButton = NSButton(title: "Redo Last", target: self, action: #selector(redoLastSample))
        redoButton.translatesAutoresizingMaskIntoConstraints = false
        let clearButton = NSButton(title: "Clear All", target: self, action: #selector(clearAllSamples))
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        sampleStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        sampleStatusLabel.font = .systemFont(ofSize: 11, weight: .medium)

        let nameLabel = NSTextField(labelWithString: "Name:")
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.placeholderString = "e.g. Open Spotify"
        nameField.stringValue = initialMacro?.name ?? ""

        let actionLabel = NSTextField(labelWithString: "Action:")
        actionLabel.translatesAutoresizingMaskIntoConstraints = false
        actionPopUp.translatesAutoresizingMaskIntoConstraints = false
        actionPopUp.addItems(withTitles: ["Open Application", "Open URL", "Run Shortcut"])
        actionPopUp.target = self
        actionPopUp.action = #selector(actionTypeChanged)

        appPathField.translatesAutoresizingMaskIntoConstraints = false
        appPathField.lineBreakMode = .byTruncatingMiddle
        appPathField.font = .systemFont(ofSize: 12)
        appPathField.textColor = .secondaryLabelColor

        chooseAppButton.translatesAutoresizingMaskIntoConstraints = false
        chooseAppButton.target = self
        chooseAppButton.action = #selector(chooseApplication)

        urlField.translatesAutoresizingMaskIntoConstraints = false
        urlField.placeholderString = "https://example.com or spotify:..."

        shortcutField.translatesAutoresizingMaskIntoConstraints = false
        shortcutField.placeholderString = "Exact Apple Shortcut name"

        testButton.translatesAutoresizingMaskIntoConstraints = false
        testButton.target = self
        testButton.action = #selector(testAction)

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelSheet))
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.keyEquivalent = "\u{1b}"

        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveMacro))
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        saveButton.keyEquivalent = "\r"

        if let action = initialMacro?.action {
            switch action {
            case .openApplication(let path):
                actionPopUp.selectItem(at: 0)
                selectedAppPath = path
                appPathField.stringValue = path
            case .openURL(let urlString):
                actionPopUp.selectItem(at: 1)
                urlField.stringValue = urlString
            case .runShortcut(let shortcutName):
                actionPopUp.selectItem(at: 2)
                shortcutField.stringValue = shortcutName
            }
        }

        [
            instructions, canvasView, thumbsStack, redoButton, clearButton, sampleStatusLabel,
            nameLabel, nameField, actionLabel, actionPopUp, testButton,
            appPathField, chooseAppButton, urlField, shortcutField,
            cancelButton, saveButton
        ].forEach { contentView.addSubview($0) }

        NSLayoutConstraint.activate([
            instructions.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            instructions.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            instructions.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            canvasView.topAnchor.constraint(equalTo: instructions.bottomAnchor, constant: 10),
            canvasView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            canvasView.widthAnchor.constraint(equalToConstant: 248),
            canvasView.heightAnchor.constraint(equalToConstant: 160),

            thumbsStack.topAnchor.constraint(equalTo: canvasView.topAnchor),
            thumbsStack.leadingAnchor.constraint(equalTo: canvasView.trailingAnchor, constant: 16),

            redoButton.topAnchor.constraint(equalTo: canvasView.bottomAnchor, constant: 8),
            redoButton.leadingAnchor.constraint(equalTo: canvasView.leadingAnchor),

            clearButton.centerYAnchor.constraint(equalTo: redoButton.centerYAnchor),
            clearButton.leadingAnchor.constraint(equalTo: redoButton.trailingAnchor, constant: 8),

            sampleStatusLabel.centerYAnchor.constraint(equalTo: redoButton.centerYAnchor),
            sampleStatusLabel.leadingAnchor.constraint(equalTo: clearButton.trailingAnchor, constant: 10),
            sampleStatusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            nameLabel.topAnchor.constraint(equalTo: redoButton.bottomAnchor, constant: 18),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            nameLabel.widthAnchor.constraint(equalToConstant: 60),

            nameField.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            nameField.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 8),
            nameField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            actionLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 16),
            actionLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            actionLabel.widthAnchor.constraint(equalToConstant: 60),

            actionPopUp.centerYAnchor.constraint(equalTo: actionLabel.centerYAnchor),
            actionPopUp.leadingAnchor.constraint(equalTo: actionLabel.trailingAnchor, constant: 8),

            testButton.centerYAnchor.constraint(equalTo: actionPopUp.centerYAnchor),
            testButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            appPathField.topAnchor.constraint(equalTo: actionPopUp.bottomAnchor, constant: 14),
            appPathField.leadingAnchor.constraint(equalTo: actionPopUp.leadingAnchor),
            appPathField.trailingAnchor.constraint(equalTo: chooseAppButton.leadingAnchor, constant: -8),

            chooseAppButton.centerYAnchor.constraint(equalTo: appPathField.centerYAnchor),
            chooseAppButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            urlField.topAnchor.constraint(equalTo: actionPopUp.bottomAnchor, constant: 12),
            urlField.leadingAnchor.constraint(equalTo: actionPopUp.leadingAnchor),
            urlField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            shortcutField.topAnchor.constraint(equalTo: actionPopUp.bottomAnchor, constant: 12),
            shortcutField.leadingAnchor.constraint(equalTo: actionPopUp.leadingAnchor),
            shortcutField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            saveButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            saveButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            saveButton.widthAnchor.constraint(equalToConstant: 80),

            cancelButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -10),
            cancelButton.widthAnchor.constraint(equalToConstant: 80)
        ])

        updateActionFieldsVisibility()
    }

    private func acceptRecordedSample(_ stroke: [StrokePoint]) {
        guard samples.count < MacroDefinition.requiredSampleCount else {
            refreshSampleUI(hint: "Already have 3/3 samples. Click Redo Last or Clear All.")
            return
        }
        if recognizer.isStraightLine(stroke) || recognizer.normalize(stroke) == nil {
            canvasView.livePoints = []
            refreshSampleUI(hint: "Rejected: too straight or too short.")
            return
        }
        samples.append(stroke)
        canvasView.livePoints = stroke
        refreshSampleUI(hint: samples.count == MacroDefinition.requiredSampleCount ? "3/3 samples ready." : nil)
    }

    private func refreshSampleUI(hint: String?) {
        for (index, thumb) in sampleThumbs.enumerated() {
            thumb.points = index < samples.count ? samples[index] : []
        }
        if let hint = hint {
            sampleStatusLabel.stringValue = hint
            sampleStatusLabel.textColor = hint.hasPrefix("Rejected") ? .systemRed : .secondaryLabelColor
        } else {
            sampleStatusLabel.stringValue = "Sample \(samples.count + 1) of \(MacroDefinition.requiredSampleCount)"
            sampleStatusLabel.textColor = .secondaryLabelColor
        }
    }

    private func updateActionFieldsVisibility() {
        let idx = actionPopUp.indexOfSelectedItem
        appPathField.isHidden = idx != 0
        chooseAppButton.isHidden = idx != 0
        urlField.isHidden = idx != 1
        shortcutField.isHidden = idx != 2
    }

    private func buildCurrentAction() -> MacroAction {
        switch actionPopUp.indexOfSelectedItem {
        case 0:
            return .openApplication(path: selectedAppPath)
        case 1:
            return .openURL(urlString: urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            return .runShortcut(name: shortcutField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func showSheetAlert(title: String, message: String) {
        guard let sheetWindow = window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.beginSheetModal(for: sheetWindow)
    }

    @objc private func actionTypeChanged() {
        updateActionFieldsVisibility()
    }

    @objc private func chooseApplication() {
        guard let sheetWindow = window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.beginSheetModal(for: sheetWindow) { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            self.selectedAppPath = url.path
            self.appPathField.stringValue = url.path
        }
    }

    @objc private func testAction() {
        let action = buildCurrentAction()
        testButton.isEnabled = false
        actionRunner.run(action) { [weak self] result in
            guard let self = self else { return }
            self.testButton.isEnabled = true
            if case .failure(let error) = result {
                self.showSheetAlert(title: "Action Failed", message: "\(error.localizedDescription)")
            }
        }
    }

    @objc private func redoLastSample() {
        guard !samples.isEmpty else { return }
        samples.removeLast()
        canvasView.livePoints = samples.last ?? []
        refreshSampleUI(hint: nil)
    }

    @objc private func clearAllSamples() {
        samples.removeAll()
        canvasView.livePoints = []
        refreshSampleUI(hint: nil)
    }

    @objc private func cancelSheet() {
        guard let sheetWindow = window, let parent = sheetWindow.sheetParent else {
            window?.close()
            return
        }
        parent.endSheet(sheetWindow, returnCode: .cancel)
    }

    @objc private func saveMacro() {
        let trimmedName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = MacroDefinition(
            id: editingID ?? UUID(),
            name: trimmedName,
            samples: samples,
            action: buildCurrentAction()
        )

        if let validationError = candidate.validateStructure() {
            showSheetAlert(title: "Cannot Save Macro", message: validationError.description)
            return
        }

        if case .openApplication(let path) = candidate.action, !FileManager.default.fileExists(atPath: path) {
            showSheetAlert(title: "Cannot Save Macro", message: "Selected application does not exist on disk.")
            return
        }

        for (index, sample) in candidate.samples.enumerated() {
            if recognizer.isStraightLine(sample) {
                showSheetAlert(title: "Cannot Save Macro", message: MacroValidationError.straightLineSample(index: index).description)
                return
            }
        }

        if let conflict = recognizer.findTooSimilarMacro(
            samples: candidate.samples,
            existingMacros: existingMacros,
            excludingID: editingID
        ) {
            showSheetAlert(
                title: "Symbol Too Similar",
                message: MacroValidationError.tooSimilar(existingName: conflict.macro.name, score: conflict.score).description
            )
            return
        }

        onSave(candidate)
        if let sheetWindow = window, let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow, returnCode: .OK)
        }
    }
}

final class MacrosWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let coordinator: GestureCoordinator
    private let actionRunner: MacroActionRunner

    private let statusLabel = NSTextField(labelWithString: "")
    private let enabledCheckbox = NSButton(checkboxWithTitle: "Gestures Enabled", target: nil, action: nil)
    private let bannerLabel = NSTextField(labelWithString: "")
    private let tableView = NSTableView()
    private var scrollTopNoBanner: NSLayoutConstraint?
    private var scrollTopWithBanner: NSLayoutConstraint?

    private var activeEditor: MacroEditorSheetController?

    init(coordinator: GestureCoordinator, actionRunner: MacroActionRunner) {
        self.coordinator = coordinator
        self.actionRunner = actionRunner

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 440),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "TrackpadGestures"
        window.minSize = NSSize(width: 560, height: 360)
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        buildUI()
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showWindowAndFocus() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    func refresh() {
        enabledCheckbox.state = coordinator.isEnabled ? .on : .off
        statusLabel.stringValue = coordinator.overallStatusText

        if let warning = coordinator.storageWarning {
            bannerLabel.stringValue = warning
            bannerLabel.isHidden = false
            scrollTopNoBanner?.isActive = false
            scrollTopWithBanner?.isActive = true
        } else {
            bannerLabel.isHidden = true
            scrollTopWithBanner?.isActive = false
            scrollTopNoBanner?.isActive = true
        }
        tableView.reloadData()
    }

    func forwardTrackpadLivePoints(_ points: [StrokePoint]) {
        activeEditor?.handleTrackpadLivePoints(points)
    }

    func forwardTrackpadCompletedStroke(_ points: [StrokePoint]) {
        activeEditor?.handleTrackpadCompletedStroke(points)
    }

    func forwardTrackpadCancelled() {
        activeEditor?.handleTrackpadCancelled()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor

        enabledCheckbox.translatesAutoresizingMaskIntoConstraints = false
        enabledCheckbox.target = self
        enabledCheckbox.action = #selector(toggleEnabled)

        let addButton = NSButton(title: "Add Macro...", target: self, action: #selector(addMacro))
        addButton.translatesAutoresizingMaskIntoConstraints = false

        bannerLabel.translatesAutoresizingMaskIntoConstraints = false
        bannerLabel.font = .systemFont(ofSize: 11, weight: .medium)
        bannerLabel.textColor = .systemOrange
        bannerLabel.lineBreakMode = .byWordWrapping
        bannerLabel.maximumNumberOfLines = 2
        bannerLabel.isHidden = true

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .bezelBorder

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MacroRow"))
        column.title = "Drawn-Symbol Macros (hold Command + draw in center of trackpad)"
        column.resizingMask = .autoresizingMask
        column.minWidth = 200
        column.width = 620
        tableView.addTableColumn(column)
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.sizeLastColumnToFit()
        tableView.rowHeight = 58
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.selectionHighlightStyle = .none
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView

        contentView.addSubview(enabledCheckbox)
        contentView.addSubview(statusLabel)
        contentView.addSubview(addButton)
        contentView.addSubview(bannerLabel)
        contentView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            enabledCheckbox.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            enabledCheckbox.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),

            statusLabel.centerYAnchor.constraint(equalTo: enabledCheckbox.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: enabledCheckbox.trailingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: addButton.leadingAnchor, constant: -12),

            addButton.centerYAnchor.constraint(equalTo: enabledCheckbox.centerYAnchor),
            addButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            bannerLabel.topAnchor.constraint(equalTo: enabledCheckbox.bottomAnchor, constant: 8),
            bannerLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            bannerLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])

        let noBanner = scrollView.topAnchor.constraint(equalTo: enabledCheckbox.bottomAnchor, constant: 12)
        let withBanner = scrollView.topAnchor.constraint(equalTo: bannerLabel.bottomAnchor, constant: 8)
        scrollTopNoBanner = noBanner
        scrollTopWithBanner = withBanner
        noBanner.isActive = true
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        coordinator.macros.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < coordinator.macros.count else { return nil }
        let macro = coordinator.macros[row]

        let cell = NSView(frame: NSRect(x: 0, y: 0, width: tableView.bounds.width, height: 58))

        let thumb = SymbolThumbnailView(frame: .zero)
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.points = macro.samples.first ?? []

        let nameLabel = NSTextField(labelWithString: macro.name)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail

        let actionLabel = NSTextField(labelWithString: macro.action.displayDescription)
        actionLabel.translatesAutoresizingMaskIntoConstraints = false
        actionLabel.font = .systemFont(ofSize: 11)
        actionLabel.textColor = .secondaryLabelColor
        actionLabel.lineBreakMode = .byTruncatingMiddle

        let editButton = NSButton(title: "Edit", target: self, action: #selector(editMacroRow(_:)))
        editButton.translatesAutoresizingMaskIntoConstraints = false
        editButton.tag = row

        let deleteButton = NSButton(title: "Delete", target: self, action: #selector(deleteMacroRow(_:)))
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.tag = row

        cell.addSubview(thumb)
        cell.addSubview(nameLabel)
        cell.addSubview(actionLabel)
        cell.addSubview(editButton)
        cell.addSubview(deleteButton)

        NSLayoutConstraint.activate([
            thumb.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            thumb.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 44),
            thumb.heightAnchor.constraint(equalToConstant: 44),

            nameLabel.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12),
            nameLabel.topAnchor.constraint(equalTo: cell.topAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: editButton.leadingAnchor, constant: -10),

            actionLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            actionLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            actionLabel.trailingAnchor.constraint(lessThanOrEqualTo: editButton.leadingAnchor, constant: -10),

            deleteButton.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            deleteButton.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),

            editButton.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            editButton.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -8)
        ])

        return cell
    }

    @objc private func toggleEnabled() {
        coordinator.isEnabled = enabledCheckbox.state == .on
    }

    @objc private func addMacro() {
        presentEditor(macro: nil)
    }

    @objc private func editMacroRow(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0, row < coordinator.macros.count else { return }
        presentEditor(macro: coordinator.macros[row])
    }

    @objc private func deleteMacroRow(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0, row < coordinator.macros.count, let hostWindow = window else { return }
        let macro = coordinator.macros[row]

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete \"\(macro.name)\"?"
        alert.informativeText = "This drawn-symbol macro will be permanently removed."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")

        alert.beginSheetModal(for: hostWindow) { [weak self] response in
            guard let self = self, response == .alertFirstButtonReturn else { return }
            self.coordinator.deleteMacro(id: macro.id)
        }
    }

    private func presentEditor(macro: MacroDefinition?) {
        guard let hostWindow = window, activeEditor == nil else { return }
        let editor = MacroEditorSheetController(
            macro: macro,
            existingMacros: coordinator.macros,
            actionRunner: actionRunner,
            onSave: { [weak self] saved in
                self?.coordinator.upsertMacro(saved)
            }
        )
        guard let sheetWindow = editor.window else { return }
        activeEditor = editor
        coordinator.setMacroEditorOpen(true)
        hostWindow.beginSheet(sheetWindow) { [weak self] _ in
            self?.coordinator.setMacroEditorOpen(false)
            self?.activeEditor = nil
        }
    }
}

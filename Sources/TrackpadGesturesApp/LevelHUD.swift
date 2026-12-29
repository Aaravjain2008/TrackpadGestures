import AppKit

enum LevelHUDKind {
    case volume
    case brightness
    case seek(lastStepForward: Bool)

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .seek: return "Seek"
        }
    }
}

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class LevelBarView: NSView {
    enum Mode {
        case unit
        case centered
    }

    var mode: Mode = .unit {
        didSet {
            needsDisplay = true
        }
    }

    var level: Double = 0 {
        didSet {
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let radius = bounds.height / 2.0

        NSColor.labelColor.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        switch mode {
        case .unit:
            let clamped = min(1.0, max(0.0, level))
            let fillWidth = bounds.width * clamped
            if fillWidth > 0.5 {
                let fillRect = NSRect(x: 0, y: 0, width: max(bounds.height, min(bounds.width, fillWidth)), height: bounds.height)
                NSColor.labelColor.setFill()
                NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius).fill()
            }

        case .centered:
            let clamped = min(1.0, max(-1.0, level))
            let midX = bounds.width / 2.0
            let span = (bounds.width / 2.0) * abs(clamped)
            if span > 0.5 {
                let fillX = clamped >= 0 ? midX : (midX - span)
                let fillRect = NSRect(x: fillX, y: 0, width: max(bounds.height, span), height: bounds.height)
                NSColor.labelColor.setFill()
                NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius).fill()
            }
        }
    }
}

final class LevelHUD {
    private let panel: NonActivatingHUDPanel
    private let cardView: NSVisualEffectView
    private let iconView: NSImageView
    private let barView: LevelBarView
    private let percentLabel: NSTextField

    private var hideWorkItem: DispatchWorkItem?
    private var hideGeneration: UInt64 = 0

    private let panelSize = NSSize(width: 248, height: 44)
    private let hideDelay: TimeInterval = 1.0
    private let fadeDuration: TimeInterval = 0.22

    init() {
        panel = NonActivatingHUDPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]

        cardView = NSVisualEffectView(frame: NSRect(origin: .zero, size: panelSize))
        cardView.material = .popover
        cardView.blendingMode = .behindWindow
        cardView.state = .active
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 14
        cardView.layer?.masksToBounds = true

        iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = .labelColor

        barView = LevelBarView(frame: .zero)
        barView.translatesAutoresizingMaskIntoConstraints = false

        percentLabel = NSTextField(labelWithString: "0%")
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        percentLabel.textColor = .labelColor
        percentLabel.alignment = .right

        cardView.addSubview(iconView)
        cardView.addSubview(barView)
        cardView.addSubview(percentLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            iconView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            barView.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            barView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            barView.heightAnchor.constraint(equalToConstant: 6),

            percentLabel.leadingAnchor.constraint(equalTo: barView.trailingAnchor, constant: 10),
            percentLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            percentLabel.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            percentLabel.widthAnchor.constraint(equalToConstant: 36)
        ])

        panel.contentView = cardView
    }

    func show(kind: LevelHUDKind, level: Double) {
        dispatchPrecondition(condition: .onQueue(.main))

        cancelPendingHideAndRestoreAlpha()
        updateContent(kind: kind, value: level)
        positionOnTargetScreen()

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        let gen = hideGeneration
        let item = DispatchWorkItem { [weak self] in
            self?.beginFadeOut(generation: gen)
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + hideDelay, execute: item)
    }

    func hideImmediately() {
        dispatchPrecondition(condition: .onQueue(.main))
        cancelPendingHideAndRestoreAlpha()
        panel.orderOut(nil)
    }

    private func cancelPendingHideAndRestoreAlpha() {
        hideGeneration &+= 1
        hideWorkItem?.cancel()
        hideWorkItem = nil

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1.0
        }
        panel.alphaValue = 1.0
    }

    private func beginFadeOut(generation: UInt64) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard hideGeneration == generation else { return }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            panel.alphaValue = 1.0
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = fadeDuration
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.hideGeneration == generation else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1.0
            }
        })
    }

    private func updateContent(kind: LevelHUDKind, value: Double) {
        switch kind {
        case .volume, .brightness:
            let clamped = min(1.0, max(0.0, value))
            let percent = Int((clamped * 100.0).rounded())
            iconView.image = symbolImage(for: kind, numericValue: percent)
            barView.mode = .unit
            barView.level = clamped
            percentLabel.stringValue = "\(percent)%"

            let description = "\(kind.title) \(percent) percent"
            barView.setAccessibilityLabel(description)
            barView.setAccessibilityValue("\(percent) percent")

        case .seek:
            let netSteps = Int(value.rounded())
            iconView.image = symbolImage(for: kind, numericValue: netSteps)
            barView.mode = .centered
            barView.level = Double(netSteps) / 10.0
            let formatted = netSteps > 0 ? "+\(netSteps)" : "\(netSteps)"
            percentLabel.stringValue = formatted

            let description = "Seek \(formatted) steps"
            barView.setAccessibilityLabel(description)
            barView.setAccessibilityValue("\(formatted) steps")
        }
    }

    private func symbolImage(for kind: LevelHUDKind, numericValue: Int) -> NSImage? {
        let name: String
        let fallback: String
        switch kind {
        case .volume:
            fallback = "speaker.fill"
            if numericValue == 0 {
                name = "speaker.slash.fill"
            } else if numericValue <= 33 {
                name = "speaker.wave.1.fill"
            } else if numericValue <= 66 {
                name = "speaker.wave.2.fill"
            } else {
                name = "speaker.wave.3.fill"
            }
        case .brightness:
            name = "sun.max.fill"
            fallback = "sun.min.fill"
        case .seek(let lastStepForward):
            name = lastStepForward ? "forward.fill" : "backward.fill"
            fallback = lastStepForward ? "arrow.right" : "arrow.left"
        }

        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
        let configured = image?.withSymbolConfiguration(config) ?? image
        configured?.isTemplate = true
        return configured
    }

    private func positionOnTargetScreen() {
        let screen = builtInScreen() ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = screen else { return }

        let originX = (screen.frame.midX - panelSize.width / 2.0).rounded()
        let originY = (screen.visibleFrame.minY + 44.0).rounded()
        panel.setFrameOrigin(NSPoint(x: originX, y: originY))
    }

    private func builtInScreen() -> NSScreen? {
        let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[screenNumberKey] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
        }
    }
}

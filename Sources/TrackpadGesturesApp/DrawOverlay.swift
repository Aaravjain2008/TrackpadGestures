import AppKit
import TrackpadGesturesCore

private final class NonActivatingDrawPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DrawTrailView: NSView {
    var points: [StrokePoint] = [] {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let inset = bounds.insetBy(dx: 10, dy: 10)
        guard inset.width > 4, inset.height > 4 else { return }

        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()

        guard points.count >= 2 else { return }
        let path = NSBezierPath()
        path.lineWidth = 3.0
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        for (index, pt) in points.enumerated() {
            let x = inset.minX + min(1.0, max(0.0, pt.x)) * inset.width
            let y = inset.minY + min(1.0, max(0.0, pt.y)) * inset.height
            let viewPoint = NSPoint(x: x, y: y)
            if index == 0 {
                path.move(to: viewPoint)
            } else {
                path.line(to: viewPoint)
            }
        }
        NSColor.labelColor.setStroke()
        path.stroke()
    }
}

final class DrawOverlay {
    private let panel: NonActivatingDrawPanel
    private let cardView: NSVisualEffectView
    private let trailView: DrawTrailView
    private let statusLabel: NSTextField

    private var hideWorkItem: DispatchWorkItem?
    private var hideGeneration: UInt64 = 0

    private let panelSize = NSSize(width: 248, height: 184)
    private let hideDelay: TimeInterval = 1.1
    private let fadeDuration: TimeInterval = 0.22

    init() {
        panel = NonActivatingDrawPanel(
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

        trailView = DrawTrailView(frame: .zero)
        trailView.translatesAutoresizingMaskIntoConstraints = false

        statusLabel = NSTextField(labelWithString: "Drawing...")
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        statusLabel.textColor = .labelColor
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byTruncatingTail

        cardView.addSubview(trailView)
        cardView.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            trailView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            trailView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            trailView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            trailView.heightAnchor.constraint(equalToConstant: 136),

            statusLabel.topAnchor.constraint(equalTo: trailView.bottomAnchor, constant: 8),
            statusLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12)
        ])

        panel.contentView = cardView
    }

    func updateStroke(_ points: [StrokePoint]) {
        dispatchPrecondition(condition: .onQueue(.main))
        cancelPendingHideAndRestoreAlpha()
        trailView.points = points
        statusLabel.stringValue = "Drawing..."
        statusLabel.textColor = .secondaryLabelColor
        positionOnTargetScreen()
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func showResult(points: [StrokePoint], text: String, matched: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        cancelPendingHideAndRestoreAlpha()
        trailView.points = points
        statusLabel.stringValue = text
        statusLabel.textColor = matched ? .labelColor : .secondaryLabelColor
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
        trailView.points = []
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

    private func positionOnTargetScreen() {
        let screen = builtInScreen() ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = screen else { return }

        let originX = (screen.frame.midX - panelSize.width / 2.0).rounded()
        let originY = (screen.frame.midY - panelSize.height / 2.0).rounded()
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

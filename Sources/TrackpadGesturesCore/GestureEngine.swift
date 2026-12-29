import Foundation

public struct GestureConfig: Equatable {
    /// Width of each edge strip in normalized [0, 1] trackpad X coordinates.
    public var edgeWidth: Double
    /// Height of bottom strip in normalized [0, 1] trackpad Y coordinates (0 = bottom).
    public var bottomStripHeight: Double
    /// Minimum vertical travel before an armed touch activates volume/brightness and freezes the cursor.
    public var verticalActivationThreshold: Double
    /// Minimum horizontal travel before an armed bottom-strip touch activates seek and freezes the cursor.
    public var horizontalActivationThreshold: Double
    /// Horizontal travel that disqualifies a non-corner edge touch before vertical activation.
    public var horizontalCancelThreshold: Double
    /// Vertical travel that disqualifies a non-corner bottom-strip touch before seek activation.
    public var verticalCancelThreshold: Double
    /// Change in output [0, 1] per full vertical trackpad traversal.
    public var volumeSensitivity: Double
    public var brightnessSensitivity: Double
    /// Horizontal travel per seek step.
    public var seekStepTravel: Double
    /// Maximum seek steps emitted in a single frame.
    public var maxSeekStepsPerFrame: Int
    /// Aspect-corrected stroke length before a drawn gesture activates and freezes the cursor.
    public var minDrawActivationLength: Double
    /// Trackpad physical width / height ratio used for drawing distance checks.
    public var trackpadAspectRatio: Double
    /// Contacts above either threshold are treated as palms and ignored.
    public var maxFingerSize: Double
    public var maxFingerMajorAxis: Double

    public init(
        edgeWidth: Double = 0.12,
        bottomStripHeight: Double = 0.15,
        verticalActivationThreshold: Double = 0.015,
        horizontalActivationThreshold: Double = 0.015,
        horizontalCancelThreshold: Double = 0.03,
        verticalCancelThreshold: Double = 0.03,
        volumeSensitivity: Double = 1.25,
        brightnessSensitivity: Double = 1.25,
        seekStepTravel: Double = 0.05,
        maxSeekStepsPerFrame: Int = 3,
        minDrawActivationLength: Double = 0.04,
        trackpadAspectRatio: Double = 1.55,
        maxFingerSize: Double = 3.0,
        maxFingerMajorAxis: Double = 18.0
    ) {
        self.edgeWidth = edgeWidth
        self.bottomStripHeight = bottomStripHeight
        self.verticalActivationThreshold = verticalActivationThreshold
        self.horizontalActivationThreshold = horizontalActivationThreshold
        self.horizontalCancelThreshold = horizontalCancelThreshold
        self.verticalCancelThreshold = verticalCancelThreshold
        self.volumeSensitivity = volumeSensitivity
        self.brightnessSensitivity = brightnessSensitivity
        self.seekStepTravel = seekStepTravel
        self.maxSeekStepsPerFrame = maxSeekStepsPerFrame
        self.minDrawActivationLength = minDrawActivationLength
        self.trackpadAspectRatio = trackpadAspectRatio
        self.maxFingerSize = maxFingerSize
        self.maxFingerMajorAxis = maxFingerMajorAxis
    }
}

public enum TouchPhase: Int32, Equatable {
    case notTracking = 0
    case startInRange = 1
    case hoverInRange = 2
    case makeTouch = 3
    case touching = 4
    case breakTouch = 5
    case lingerInRange = 6
    case outOfRange = 7

    public init(rawState: Int32) {
        self = TouchPhase(rawValue: rawState) ?? .notTracking
    }

    public var isContact: Bool {
        self == .makeTouch || self == .touching
    }
}

public struct TouchSample: Equatable {
    public let id: Int
    public let phase: TouchPhase
    /// Normalized [0, 1], 0 = left edge, 1 = right edge.
    public let x: Double
    /// Normalized [0, 1], 0 = bottom edge, 1 = top edge.
    public let y: Double
    public let size: Double
    public let majorAxis: Double

    public init(
        id: Int,
        phase: TouchPhase,
        x: Double,
        y: Double,
        size: Double = 1.0,
        majorAxis: Double = 8.0
    ) {
        self.id = id
        self.phase = phase
        self.x = x
        self.y = y
        self.size = size
        self.majorAxis = majorAxis
    }
}

public enum GestureTarget: Equatable {
    case volume
    case brightness
    case seek
    case draw
}

public struct GestureUpdate: Equatable {
    public var isActive: Bool
    public var target: GestureTarget?
    /// Signed change in normalized [0, 1] range to add to the current target level.
    public var delta: Double
    /// Signed seek steps for `.seek` (>0 = Right Arrow, <0 = Left Arrow).
    public var seekSteps: Int
    public var shouldFreezeCursor: Bool
    /// Live stroke points while a draw gesture is active.
    public var drawPoints: [StrokePoint]
    /// Completed stroke emitted once when the finger lifts with Command still held.
    public var completedDrawStroke: [StrokePoint]?
    /// True if an active draw gesture was cancelled rather than completed.
    public var didCancelDraw: Bool

    public init(
        isActive: Bool,
        target: GestureTarget?,
        delta: Double,
        seekSteps: Int = 0,
        shouldFreezeCursor: Bool,
        drawPoints: [StrokePoint] = [],
        completedDrawStroke: [StrokePoint]? = nil,
        didCancelDraw: Bool = false
    ) {
        self.isActive = isActive
        self.target = target
        self.delta = delta
        self.seekSteps = seekSteps
        self.shouldFreezeCursor = shouldFreezeCursor
        self.drawPoints = drawPoints
        self.completedDrawStroke = completedDrawStroke
        self.didCancelDraw = didCancelDraw
    }

    public static let inactive = GestureUpdate(
        isActive: false,
        target: nil,
        delta: 0,
        seekSteps: 0,
        shouldFreezeCursor: false
    )
}

/// Pure, deterministic state machine for Command + edge/bottom/drawn trackpad gestures.
public final class GestureEngine {
    private enum ArmedCandidates: Equatable {
        case verticalOnly(GestureTarget)
        case horizontalOnly
        case corner(vertical: GestureTarget)
    }

    private enum State: Equatable {
        case idle
        case armed(id: Int, candidates: ArmedCandidates, startX: Double, startY: Double)
        case armedDraw(id: Int, points: [StrokePoint], length: Double)
        case activeVertical(id: Int, target: GestureTarget, lastY: Double)
        case activeSeek(id: Int, lastX: Double, remainder: Double)
        case activeDraw(id: Int, points: [StrokePoint])
        case lockedOut
    }

    public let config: GestureConfig
    private var state: State = .idle
    /// Tracks all touch IDs currently on the trackpad (including palms) so a finger
    /// that started outside the edge or without Command can never trigger mid-touch.
    private var knownContactIDs: Set<Int> = []

    public init(config: GestureConfig = GestureConfig()) {
        self.config = config
    }

    public var isGestureActive: Bool {
        switch state {
        case .activeVertical, .activeSeek, .activeDraw:
            return true
        case .idle, .armed, .armedDraw, .lockedOut:
            return false
        }
    }

    public static func clampUnit(_ value: Double) -> Double {
        min(1.0, max(0.0, value))
    }

    @discardableResult
    public func processFrame(
        touches: [TouchSample],
        commandDown: Bool,
        drawingEnabled: Bool = false
    ) -> GestureUpdate {
        let touchingAll = touches.filter { $0.phase.isContact }
        let previousKnown = knownContactIDs
        knownContactIDs = Set(touchingAll.map(\.id))

        let fingers = touchingAll.filter { !isPalm($0) }

        guard !fingers.isEmpty else {
            let completedStroke: [StrokePoint]?
            let cancelledDraw: Bool
            if case .activeDraw(_, let points) = state {
                if commandDown {
                    completedStroke = points
                    cancelledDraw = false
                } else {
                    completedStroke = nil
                    cancelledDraw = true
                }
            } else {
                completedStroke = nil
                cancelledDraw = false
            }
            state = .idle
            return GestureUpdate(
                isActive: false,
                target: nil,
                delta: 0,
                seekSteps: 0,
                shouldFreezeCursor: false,
                completedDrawStroke: completedStroke,
                didCancelDraw: cancelledDraw
            )
        }

        if fingers.count > 1 {
            // Second finger cancels any armed/active gesture and locks out until all fingers lift.
            let wasDrawing: Bool
            if case .activeDraw = state {
                wasDrawing = true
            } else {
                wasDrawing = false
            }
            if state != .idle {
                state = .lockedOut
            }
            return GestureUpdate(
                isActive: false,
                target: nil,
                delta: 0,
                shouldFreezeCursor: false,
                didCancelDraw: wasDrawing
            )
        }

        let finger = fingers[0]
        let isTouchBegin = finger.phase == .makeTouch || !previousKnown.contains(finger.id)

        switch state {
        case .lockedOut:
            return .inactive

        case .idle:
            guard commandDown, isTouchBegin else {
                return .inactive
            }
            if let candidates = armedCandidates(for: finger) {
                state = .armed(
                    id: finger.id,
                    candidates: candidates,
                    startX: finger.x,
                    startY: finger.y
                )
                return .inactive
            }
            if drawingEnabled {
                state = .armedDraw(
                    id: finger.id,
                    points: [StrokePoint(x: finger.x, y: finger.y)],
                    length: 0
                )
            }
            return .inactive

        case .armed(let activeID, let candidates, let startX, let startY):
            guard commandDown, finger.id == activeID else {
                state = .lockedOut
                return .inactive
            }
            let dyTotal = finger.y - startY
            let dxTotal = finger.x - startX

            switch candidates {
            case .verticalOnly(let target):
                if abs(dxTotal) > config.horizontalCancelThreshold && abs(dxTotal) > abs(dyTotal) {
                    state = .lockedOut
                    return .inactive
                }
                if abs(dyTotal) >= config.verticalActivationThreshold {
                    state = .activeVertical(id: activeID, target: target, lastY: finger.y)
                    return GestureUpdate(
                        isActive: true,
                        target: target,
                        delta: scaledDelta(dyTotal, for: target),
                        shouldFreezeCursor: true
                    )
                }

            case .horizontalOnly:
                if abs(dyTotal) > config.verticalCancelThreshold && abs(dyTotal) > abs(dxTotal) {
                    state = .lockedOut
                    return .inactive
                }
                if abs(dxTotal) >= config.horizontalActivationThreshold {
                    let (steps, rem) = stepSeek(dx: dxTotal, remainder: 0)
                    state = .activeSeek(id: activeID, lastX: finger.x, remainder: rem)
                    return GestureUpdate(
                        isActive: true,
                        target: .seek,
                        delta: 0,
                        seekSteps: steps,
                        shouldFreezeCursor: true
                    )
                }

            case .corner(let verticalTarget):
                let verticalReady = abs(dyTotal) >= config.verticalActivationThreshold
                let horizontalReady = abs(dxTotal) >= config.horizontalActivationThreshold
                if verticalReady && abs(dyTotal) >= abs(dxTotal) {
                    state = .activeVertical(id: activeID, target: verticalTarget, lastY: finger.y)
                    return GestureUpdate(
                        isActive: true,
                        target: verticalTarget,
                        delta: scaledDelta(dyTotal, for: verticalTarget),
                        shouldFreezeCursor: true
                    )
                }
                if horizontalReady && abs(dxTotal) > abs(dyTotal) {
                    let (steps, rem) = stepSeek(dx: dxTotal, remainder: 0)
                    state = .activeSeek(id: activeID, lastX: finger.x, remainder: rem)
                    return GestureUpdate(
                        isActive: true,
                        target: .seek,
                        delta: 0,
                        seekSteps: steps,
                        shouldFreezeCursor: true
                    )
                }
            }
            return .inactive

        case .armedDraw(let activeID, var points, var length):
            guard commandDown, finger.id == activeID else {
                state = .lockedOut
                return .inactive
            }
            if let last = points.last {
                let seg = hypot((finger.x - last.x) * config.trackpadAspectRatio, finger.y - last.y)
                if seg > 1e-4 {
                    points.append(StrokePoint(x: finger.x, y: finger.y))
                    length += seg
                }
            }
            if length >= config.minDrawActivationLength {
                state = .activeDraw(id: activeID, points: points)
                return GestureUpdate(
                    isActive: true,
                    target: .draw,
                    delta: 0,
                    shouldFreezeCursor: true,
                    drawPoints: points
                )
            }
            state = .armedDraw(id: activeID, points: points, length: length)
            return .inactive

        case .activeVertical(let activeID, let target, let lastY):
            guard commandDown, finger.id == activeID else {
                state = .lockedOut
                return .inactive
            }
            let dy = finger.y - lastY
            state = .activeVertical(id: activeID, target: target, lastY: finger.y)
            return GestureUpdate(
                isActive: true,
                target: target,
                delta: scaledDelta(dy, for: target),
                shouldFreezeCursor: true
            )

        case .activeSeek(let activeID, let lastX, let remainder):
            guard commandDown, finger.id == activeID else {
                state = .lockedOut
                return .inactive
            }
            let dx = finger.x - lastX
            let (steps, newRemainder) = stepSeek(dx: dx, remainder: remainder)
            state = .activeSeek(id: activeID, lastX: finger.x, remainder: newRemainder)
            return GestureUpdate(
                isActive: true,
                target: .seek,
                delta: 0,
                seekSteps: steps,
                shouldFreezeCursor: true
            )

        case .activeDraw(let activeID, var points):
            guard commandDown, finger.id == activeID else {
                state = .lockedOut
                return GestureUpdate(
                    isActive: false,
                    target: nil,
                    delta: 0,
                    shouldFreezeCursor: false,
                    didCancelDraw: true
                )
            }
            if let last = points.last {
                let seg = hypot((finger.x - last.x) * config.trackpadAspectRatio, finger.y - last.y)
                if seg > 1e-4 {
                    points.append(StrokePoint(x: finger.x, y: finger.y))
                }
            }
            state = .activeDraw(id: activeID, points: points)
            return GestureUpdate(
                isActive: true,
                target: .draw,
                delta: 0,
                shouldFreezeCursor: true,
                drawPoints: points
            )
        }
    }

    /// Cancels any armed/active gesture due to key press, mouse click, or Command release.
    /// Prevents resumption until all fingers lift.
    @discardableResult
    public func cancelFromInputEvent() -> GestureUpdate {
        let wasDrawing: Bool
        switch state {
        case .activeDraw:
            wasDrawing = true
            state = .lockedOut
        case .armed, .armedDraw, .activeVertical, .activeSeek:
            wasDrawing = false
            state = .lockedOut
        case .idle:
            wasDrawing = false
            if !knownContactIDs.isEmpty {
                state = .lockedOut
            }
        case .lockedOut:
            wasDrawing = false
        }
        return GestureUpdate(
            isActive: false,
            target: nil,
            delta: 0,
            shouldFreezeCursor: false,
            didCancelDraw: wasDrawing
        )
    }

    /// Full reset for sleep, device loss, menu disable, or quit.
    @discardableResult
    public func reset() -> GestureUpdate {
        state = .idle
        knownContactIDs.removeAll()
        return .inactive
    }

    private func isPalm(_ sample: TouchSample) -> Bool {
        sample.size > config.maxFingerSize || sample.majorAxis > config.maxFingerMajorAxis
    }

    private func armedCandidates(for sample: TouchSample) -> ArmedCandidates? {
        let verticalTarget: GestureTarget?
        if sample.x <= config.edgeWidth {
            verticalTarget = .brightness
        } else if sample.x >= (1.0 - config.edgeWidth) {
            verticalTarget = .volume
        } else {
            verticalTarget = nil
        }

        let inBottom = sample.y <= config.bottomStripHeight
        switch (verticalTarget, inBottom) {
        case (let target?, true):
            return .corner(vertical: target)
        case (let target?, false):
            return .verticalOnly(target)
        case (nil, true):
            return .horizontalOnly
        case (nil, false):
            return nil
        }
    }

    private func stepSeek(dx: Double, remainder: Double) -> (steps: Int, newRemainder: Double) {
        let step = max(1e-6, config.seekStepTravel)
        var total = remainder + dx
        var rawSteps = 0
        while total >= step {
            total -= step
            rawSteps += 1
        }
        while total <= -step {
            total += step
            rawSteps -= 1
        }
        let cap = max(1, config.maxSeekStepsPerFrame)
        let clampedSteps = max(-cap, min(cap, rawSteps))
        return (clampedSteps, total)
    }

    private func scaledDelta(_ dy: Double, for target: GestureTarget) -> Double {
        switch target {
        case .volume:
            return dy * config.volumeSensitivity
        case .brightness:
            return dy * config.brightnessSensitivity
        case .seek, .draw:
            return 0
        }
    }
}

/// Latches an initial [0, 1] level once per gesture and accumulates unrounded deltas
/// clamped to [0, 1], preventing quantization drift or hidden overshoot at bounds.
public struct LevelAccumulator: Equatable {
    public private(set) var target: Double?

    public init() {}

    public mutating func apply(delta: Double, readInitial: () -> Double?) -> Double? {
        if target == nil {
            guard let initial = readInitial() else { return nil }
            target = GestureEngine.clampUnit(initial)
        }
        guard let current = target else { return nil }
        let next = GestureEngine.clampUnit(current + delta)
        target = next
        return next
    }

    public mutating func reset() {
        target = nil
    }
}

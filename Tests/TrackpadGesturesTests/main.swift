import Foundation
import TrackpadGesturesCore

private var failures = 0

private func check(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if !condition {
        failures += 1
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
    }
}

private func checkApprox(
    _ actual: Double,
    _ expected: Double,
    tolerance: Double = 1e-6,
    _ message: String,
    file: String = #file,
    line: Int = #line
) {
    if abs(actual - expected) > tolerance {
        failures += 1
        fputs("FAIL [\(file):\(line)]: \(message) (actual=\(actual), expected=\(expected))\n", stderr)
    }
}

private func run(_ name: String, _ body: () -> Void) {
    let before = failures
    body()
    if failures == before {
        print("PASS: \(name)")
    }
}

// 1. Right edge + Command + vertical slide controls volume and freezes cursor
run("Right edge vertical slide adjusts volume and freezes cursor") {
    let engine = GestureEngine(config: GestureConfig(
        edgeWidth: 0.12,
        verticalActivationThreshold: 0.02,
        volumeSensitivity: 1.0
    ))

    var u = engine.processFrame(
        touches: [TouchSample(id: 1, phase: .makeTouch, x: 0.95, y: 0.50)],
        commandDown: true
    )
    check(!u.isActive && !u.shouldFreezeCursor, "Armed touch should not freeze cursor before vertical threshold")

    u = engine.processFrame(
        touches: [TouchSample(id: 1, phase: .touching, x: 0.95, y: 0.55)],
        commandDown: true
    )
    check(u.isActive && u.shouldFreezeCursor, "Vertical slide past threshold should activate and freeze cursor")
    check(u.target == .volume, "Right edge should target volume")
    checkApprox(u.delta, 0.05, "Initial activation delta should equal total vertical travel")

    u = engine.processFrame(
        touches: [TouchSample(id: 1, phase: .touching, x: 0.94, y: 0.60)],
        commandDown: true
    )
    check(u.isActive && u.shouldFreezeCursor, "Should remain active and frozen")
    checkApprox(u.delta, 0.05, "Incremental delta should equal frame dy")

    u = engine.processFrame(
        touches: [TouchSample(id: 1, phase: .breakTouch, x: 0.94, y: 0.60)],
        commandDown: true
    )
    check(!u.isActive && !u.shouldFreezeCursor, "Lifting finger should end gesture and release cursor")
}

// 2. Left edge + Command + vertical slide controls brightness
run("Left edge vertical slide adjusts brightness") {
    let engine = GestureEngine(config: GestureConfig(
        edgeWidth: 0.12,
        verticalActivationThreshold: 0.02,
        brightnessSensitivity: 1.5
    ))

    _ = engine.processFrame(
        touches: [TouchSample(id: 2, phase: .makeTouch, x: 0.05, y: 0.80)],
        commandDown: true
    )
    let u = engine.processFrame(
        touches: [TouchSample(id: 2, phase: .touching, x: 0.05, y: 0.70)],
        commandDown: true
    )
    check(u.isActive && u.shouldFreezeCursor, "Left edge slide should activate")
    check(u.target == .brightness, "Left edge should target brightness")
    checkApprox(u.delta, -0.15, "Downward slide should scale negative brightness delta")
}

// 3. Touch starting in center and sliding into edge must NOT start
run("Center touch sliding into edge does not start") {
    let engine = GestureEngine()
    _ = engine.processFrame(
        touches: [TouchSample(id: 3, phase: .makeTouch, x: 0.50, y: 0.50)],
        commandDown: true
    )
    let u1 = engine.processFrame(
        touches: [TouchSample(id: 3, phase: .touching, x: 0.95, y: 0.50)],
        commandDown: true
    )
    let u2 = engine.processFrame(
        touches: [TouchSample(id: 3, phase: .touching, x: 0.95, y: 0.70)],
        commandDown: true
    )
    check(!u1.isActive && !u2.isActive && !u2.shouldFreezeCursor, "Slide entering edge from center must not start")
}

// 4. Touch starting in edge without Command, then Command pressed mid-touch must NOT start
run("Edge touch without Command at touch-begin cannot start later") {
    let engine = GestureEngine()
    _ = engine.processFrame(
        touches: [TouchSample(id: 4, phase: .makeTouch, x: 0.95, y: 0.40)],
        commandDown: false
    )
    let u = engine.processFrame(
        touches: [TouchSample(id: 4, phase: .touching, x: 0.95, y: 0.55)],
        commandDown: true
    )
    check(!u.isActive && !u.shouldFreezeCursor, "Pressing Command after touch began must not start gesture")
}

// 5. Horizontal slide cancels and locks out until lift
run("Horizontal move before vertical activation locks out until lift") {
    let engine = GestureEngine(config: GestureConfig(
        edgeWidth: 0.12,
        verticalActivationThreshold: 0.02,
        horizontalCancelThreshold: 0.03
    ))
    _ = engine.processFrame(
        touches: [TouchSample(id: 5, phase: .makeTouch, x: 0.95, y: 0.50)],
        commandDown: true
    )
    let u1 = engine.processFrame(
        touches: [TouchSample(id: 5, phase: .touching, x: 0.90, y: 0.50)],
        commandDown: true
    )
    let u2 = engine.processFrame(
        touches: [TouchSample(id: 5, phase: .touching, x: 0.90, y: 0.70)],
        commandDown: true
    )
    check(!u1.isActive && !u2.isActive && !u2.shouldFreezeCursor, "Horizontal move must lock out until lift")
}

// 6. Second finger cancels and does not resume until finger lifts
run("Second finger cancels and stays locked out until lift") {
    let engine = GestureEngine()
    _ = engine.processFrame(
        touches: [TouchSample(id: 6, phase: .makeTouch, x: 0.95, y: 0.40)],
        commandDown: true
    )
    let active = engine.processFrame(
        touches: [TouchSample(id: 6, phase: .touching, x: 0.95, y: 0.50)],
        commandDown: true
    )
    check(active.isActive && active.shouldFreezeCursor, "Gesture should be active before 2nd finger")

    let cancelled = engine.processFrame(
        touches: [
            TouchSample(id: 6, phase: .touching, x: 0.95, y: 0.50),
            TouchSample(id: 7, phase: .makeTouch, x: 0.50, y: 0.50)
        ],
        commandDown: true
    )
    check(!cancelled.isActive && !cancelled.shouldFreezeCursor, "Second finger must cancel and unfreeze cursor")

    let afterSecondLifts = engine.processFrame(
        touches: [TouchSample(id: 6, phase: .touching, x: 0.95, y: 0.65)],
        commandDown: true
    )
    check(!afterSecondLifts.isActive && !afterSecondLifts.shouldFreezeCursor, "Must not resume before finger lifts")

    // Lift all fingers, then start fresh.
    _ = engine.processFrame(touches: [], commandDown: true)
    _ = engine.processFrame(
        touches: [TouchSample(id: 8, phase: .makeTouch, x: 0.95, y: 0.40)],
        commandDown: true
    )
    let restarted = engine.processFrame(
        touches: [TouchSample(id: 8, phase: .touching, x: 0.95, y: 0.50)],
        commandDown: true
    )
    check(restarted.isActive && restarted.shouldFreezeCursor, "Fresh touch after lift should work")
}

// 7. Input event cancellation (key press or click) & Command release do not resume until lift
run("Key press, click, and Command release cancel and prevent resume until lift") {
    let engine = GestureEngine()

    // Key press / click cancel
    _ = engine.processFrame(touches: [TouchSample(id: 9, phase: .makeTouch, x: 0.05, y: 0.40)], commandDown: true)
    _ = engine.processFrame(touches: [TouchSample(id: 9, phase: .touching, x: 0.05, y: 0.50)], commandDown: true)
    check(engine.isGestureActive, "Expected active before cancelFromInputEvent")

    let cancelUpdate = engine.cancelFromInputEvent()
    check(!cancelUpdate.isActive && !cancelUpdate.shouldFreezeCursor && !engine.isGestureActive, "cancelFromInputEvent must stop gesture")

    let stillDown = engine.processFrame(touches: [TouchSample(id: 9, phase: .touching, x: 0.05, y: 0.65)], commandDown: true)
    check(!stillDown.isActive && !stillDown.shouldFreezeCursor, "Must not resume after key/click until lift")

    _ = engine.processFrame(touches: [], commandDown: true)

    // Command release cancel
    _ = engine.processFrame(touches: [TouchSample(id: 10, phase: .makeTouch, x: 0.95, y: 0.40)], commandDown: true)
    _ = engine.processFrame(touches: [TouchSample(id: 10, phase: .touching, x: 0.95, y: 0.50)], commandDown: true)
    let cmdReleased = engine.processFrame(touches: [TouchSample(id: 10, phase: .touching, x: 0.95, y: 0.55)], commandDown: false)
    check(!cmdReleased.isActive && !cmdReleased.shouldFreezeCursor, "Command release must cancel gesture")

    let cmdRepressed = engine.processFrame(touches: [TouchSample(id: 10, phase: .touching, x: 0.95, y: 0.65)], commandDown: true)
    check(!cmdRepressed.isActive && !cmdRepressed.shouldFreezeCursor, "Re-pressing Command mid-touch must not resume")
}

// 8. Palm-sized contacts are ignored (neither trigger nor cancel)
run("Palm-sized contacts are ignored") {
    let engine = GestureEngine(config: GestureConfig(maxFingerSize: 3.0, maxFingerMajorAxis: 18.0))

    // Palm on edge should not start
    _ = engine.processFrame(
        touches: [TouchSample(id: 11, phase: .makeTouch, x: 0.95, y: 0.40, size: 5.5, majorAxis: 24.0)],
        commandDown: true
    )
    let palmSlide = engine.processFrame(
        touches: [TouchSample(id: 11, phase: .touching, x: 0.95, y: 0.55, size: 5.5, majorAxis: 24.0)],
        commandDown: true
    )
    check(!palmSlide.isActive && !palmSlide.shouldFreezeCursor, "Palm contact must not start gesture")

    _ = engine.processFrame(touches: [], commandDown: true)

    // Resting palm should not cancel valid finger gesture
    _ = engine.processFrame(
        touches: [TouchSample(id: 12, phase: .makeTouch, x: 0.95, y: 0.40)],
        commandDown: true
    )
    let withPalm = engine.processFrame(
        touches: [
            TouchSample(id: 12, phase: .touching, x: 0.95, y: 0.50),
            TouchSample(id: 13, phase: .makeTouch, x: 0.25, y: 0.15, size: 4.5, majorAxis: 22.0)
        ],
        commandDown: true
    )
    check(withPalm.isActive && withPalm.shouldFreezeCursor, "Resting palm must not cancel active finger gesture")
}

// 9. Unit clamping and reset
run("Clamping and reset behavior") {
    checkApprox(GestureEngine.clampUnit(-0.4), 0.0, "Negative values clamp to 0")
    checkApprox(GestureEngine.clampUnit(1.7), 1.0, "Values above 1 clamp to 1")
    checkApprox(GestureEngine.clampUnit(0.42), 0.42, "In-range values stay unchanged")

    let engine = GestureEngine()
    _ = engine.processFrame(touches: [TouchSample(id: 14, phase: .makeTouch, x: 0.95, y: 0.40)], commandDown: true)
    _ = engine.processFrame(touches: [TouchSample(id: 14, phase: .touching, x: 0.95, y: 0.50)], commandDown: true)
    check(engine.isGestureActive, "Should be active prior to reset")
    let resetUpdate = engine.reset()
    check(!resetUpdate.isActive && !resetUpdate.shouldFreezeCursor && !engine.isGestureActive, "reset must clear active state and release cursor")
}

// 10. LevelAccumulator: tiny deltas accumulate without quantization drift and clamp without hidden overshoot
run("LevelAccumulator accumulates tiny deltas and clamps without overshoot") {
    var acc = LevelAccumulator()
    var quantizedHardware = 0.50
    var readCount = 0

    // Simulate 100 tiny +0.001 steps written to a stepped (1/16) device; hardware must only be read once.
    for _ in 0..<100 {
        let level = acc.apply(delta: 0.001) {
            readCount += 1
            return quantizedHardware
        }
        check(level != nil, "Accumulator should return a level")
        if let level = level {
            quantizedHardware = (level * 16.0).rounded() / 16.0
        }
    }
    check(readCount == 1, "Hardware initial level must only be read once per gesture (readCount=\(readCount))")
    checkApprox(acc.target ?? -1, 0.60, "100 x 0.001 steps from 0.50 must reach 0.60 without sticking")

    // Upper clamp: pushing past 1.0 must not accumulate hidden overshoot.
    let atMax = acc.apply(delta: 0.50) { 0.0 }
    checkApprox(atMax ?? -1, 1.0, "Level should clamp at 1.0")
    let stillAtMax = acc.apply(delta: 0.25) { 0.0 }
    checkApprox(stillAtMax ?? -1, 1.0, "Additional positive delta should remain 1.0")
    let dropFromMax = acc.apply(delta: -0.05) { 0.0 }
    checkApprox(dropFromMax ?? -1, 0.95, "Dropping from 1.0 by -0.05 must immediately yield 0.95 (no overshoot)")

    // Lower clamp: pushing below 0.0 must not accumulate hidden undershoot.
    _ = acc.apply(delta: -1.10) { 0.0 }
    checkApprox(acc.target ?? -1, 0.0, "Level should clamp at 0.0")
    let stillAtMin = acc.apply(delta: -0.25) { 0.0 }
    checkApprox(stillAtMin ?? -1, 0.0, "Additional negative delta should remain 0.0")
    let riseFromMin = acc.apply(delta: 0.05) { 0.0 }
    checkApprox(riseFromMin ?? -1, 0.05, "Rising from 0.0 by +0.05 must immediately yield 0.05 (no undershoot)")

    // Reset discards latched target and forces a fresh initial read.
    acc.reset()
    check(acc.target == nil, "reset must discard running target")
    let reLatched = acc.apply(delta: 0.02) {
        readCount += 1
        return 0.25
    }
    check(readCount == 2, "After reset, next apply must re-read initial level")
    checkApprox(reLatched ?? -1, 0.27, "Re-latched level should apply delta to new initial read")
}

// 11. Bottom strip horizontal seek: steps, remainder, reversal, per-frame cap
run("Bottom strip seek steps, keeps remainder, reverses, and caps per frame") {
    let engine = GestureEngine(config: GestureConfig(
        edgeWidth: 0.12,
        bottomStripHeight: 0.15,
        horizontalActivationThreshold: 0.015,
        seekStepTravel: 0.05,
        maxSeekStepsPerFrame: 3
    ))

    // Start in bottom center strip with Command held
    var u = engine.processFrame(
        touches: [TouchSample(id: 20, phase: .makeTouch, x: 0.50, y: 0.08)],
        commandDown: true
    )
    check(!u.isActive && !u.shouldFreezeCursor, "Armed bottom-strip touch must not freeze cursor before threshold")

    // Activate horizontally (+0.02 total, under 0.05 step travel yet)
    u = engine.processFrame(
        touches: [TouchSample(id: 20, phase: .touching, x: 0.52, y: 0.08)],
        commandDown: true
    )
    check(u.isActive && u.shouldFreezeCursor && u.target == .seek, "Horizontal move past threshold should activate seek and freeze cursor")
    check(u.seekSteps == 0, "0.02 travel should keep remainder without emitting step yet")

    // Move +0.035 -> total 0.055 -> emits +1 step, keeps +0.005 remainder
    u = engine.processFrame(
        touches: [TouchSample(id: 20, phase: .touching, x: 0.555, y: 0.08)],
        commandDown: true
    )
    check(u.seekSteps == 1, "Accumulated 0.055 travel should emit +1 step")

    // Reverse left by -0.025 -> remainder becomes -0.020 (0 steps)
    u = engine.processFrame(
        touches: [TouchSample(id: 20, phase: .touching, x: 0.530, y: 0.08)],
        commandDown: true
    )
    check(u.seekSteps == 0, "Partial reversal should accumulate negative remainder without firing yet")

    // Continue left by -0.035 -> remainder becomes -0.055 -> emits -1 step, keeps -0.005
    u = engine.processFrame(
        touches: [TouchSample(id: 20, phase: .touching, x: 0.495, y: 0.08)],
        commandDown: true
    )
    check(u.seekSteps == -1, "Reversal crossing -0.05 should emit -1 step")

    // Large single-frame jump (+0.40) must cap at maxSeekStepsPerFrame (3) and leave no backlog
    u = engine.processFrame(
        touches: [TouchSample(id: 20, phase: .touching, x: 0.895, y: 0.08)],
        commandDown: true
    )
    check(u.seekSteps == 3, "Single-frame burst must cap at maxSeekStepsPerFrame (3)")

    // Tiny follow-up (+0.005) must NOT emit leftover burst steps
    u = engine.processFrame(
        touches: [TouchSample(id: 20, phase: .touching, x: 0.900, y: 0.08)],
        commandDown: true
    )
    check(u.seekSteps == 0, "Capped burst must not leave queued step backlog")

    // Lift ends gesture and releases cursor
    u = engine.processFrame(touches: [], commandDown: true)
    check(!u.isActive && !u.shouldFreezeCursor, "Lifting finger must end seek and release cursor")
}

// 12. Bottom corners decide by first dominant direction
run("Bottom corners resolve by first dominant direction") {
    let engine = GestureEngine(config: GestureConfig(
        edgeWidth: 0.12,
        bottomStripHeight: 0.15,
        verticalActivationThreshold: 0.015,
        horizontalActivationThreshold: 0.015
    ))

    // Bottom-right corner + horizontal dominant -> seek
    _ = engine.processFrame(touches: [TouchSample(id: 21, phase: .makeTouch, x: 0.94, y: 0.06)], commandDown: true)
    let cornerSeek = engine.processFrame(touches: [TouchSample(id: 21, phase: .touching, x: 0.88, y: 0.07)], commandDown: true)
    check(cornerSeek.isActive && cornerSeek.target == .seek && cornerSeek.shouldFreezeCursor, "Bottom-right corner horizontal slide should select seek")

    _ = engine.processFrame(touches: [], commandDown: true)

    // Bottom-right corner + vertical dominant -> volume
    _ = engine.processFrame(touches: [TouchSample(id: 22, phase: .makeTouch, x: 0.94, y: 0.06)], commandDown: true)
    let cornerVol = engine.processFrame(touches: [TouchSample(id: 22, phase: .touching, x: 0.93, y: 0.10)], commandDown: true)
    check(cornerVol.isActive && cornerVol.target == .volume && cornerVol.shouldFreezeCursor, "Bottom-right corner vertical slide should select volume")

    _ = engine.processFrame(touches: [], commandDown: true)

    // Bottom-left corner + vertical dominant -> brightness
    _ = engine.processFrame(touches: [TouchSample(id: 23, phase: .makeTouch, x: 0.06, y: 0.06)], commandDown: true)
    let cornerBright = engine.processFrame(touches: [TouchSample(id: 23, phase: .touching, x: 0.07, y: 0.10)], commandDown: true)
    check(cornerBright.isActive && cornerBright.target == .brightness && cornerBright.shouldFreezeCursor, "Bottom-left corner vertical slide should select brightness")
}

// 13. Seek start rules and cancellation
run("Seek enforces strip-begin, Command-held, vertical-cancel, and input/2nd-finger cancellation") {
    let engine = GestureEngine(config: GestureConfig(
        edgeWidth: 0.12,
        bottomStripHeight: 0.15,
        horizontalActivationThreshold: 0.015,
        verticalCancelThreshold: 0.03
    ))

    // Center touch sliding down into bottom strip must NOT start seek
    _ = engine.processFrame(touches: [TouchSample(id: 24, phase: .makeTouch, x: 0.50, y: 0.40)], commandDown: true)
    _ = engine.processFrame(touches: [TouchSample(id: 24, phase: .touching, x: 0.50, y: 0.08)], commandDown: true)
    let fromCenter = engine.processFrame(touches: [TouchSample(id: 24, phase: .touching, x: 0.65, y: 0.08)], commandDown: true)
    check(!fromCenter.isActive && !fromCenter.shouldFreezeCursor, "Touch starting outside bottom strip must not start seek")

    _ = engine.processFrame(touches: [], commandDown: true)

    // Non-corner bottom strip moving vertically locks out instead of seeking
    _ = engine.processFrame(touches: [TouchSample(id: 25, phase: .makeTouch, x: 0.50, y: 0.08)], commandDown: true)
    _ = engine.processFrame(touches: [TouchSample(id: 25, phase: .touching, x: 0.50, y: 0.14)], commandDown: true)
    let verticalLockout = engine.processFrame(touches: [TouchSample(id: 25, phase: .touching, x: 0.65, y: 0.14)], commandDown: true)
    check(!verticalLockout.isActive, "Vertical movement in non-corner bottom strip must lock out until lift")

    _ = engine.processFrame(touches: [], commandDown: true)

    // Active seek cancelled by real key/click and stays locked out until lift
    _ = engine.processFrame(touches: [TouchSample(id: 26, phase: .makeTouch, x: 0.50, y: 0.08)], commandDown: true)
    let activeSeek = engine.processFrame(touches: [TouchSample(id: 26, phase: .touching, x: 0.58, y: 0.08)], commandDown: true)
    check(activeSeek.isActive && activeSeek.target == .seek, "Seek should be active before cancellation")

    _ = engine.cancelFromInputEvent()
    let afterCancel = engine.processFrame(touches: [TouchSample(id: 26, phase: .touching, x: 0.70, y: 0.08)], commandDown: true)
    check(!afterCancel.isActive && !afterCancel.shouldFreezeCursor, "Seek must not resume after input cancel until lift")

    _ = engine.processFrame(touches: [], commandDown: true)

    // Active seek cancelled by 2nd finger
    _ = engine.processFrame(touches: [TouchSample(id: 27, phase: .makeTouch, x: 0.50, y: 0.08)], commandDown: true)
    _ = engine.processFrame(touches: [TouchSample(id: 27, phase: .touching, x: 0.58, y: 0.08)], commandDown: true)
    let secondFinger = engine.processFrame(
        touches: [
            TouchSample(id: 27, phase: .touching, x: 0.64, y: 0.08),
            TouchSample(id: 28, phase: .makeTouch, x: 0.30, y: 0.40)
        ],
        commandDown: true
    )
    check(!secondFinger.isActive && !secondFinger.shouldFreezeCursor, "Second finger must cancel active seek")
}

// 14. SymbolRecognizer: M vs W, uniform scaling, aspect ratio, line rejection, margin/ambiguity
run("SymbolRecognizer distinguishes M vs W, rejects straight lines, and enforces margin") {
    let recognizer = SymbolRecognizer()

    let mStroke: [StrokePoint] = [
        StrokePoint(x: 0.20, y: 0.20),
        StrokePoint(x: 0.20, y: 0.80),
        StrokePoint(x: 0.50, y: 0.45),
        StrokePoint(x: 0.80, y: 0.80),
        StrokePoint(x: 0.80, y: 0.20)
    ]
    let wStroke: [StrokePoint] = [
        StrokePoint(x: 0.20, y: 0.80),
        StrokePoint(x: 0.20, y: 0.20),
        StrokePoint(x: 0.50, y: 0.55),
        StrokePoint(x: 0.80, y: 0.20),
        StrokePoint(x: 0.80, y: 0.80)
    ]
    let lineStroke: [StrokePoint] = [
        StrokePoint(x: 0.20, y: 0.20),
        StrokePoint(x: 0.50, y: 0.50),
        StrokePoint(x: 0.80, y: 0.80)
    ]
    let backAndForthLine: [StrokePoint] = [
        StrokePoint(x: 0.20, y: 0.50),
        StrokePoint(x: 0.80, y: 0.50),
        StrokePoint(x: 0.20, y: 0.50)
    ]

    check(recognizer.isStraightLine(lineStroke), "Diagonal straight line must be rejected")
    check(recognizer.isStraightLine(backAndForthLine), "Retraced straight line must be rejected")
    check(!recognizer.isStraightLine(mStroke), "M shape must not be rejected as straight line")
    check(!recognizer.isStraightLine(wStroke), "W shape must not be rejected as straight line")

    let macroM = MacroDefinition(
        name: "Music",
        samples: [mStroke, mStroke, mStroke],
        action: .openURL(urlString: "music://library")
    )
    let macroW = MacroDefinition(
        name: "Work",
        samples: [wStroke, wStroke, wStroke],
        action: .runShortcut(name: "WorkMode")
    )

    if case .matched(let matched, let score) = recognizer.match(stroke: mStroke, against: [macroM, macroW]) {
        check(matched.id == macroM.id, "M stroke must match M macro, not W")
        check(score >= recognizer.config.minMatchScore, "Match score should meet threshold")
    } else {
        check(false, "Expected M stroke to match macroM")
    }

    if case .matched(let matched, _) = recognizer.match(stroke: wStroke, against: [macroM, macroW]) {
        check(matched.id == macroW.id, "W stroke must match W macro, not M")
    } else {
        check(false, "Expected W stroke to match macroW")
    }

    // Uniform scaling check: a tall narrow V must stay narrow after normalization (not stretched to width=1.0).
    let narrowV: [StrokePoint] = [
        StrokePoint(x: 0.45, y: 0.80),
        StrokePoint(x: 0.50, y: 0.20),
        StrokePoint(x: 0.55, y: 0.80)
    ]
    if let normV = recognizer.normalize(narrowV) {
        let minX = normV.map(\.x).min() ?? 0
        let maxX = normV.map(\.x).max() ?? 0
        let minY = normV.map(\.y).min() ?? 0
        let maxY = normV.map(\.y).max() ?? 0
        check((maxX - minX) < (maxY - minY) * 0.5, "Uniform scaling must preserve narrow aspect ratio")
    } else {
        check(false, "Expected narrow V to normalize")
    }

    // Margin / ambiguity check: two nearly identical macros must fail margin check.
    let almostM: [StrokePoint] = [
        StrokePoint(x: 0.20, y: 0.21),
        StrokePoint(x: 0.21, y: 0.80),
        StrokePoint(x: 0.50, y: 0.46),
        StrokePoint(x: 0.79, y: 0.80),
        StrokePoint(x: 0.80, y: 0.21)
    ]
    let macroM2 = MacroDefinition(
        name: "Mail",
        samples: [almostM, almostM, almostM],
        action: .openApplication(path: "/System/Applications/Mail.app")
    )
    if case .noMatch = recognizer.match(stroke: mStroke, against: [macroM, macroM2]) {
        // Expected
    } else {
        check(false, "Ambiguous match within margin must return noMatch")
    }

    let conflict = recognizer.findTooSimilarMacro(samples: [almostM, almostM, almostM], existingMacros: [macroM])
    check(conflict?.macro.id == macroM.id, "Too-similar candidate macro must be flagged against existing macro")
}

// 15. MacroStore & URL validation: round-trip + corrupt file preserved as backup
run("MacroStore round-trip, URL validation, and corrupt file backup") {
    if case .failure = MacroAction.validateURL("https://example.com/watch?v=1") {
        check(false, "https URL should be valid")
    }
    if case .failure = MacroAction.validateURL("spotify:track:123") {
        check(false, "spotify URL should be valid")
    }
    if case .failure = MacroAction.validateURL("music://apple.com") {
        check(false, "music URL should be valid")
    }
    if case .success = MacroAction.validateURL("file:///etc/passwd") {
        check(false, "file:// URL must be rejected")
    }
    if case .success = MacroAction.validateURL("javascript:alert(1)") {
        check(false, "javascript: URL must be rejected")
    }

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("TrackpadGesturesTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fileURL = tempDir.appendingPathComponent("macros.json")
    let store = MacroStore(fileURL: fileURL)

    let sample: [StrokePoint] = [
        StrokePoint(x: 0.25, y: 0.25),
        StrokePoint(x: 0.25, y: 0.75),
        StrokePoint(x: 0.75, y: 0.25)
    ]
    let m1 = MacroDefinition(
        name: "TestURL",
        samples: [sample, sample, sample],
        action: .openURL(urlString: "https://example.com")
    )

    do {
        try store.save([m1])
        let loaded = store.load()
        check(loaded.errorMessage == nil, "Valid saved macros should load without error")
        check(loaded.macros == [m1], "Loaded macros should match saved macros")
    } catch {
        check(false, "Store save threw unexpected error: \(error)")
    }

    // Corrupt file test: must not crash, must keep backup, must not overwrite original corrupt file.
    let corruptText = "{ not valid json !!!"
    do {
        try corruptText.write(to: fileURL, atomically: true, encoding: .utf8)
        let corruptLoad = store.load()
        check(corruptLoad.macros.isEmpty, "Corrupt file load should return empty macro list")
        check(corruptLoad.errorMessage != nil, "Corrupt file load must report an error message")
        if let backup = corruptLoad.backupURL {
            check(FileManager.default.fileExists(atPath: backup.path), "Corrupt backup file must exist")
            let backupContents = try String(contentsOf: backup, encoding: .utf8)
            check(backupContents == corruptText, "Backup file must preserve corrupt contents")
        } else {
            check(false, "Corrupt file load must return a backupURL")
        }
        let originalAfterLoad = try String(contentsOf: fileURL, encoding: .utf8)
        check(originalAfterLoad == corruptText, "Load must not overwrite the corrupt file")
    } catch {
        check(false, "Corrupt file test threw unexpected error: \(error)")
    }
}

// 16. GestureEngine drawing rules: Command pre-held, center-only, min stroke length, lift vs cancel
run("GestureEngine drawing gesture rules") {
    let engine = GestureEngine(config: GestureConfig(
        edgeWidth: 0.12,
        bottomStripHeight: 0.15,
        minDrawActivationLength: 0.05,
        trackpadAspectRatio: 1.5
    ))

    // Disabled when no macros exist and not recording
    _ = engine.processFrame(touches: [TouchSample(id: 30, phase: .makeTouch, x: 0.40, y: 0.50)], commandDown: true, drawingEnabled: false)
    let disabledMove = engine.processFrame(touches: [TouchSample(id: 30, phase: .touching, x: 0.60, y: 0.70)], commandDown: true, drawingEnabled: false)
    check(!disabledMove.isActive && !disabledMove.shouldFreezeCursor, "Drawing must not arm when drawingEnabled is false")
    _ = engine.processFrame(touches: [], commandDown: true, drawingEnabled: false)

    // Command pressed AFTER finger is down must NOT start drawing (Command+Click safety)
    _ = engine.processFrame(touches: [TouchSample(id: 31, phase: .makeTouch, x: 0.40, y: 0.50)], commandDown: false, drawingEnabled: true)
    let lateCmd = engine.processFrame(touches: [TouchSample(id: 31, phase: .touching, x: 0.60, y: 0.70)], commandDown: true, drawingEnabled: true)
    check(!lateCmd.isActive && !lateCmd.shouldFreezeCursor, "Command pressed after touch-begin must not arm drawing")
    _ = engine.processFrame(touches: [], commandDown: true, drawingEnabled: true)

    // Valid drawing: starts in center with Command down, does not freeze until min stroke length, completes once on lift
    var u = engine.processFrame(touches: [TouchSample(id: 32, phase: .makeTouch, x: 0.40, y: 0.40)], commandDown: true, drawingEnabled: true)
    check(!u.isActive && !u.shouldFreezeCursor, "Initial touch must not freeze cursor yet")

    u = engine.processFrame(touches: [TouchSample(id: 32, phase: .touching, x: 0.41, y: 0.41)], commandDown: true, drawingEnabled: true)
    check(!u.isActive && !u.shouldFreezeCursor, "Tiny movement below minDrawActivationLength must not freeze cursor")

    u = engine.processFrame(touches: [TouchSample(id: 32, phase: .touching, x: 0.50, y: 0.70)], commandDown: true, drawingEnabled: true)
    check(u.isActive && u.target == .draw && u.shouldFreezeCursor, "Stroke past minDrawActivationLength must activate and freeze cursor")
    check(u.drawPoints.count >= 2, "Live drawPoints must be emitted")

    // Lift with Command still held emits completedDrawStroke once
    let lift = engine.processFrame(touches: [], commandDown: true, drawingEnabled: true)
    check(!lift.isActive && !lift.shouldFreezeCursor && !lift.didCancelDraw, "Lift with Command held must end freeze without cancel")
    check((lift.completedDrawStroke?.count ?? 0) >= 2, "Lift with Command held must emit completedDrawStroke")

    // Next empty frame must not re-fire
    let afterLift = engine.processFrame(touches: [], commandDown: true, drawingEnabled: true)
    check(afterLift.completedDrawStroke == nil, "Completed stroke must fire only once")

    // Releasing Command mid-draw cancels and does not emit completedDrawStroke on lift
    _ = engine.processFrame(touches: [TouchSample(id: 33, phase: .makeTouch, x: 0.40, y: 0.40)], commandDown: true, drawingEnabled: true)
    _ = engine.processFrame(touches: [TouchSample(id: 33, phase: .touching, x: 0.55, y: 0.70)], commandDown: true, drawingEnabled: true)
    let cmdUp = engine.processFrame(touches: [TouchSample(id: 33, phase: .touching, x: 0.60, y: 0.70)], commandDown: false, drawingEnabled: true)
    check(!cmdUp.isActive && !cmdUp.shouldFreezeCursor && cmdUp.didCancelDraw, "Releasing Command must cancel drawing")
    let liftAfterCancel = engine.processFrame(touches: [], commandDown: false, drawingEnabled: true)
    check(liftAfterCancel.completedDrawStroke == nil, "Cancelled drawing must not emit completed stroke on lift")
}

if failures > 0 {
    fputs("\n\(failures) assertion(s) failed.\n", stderr)
    exit(1)
}
print("\nAll TrackpadGesturesCore tests passed.")
exit(0)

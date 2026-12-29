import Foundation

public struct RecognizerConfig: Equatable {
    public var resampleCount: Int
    /// Physical trackpad width / height ratio to make normalized x and y isotropic.
    public var trackpadAspectRatio: Double
    /// Minimum aspect-corrected arc length for a valid symbol.
    public var minStrokeLength: Double
    /// Maximum perpendicular deviation / diameter ratio considered a straight line.
    public var straightLineMaxDeviationRatio: Double
    /// Minimum template match score in [0, 1] required to accept a match.
    public var minMatchScore: Double
    /// Minimum score advantage over the second-best macro when >= 2 macros exist.
    public var minScoreMargin: Double
    /// Score threshold above which a new macro is rejected as too similar to an existing macro.
    public var similarityBlockThreshold: Double

    public init(
        resampleCount: Int = 64,
        trackpadAspectRatio: Double = 1.55,
        minStrokeLength: Double = 0.08,
        straightLineMaxDeviationRatio: Double = 0.12,
        minMatchScore: Double = 0.72,
        minScoreMargin: Double = 0.06,
        similarityBlockThreshold: Double = 0.80
    ) {
        self.resampleCount = resampleCount
        self.trackpadAspectRatio = trackpadAspectRatio
        self.minStrokeLength = minStrokeLength
        self.straightLineMaxDeviationRatio = straightLineMaxDeviationRatio
        self.minMatchScore = minMatchScore
        self.minScoreMargin = minScoreMargin
        self.similarityBlockThreshold = similarityBlockThreshold
    }
}

public enum SymbolMatchOutcome: Equatable {
    case matched(macro: MacroDefinition, score: Double)
    case noMatch(bestScore: Double, reason: String)
}

/// Non-rotation-invariant $1-style recognizer with aspect-ratio correction and uniform scaling.
public struct SymbolRecognizer {
    public let config: RecognizerConfig

    public init(config: RecognizerConfig = RecognizerConfig()) {
        self.config = config
    }

    public func isStraightLine(_ stroke: [StrokePoint]) -> Bool {
        let isotropic = toIsotropic(stroke)
        let totalLen = pathLength(isotropic)
        guard totalLen >= config.minStrokeLength else { return true }

        let resampled = resample(isotropic, count: config.resampleCount)
        guard resampled.count >= 2 else { return true }

        var maxDist = 0.0
        var endA = resampled[0]
        var endB = resampled[0]
        for i in 0..<resampled.count {
            for j in (i + 1)..<resampled.count {
                let d = distance(resampled[i], resampled[j])
                if d > maxDist {
                    maxDist = d
                    endA = resampled[i]
                    endB = resampled[j]
                }
            }
        }
        guard maxDist > 1e-6 else { return true }

        var maxPerp = 0.0
        for p in resampled {
            let perp = perpendicularDistance(p, lineStart: endA, lineEnd: endB)
            if perp > maxPerp {
                maxPerp = perp
            }
        }
        return (maxPerp / maxDist) < config.straightLineMaxDeviationRatio
    }

    public func normalize(_ stroke: [StrokePoint]) -> [StrokePoint]? {
        let isotropic = toIsotropic(stroke)
        guard pathLength(isotropic) >= config.minStrokeLength else { return nil }
        let resampled = resample(isotropic, count: config.resampleCount)
        return uniformScaleAndCenter(resampled)
    }

    public func match(stroke: [StrokePoint], against macros: [MacroDefinition]) -> SymbolMatchOutcome {
        guard !macros.isEmpty else {
            return .noMatch(bestScore: 0, reason: "No macros configured")
        }
        guard !isStraightLine(stroke), let candidate = normalize(stroke) else {
            return .noMatch(bestScore: 0, reason: "Stroke too simple")
        }

        var scored: [(macro: MacroDefinition, score: Double)] = []
        scored.reserveCapacity(macros.count)

        for macro in macros {
            var bestForMacro = 0.0
            for sample in macro.samples {
                if let template = normalize(sample) {
                    let s = similarityScore(candidate, template)
                    if s > bestForMacro {
                        bestForMacro = s
                    }
                }
            }
            scored.append((macro, bestForMacro))
        }

        scored.sort { $0.score > $1.score }
        guard let best = scored.first else {
            return .noMatch(bestScore: 0, reason: "No match")
        }

        if best.score < config.minMatchScore {
            return .noMatch(bestScore: best.score, reason: "No match")
        }

        if scored.count >= 2 {
            let second = scored[1]
            if (best.score - second.score) < config.minScoreMargin {
                return .noMatch(bestScore: best.score, reason: "No match")
            }
        }

        return .matched(macro: best.macro, score: best.score)
    }

    /// Checks whether a candidate macro conflicts with any existing macro (excluding `excludingID`).
    public func findTooSimilarMacro(
        samples: [[StrokePoint]],
        existingMacros: [MacroDefinition],
        excludingID: UUID? = nil
    ) -> (macro: MacroDefinition, score: Double)? {
        let normalizedCandidateSamples = samples.compactMap { normalize($0) }
        guard !normalizedCandidateSamples.isEmpty else { return nil }

        var highestConflict: (macro: MacroDefinition, score: Double)?
        for existing in existingMacros where existing.id != excludingID {
            let existingTemplates = existing.samples.compactMap { normalize($0) }
            for cand in normalizedCandidateSamples {
                for tmpl in existingTemplates {
                    let score = similarityScore(cand, tmpl)
                    if score >= config.similarityBlockThreshold {
                        if highestConflict == nil || score > highestConflict!.score {
                            highestConflict = (existing, score)
                        }
                    }
                }
            }
        }
        return highestConflict
    }

    public func similarityScore(_ a: [StrokePoint], _ b: [StrokePoint]) -> Double {
        let count = min(a.count, b.count)
        guard count > 0 else { return 0 }
        var sum = 0.0
        for i in 0..<count {
            sum += distance(a[i], b[i])
        }
        let avgDist = sum / Double(count)
        let halfDiagonal = 0.5 * sqrt(2.0)
        return max(0.0, 1.0 - (avgDist / halfDiagonal))
    }

    private func toIsotropic(_ stroke: [StrokePoint]) -> [StrokePoint] {
        stroke.map { StrokePoint(x: $0.x * config.trackpadAspectRatio, y: $0.y) }
    }

    private func pathLength(_ points: [StrokePoint]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<points.count {
            total += distance(points[i - 1], points[i])
        }
        return total
    }

    private func resample(_ points: [StrokePoint], count: Int) -> [StrokePoint] {
        guard points.count >= 2, count >= 2 else { return points }
        let totalLen = pathLength(points)
        guard totalLen > 1e-9 else {
            return Array(repeating: points[0], count: count)
        }

        let step = totalLen / Double(count - 1)
        var working = points
        var result: [StrokePoint] = [working[0]]
        var accumulated = 0.0
        var i = 1

        while i < working.count {
            let d = distance(working[i - 1], working[i])
            if (accumulated + d) >= step {
                let t = (step - accumulated) / max(d, 1e-12)
                let nx = working[i - 1].x + t * (working[i].x - working[i - 1].x)
                let ny = working[i - 1].y + t * (working[i].y - working[i - 1].y)
                let q = StrokePoint(x: nx, y: ny)
                result.append(q)
                working.insert(q, at: i)
                accumulated = 0.0
                i += 1
                if result.count == count {
                    break
                }
            } else {
                accumulated += d
                i += 1
            }
        }

        while result.count < count {
            result.append(points[points.count - 1])
        }
        return result
    }

    private func uniformScaleAndCenter(_ points: [StrokePoint]) -> [StrokePoint]? {
        guard !points.isEmpty else { return nil }
        var minX = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude

        for p in points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }

        let span = max(maxX - minX, maxY - minY)
        guard span > 1e-6 else { return nil }
        let scale = 1.0 / span

        let scaled = points.map { StrokePoint(x: $0.x * scale, y: $0.y * scale) }
        var cx = 0.0
        var cy = 0.0
        for p in scaled {
            cx += p.x
            cy += p.y
        }
        cx /= Double(scaled.count)
        cy /= Double(scaled.count)

        return scaled.map { StrokePoint(x: $0.x - cx, y: $0.y - cy) }
    }

    private func distance(_ a: StrokePoint, _ b: StrokePoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }

    private func perpendicularDistance(_ p: StrokePoint, lineStart a: StrokePoint, lineEnd b: StrokePoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let denom = hypot(dx, dy)
        guard denom > 1e-12 else { return distance(p, a) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / denom
    }
}

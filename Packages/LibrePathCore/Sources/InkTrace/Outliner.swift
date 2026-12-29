import Foundation
import InkGeometry

/// Walks around the areas of a map of numbered pixels and draws smooth curves along the way.
struct Outliner {
    var width: Int
    var height: Int
    /// The number of the area each pixel belongs to, or a negative one for no area.
    var map: [Int32]
    /// Pixels of an area that lie under another one, where nobody sees its edge.
    var hidden: [Bool]?
    /// The image itself. How far a colour reaches into the soft pixels at an edge tells where the edge
    /// lies between them.
    var image: PixelBuffer?
    /// The colour every pixel got, by number.
    var colors: [Int32] = []
    /// Whether areas share the curves between them, which then begin and end where three areas meet.
    var shares: Bool

    /// How far curves may stray from the pixels.
    var tolerance: Double
    var smoothness: Double
    /// Pixels of this image for one of an image 1000 pixels long.
    var unit: Double

    private struct Corner {
        var x, y: Int32
        var point: Vec2 { Vec2(Double(x), Double(y)) }
    }

    private struct ChainKey: Hashable { var from, to: Int }

    private func number(_ x: Int, _ y: Int) -> Int32 {
        x >= 0 && y >= 0 && x < width && y < height ? map[y * width + x] : -1
    }

    /// The outlines of every area, wound so that holes go the other way round.
    func outlines(isCancelled: () -> Bool) -> [Int32: [PathData]]? {
        var result: [Int32: [PathData]] = [:]
        var walked = [Bool](repeating: false, count: map.count)
        var chains: [ChainKey: [BezierSegment]] = [:]
        for y in 0..<height {
            if y & 63 == 0, isCancelled() { return nil }
            for x in 0..<width {
                let i = y * width + x
                let own = map[i]
                guard own >= 0, !walked[i], number(x, y - 1) != own else { continue }
                let loop = walk(from: (x, y), around: own, &walked)
                let segments = curves(along: loop, &chains)
                if segments.count > 1 { result[own, default: []].append(PathData(segments: segments, closed: true)) }
            }
        }
        return result
    }

    private struct Loop {
        var corners: [Corner] = []
        /// Whether the step after each corner runs under another area.
        var under: [Bool] = []
        /// The places the outline passes, one for every step.
        var middles: [Vec2] = []
    }

    /// Follows the edge with the area on the right. Pixels that only touch at a corner count as apart.
    private func walk(from start: (x: Int, y: Int), around own: Int32, _ walked: inout [Bool]) -> Loop {
        var loop = Loop()
        var (x, y, direction) = (start.x, start.y, 0)
        repeat {
            // The pixel to the right of the step about to be taken.
            let inside = switch direction {
            case 0: (x, y)
            case 1: (x - 1, y)
            case 2: (x - 1, y - 1)
            default: (x, y - 1)
            }
            let index = inside.1 * width + inside.0
            if direction == 0 { walked[index] = true }
            loop.corners.append(Corner(x: Int32(x), y: Int32(y)))
            loop.under.append(hidden?[index] ?? false)
            let outward = Self.outward[direction]
            let middle = Vec2(Double(x), Double(y)) + Self.forward[direction] * 0.5
            loop.middles.append(middle + Vec2(Double(outward.0), Double(outward.1)) * shift(inside, outward))
            let right, left: Int32
            switch direction {
            case 0:
                x += 1
                (right, left) = (number(x, y), number(x, y - 1))
            case 1:
                y += 1
                (right, left) = (number(x - 1, y), number(x, y))
            case 2:
                x -= 1
                (right, left) = (number(x - 1, y - 1), number(x - 1, y))
            default:
                y -= 1
                (right, left) = (number(x, y - 1), number(x - 1, y - 1))
            }
            if right != own { direction = (direction + 1) & 3 } else if left == own { direction = (direction + 3) & 3 }
        } while x != start.x || y != start.y || direction != 0
        return loop
    }

    private static let forward = [Vec2(1, 0), Vec2(0, 1), Vec2(-1, 0), Vec2(0, -1)]
    private static let outward = [(0, -1), (1, 0), (0, 1), (-1, 0)]

    /// How far the edge between two pixels lies outside the inner one, from the shades of both
    /// compared with the pixels behind them.
    private func shift(_ inside: (Int, Int), _ way: (Int, Int)) -> Double {
        guard let image else { return 0 }
        func pixel(_ steps: Int) -> Int? {
            let x = inside.0 + way.0 * steps, y = inside.1 + way.1 * steps
            return x >= 0 && y >= 0 && x < width && y < height ? y * width + x : nil
        }
        guard let p = pixel(0), let q = pixel(1), hidden?[p] != true, colors[p] != colors[q] else { return 0 }
        var a = p, b = q
        if let behind = pixel(-1), colors[behind] == colors[p] { a = behind }
        if let behind = pixel(2), colors[behind] == colors[q] { b = behind }
        func value(_ i: Int, _ channel: Int) -> Double { Double(image.rgba[i * 4 + channel]) }
        // Towards a see-through part only the alpha tells.
        let channels = min(value(a, 3), value(b, 3)) < 128 ? 3..<4 : 0..<3
        var (length, own, other) = (0.0, 0.0, 0.0)
        for channel in channels {
            let span = value(a, channel) - value(b, channel)
            length += span * span
            own += (value(p, channel) - value(b, channel)) * span
            other += (value(q, channel) - value(b, channel)) * span
        }
        guard length > 400 else { return 0 }
        return min(0.75, max(-0.75, min(1, max(0, own / length)) + min(1, max(0, other / length)) - 1))
    }

    /// Whether more than two edges meet here.
    private func isJunction(_ c: Corner) -> Bool {
        let x = Int(c.x), y = Int(c.y)
        let a = number(x - 1, y - 1), b = number(x, y - 1), c = number(x, y), d = number(x - 1, y)
        return (a != b ? 1 : 0) + (b != c ? 1 : 0) + (c != d ? 1 : 0) + (d != a ? 1 : 0) > 2
    }

    private func index(_ c: Corner) -> Int { Int(c.y) * (width + 1) + Int(c.x) }

    // MARK: Curves

    private func curves(along loop: Loop, _ chains: inout [ChainKey: [BezierSegment]]) -> [BezierSegment] {
        let n = loop.corners.count
        let ends = shares ? loop.corners.indices.filter { isJunction(loop.corners[$0]) } : []
        guard let first = ends.first else {
            guard shares else { return closed(loop.corners, loop.middles, loop.under) }
            // Both neighbours have to start at the same place and go the same way.
            let start = loop.corners.indices.min { index(loop.corners[$0]) < index(loop.corners[$1]) }!
            let turned = (0..<n).map { loop.corners[(start + $0) % n] }
            let middles = (0..<n).map { loop.middles[(start + $0) % n] }
            let isForward = index(turned[1]) < index(turned[n - 1])
            let ordered = isForward ? turned : [turned[0]] + turned.dropFirst().reversed()
            let key = ChainKey(from: index(turned[0]), to: -1)
            let segments = chains[key] ?? closed(ordered, isForward ? middles : middles.reversed(),
                                                 Array(repeating: false, count: n))
            chains[key] = segments
            return isForward ? segments : Self.reversed(segments)
        }
        var result: [BezierSegment] = []
        for (k, start) in ends.enumerated() {
            let end = k + 1 < ends.count ? ends[k + 1] : first + n
            let chain = (start...end).map { loop.corners[$0 % n] }
            // A chain is known by its first step, seen from either end.
            let key = ChainKey(from: index(chain[0]), to: index(chain[1]))
            let back = ChainKey(from: index(chain[chain.count - 1]), to: index(chain[chain.count - 2]))
            if let known = chains[back] {
                result += Self.reversed(known)
            } else {
                let middles = (start..<end).map { loop.middles[$0 % n] }
                let segments = open(chain, middles, Array(repeating: false, count: chain.count - 1))
                chains[key] = segments
                result += segments
            }
        }
        return result
    }

    private static func reversed(_ segments: [BezierSegment]) -> [BezierSegment] { segments.reversed().map { $0.reversed() } }

    private var arm: Int { max(4, Int((4 * unit).rounded())) }

    /// Places where the outline turns sharply, or meets the frame of the image.
    private func sharp(_ corners: [Corner], _ under: [Bool], closed: Bool) -> [Bool] {
        let n = corners.count
        var result = [Bool](repeating: false, count: n)
        func at(_ i: Int) -> Vec2 { closed ? corners[(i + n) % n].point : corners[min(n - 1, max(0, i))].point }
        func onFrame(_ i: Int) -> Bool {
            let a = at(i), b = at(i + 1)
            return (a.x == b.x && (a.x == 0 || a.x == Double(width))) || (a.y == b.y && (a.y == 0 || a.y == Double(height)))
        }
        let reach = min(arm, max(2, n / 8))
        let limit = smoothness >= 95 ? Double.infinity : (48 + 0.42 * smoothness) * .pi / 180
        var turns = [Double](repeating: 0, count: n)
        for i in 0..<n where closed || (i > 0 && i < n - 1) {
            let before = at(i) - at(i - reach), after = at(i + reach) - at(i)
            turns[i] = abs(atan2(before.cross(after), before.dot(after)))
        }
        for i in 0..<n where closed || (i > 0 && i < n - 1) {
            if onFrame(i - 1) != onFrame(i) || under[(i + under.count - 1) % under.count] != under[i % under.count] {
                result[i] = true
                continue
            }
            let isFrameCorner = onFrame(i) && at(i) - at(i - 1) != at(i + 1) - at(i)
            guard isFrameCorner || turns[i] > limit else { continue }
            var isPeak = true
            for k in 1...reach where !isFrameCorner {
                let before = closed ? (i - k + n) % n : max(0, i - k), after = closed ? (i + k) % n : min(n - 1, i + k)
                if turns[before] >= turns[i] || turns[after] > turns[i] { isPeak = false }
            }
            if isPeak { result[i] = true }
        }
        return result
    }

    private func closed(_ corners: [Corner], _ middles: [Vec2], _ under: [Bool]) -> [BezierSegment] {
        let n = corners.count
        let sharp = sharp(corners, under, closed: true)
        guard let first = sharp.firstIndex(of: true) else {
            var points = n < 16 ? middles : smoothed(middles, closed: true)
            let direction = (points[2 % n] - points[n - 2]).normalized
            points.append(points[0])
            let segments = CurveFit.segments(for: points, error: tolerance, startTangent: direction, endTangent: direction * -1)
            // A dot of a pixel or two is smaller than what a curve may stray by.
            return segments.count > 1 ? segments : zip(points, points.dropFirst()).map { BezierSegment(line: $0, $1) }
        }
        let turned = (0...n).map { corners[(first + $0) % n] }
        return open(turned, (0..<n).map { middles[(first + $0) % n] }, (0..<n).map { under[(first + $0) % n] }, (0...n).map { sharp[(first + $0) % n] },
                    closes: true)
    }

    private func open(_ corners: [Corner], _ middles: [Vec2], _ under: [Bool], _ sharp: [Bool]? = nil,
                      closes: Bool = false) -> [BezierSegment] {
        let sharp = sharp ?? self.sharp(corners, under, closed: false)
        let ends = [0] + (1..<corners.count).filter { $0 == corners.count - 1 || sharp[$0] }
        // The middles of the pixels' edges are closer to the line they stand for than the corners are.
        var runs = zip(ends, ends.dropFirst()).map { Array(middles[$0..<$1]) }
        let lines = runs.map(line)

        // The pixel at a corner is often missing or half there. Where two sides are straight, they
        // meet in the true corner.
        var places = ends.map { corners[$0].point }
        for k in places.indices {
            let isLast = k == places.count - 1
            guard closes ? !isLast : k > 0 && !isLast else { continue }
            let before = (k + runs.count - 1) % runs.count, after = k % runs.count
            if under[ends[before]] != under[ends[after]] {
                // Where three colours meet, the last pixels are a mix of them all. The visible side
                // goes on under the other shape the way it was heading.
                let isBefore = under[ends[after]]
                if let place = trim(&runs[isBefore ? before : after], atEnd: isBefore) { places[k] = place }
                continue
            }
            let meeting: Vec2
            switch (lines[before], lines[after]) {
            case (let a?, let b?) where abs(a.along.cross(b.along)) > 0.2:
                meeting = a.point + a.along * ((b.point - a.point).cross(b.along) / a.along.cross(b.along))
            case (let line?, _), (_, let line?):
                meeting = line.point + line.along * (places[k] - line.point).dot(line.along)
            default: continue
            }
            if meeting.distance(to: places[k]) < 2 * unit { places[k] = meeting }
        }
        if closes { places[places.count - 1] = places[0] }

        return runs.indices.flatMap { k in
            run(runs[k], from: places[k], to: places[k + 1], isLine: lines[k] != nil,
                error: under[ends[k]] ? tolerance * 2 : tolerance)
        }
    }

    /// Drops the last few places of a stretch and returns where it would have got to without them.
    private func trim(_ points: inout [Vec2], atEnd: Bool) -> Vec2? {
        let drop = Int((3 * unit).rounded(.up)), look = arm * 2
        guard points.count > drop + look + 2 else { return nil }
        if !atEnd { points.reverse() }
        defer { if !atEnd { points.reverse() } }
        let tip = points[points.count - 1]
        points.removeLast(drop)
        let last = points[points.count - 1]
        // Averages of a few places each, for a direction free of steps.
        let near = points.suffix(look / 2).reduce(Vec2.zero, +) / Double(look / 2)
        let far = points.dropLast(look / 2).suffix(look / 2).reduce(Vec2.zero, +) / Double(look / 2)
        return last + (near - far).normalized * last.distance(to: tip)
    }

    /// The straight line a stretch follows, if it does.
    private func line(_ points: [Vec2]) -> (point: Vec2, along: Vec2)? {
        guard points.count > 1 else { return nil }
        // The ends may already turn into the corner.
        let inner = points.count > 8 ? points.dropFirst(2).dropLast(2) : points[...]
        let middle = inner.reduce(Vec2.zero, +) / Double(inner.count)
        var (xx, xy, yy) = (0.0, 0.0, 0.0)
        for p in inner {
            let d = p - middle
            (xx, xy, yy) = (xx + d.x * d.x, xy + d.x * d.y, yy + d.y * d.y)
        }
        let angle = atan2(2 * xy, xx - yy) / 2
        var along = Vec2(cos(angle), sin(angle))
        // Exactly level and upright lines stay so.
        if xy == 0 { along = xx >= yy ? Vec2(1, 0) : Vec2(0, 1) }
        if along.dot(points[points.count - 1] - points[0]) < 0 { along = along * -1 }
        let limit = max(0.6, tolerance * 0.7)
        guard points.count < 3 || inner.allSatisfy({ abs(($0 - middle).cross(along)) < limit }) else { return nil }
        return (middle, along)
    }

    /// Evens out the steps of pixels. A shallow slope climbs one pixel in many, so this takes a good
    /// number of passes; no point moves further than a step is high.
    private func smoothed(_ points: [Vec2], closed: Bool) -> [Vec2] {
        let n = points.count
        guard n > 2 else { return points }
        let passes = Int((12 + smoothness * 0.6) * unit), limit = 0.6 + smoothness / 200
        var current = points, next = points
        for pass in 0..<(passes * 2) {
            // Every pass inwards is followed by one outwards, which keeps round shapes from shrinking.
            let strength = pass % 2 == 0 ? 0.5 : -0.52
            for i in closed ? 0..<n : 1..<(n - 1) {
                let before = current[i == 0 ? n - 1 : i - 1], after = current[i == n - 1 ? 0 : i + 1]
                let moved = current[i] + ((before + after) / 2 - current[i]) * strength
                let way = moved - points[i]
                let distance = way.length
                next[i] = distance > limit ? points[i] + way * (limit / distance) : moved
            }
            swap(&current, &next)
        }
        return current
    }

    /// One stretch between two sharp corners.
    private func run(_ middles: [Vec2], from first: Vec2, to last: Vec2, isLine: Bool, error: Double) -> [BezierSegment] {
        if isLine { return [BezierSegment(line: first, last)] }
        let points = smoothed([first] + middles + [last], closed: false)
        // One step says little about where a line is heading.
        let look = min(points.count - 1, max(3, arm))
        return CurveFit.segments(for: points, error: error, startTangent: (points[look] - first).normalized,
                                 endTangent: (points[points.count - 1 - look] - last).normalized)
    }
}

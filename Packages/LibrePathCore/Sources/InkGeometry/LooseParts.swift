import Foundation

extension PathData {
    /// Sorts the contours of one shape into the pieces that do not hang together. Outlines that
    /// cross belong to one piece. So does a hole with the outline around it, while an island
    /// inside a hole is a piece of its own. Where nothing is filled there are no holes, and
    /// only crossing keeps outlines together.
    ///
    /// Pieces and the contours within them keep their order.
    public static func looseParts(_ contours: [PathData], isFilled: Bool, fillRule: FillRule = .nonZero,
                                  tolerance: Double = 0.1) -> [[PathData]] {
        guard contours.count > 1 else { return contours.isEmpty ? [] : [contours] }
        let lines = contours.map { $0.flattened(tolerance: tolerance) }
        let boxes = lines.map { Rect.bounding($0) }
        let areas = lines.map { signedArea($0) }
        var piece = Array(contours.indices)

        func root(_ i: Int) -> Int {
            var i = i
            while piece[i] != i {
                piece[i] = piece[piece[i]]
                i = piece[i]
            }
            return i
        }
        func join(_ a: Int, _ b: Int) {
            let (a, b) = (root(a), root(b))
            piece[max(a, b)] = min(a, b)
        }

        // Only outlines whose boxes meet can cross or enclose one another.
        let order = contours.indices.filter { boxes[$0] != nil }.sorted { boxes[$0]!.minX < boxes[$1]!.minX }
        var around = [[Int]](repeating: [], count: contours.count)
        for (k, i) in order.enumerated() {
            let box = boxes[i]!
            for j in order[(k + 1)...] {
                let other = boxes[j]!
                if other.minX > box.maxX { break }
                guard let shared = box.intersection(other) else { continue }
                if root(i) != root(j), cross(lines[i], lines[j], within: shared) {
                    join(i, j)
                } else if isFilled {
                    if abs(areas[i]) > abs(areas[j]), box.contains(other), encloses(lines[i], lines[j]) {
                        around[j].append(i)
                    } else if abs(areas[j]) > abs(areas[i]), other.contains(box), encloses(lines[j], lines[i]) {
                        around[i].append(j)
                    }
                }
            }
        }

        for i in contours.indices {
            // The nearest outline around is the smallest.
            guard let parent = around[i].min(by: { abs(areas[$0]) < abs(areas[$1]) }) else { continue }
            let filledOutside = switch fillRule {
            case .evenOdd: around[i].count % 2 != 0
            case .nonZero: around[i].reduce(0) { $0 + (areas[$1] > 0 ? 1 : -1) } != 0
            }
            if filledOutside { join(i, parent) }
        }

        var result: [[PathData]] = []
        var places: [Int: Int] = [:]
        for i in contours.indices {
            let key = root(i)
            if let place = places[key] {
                result[place].append(contours[i])
            } else {
                places[key] = result.count
                result.append([contours[i]])
            }
        }
        return result
    }

    private static func signedArea(_ line: [Vec2]) -> Double {
        guard var a = line.last else { return 0 }
        var sum = 0.0
        for b in line {
            sum += a.x * b.y - b.x * a.y
            a = b
        }
        return sum / 2
    }

    /// Whether `inner`, which does not cross `outer`, lies inside it. A few points vote, as one
    /// of them may touch the outline.
    private static func encloses(_ outer: [Vec2], _ inner: [Vec2]) -> Bool {
        let samples = [0, inner.count / 3, inner.count * 2 / 3].map { inner[$0] }
        return samples.count { winding(of: $0, in: outer).crossings % 2 != 0 } > 1
    }

    /// Whether the two lines go through each other somewhere. Touching does not count.
    private static func cross(_ first: [Vec2], _ second: [Vec2], within area: Rect) -> Bool {
        func steps(_ line: [Vec2]) -> [(Vec2, Vec2)] {
            zip(line, line.dropFirst()).filter { a, b in
                max(a.x, b.x) >= area.minX && min(a.x, b.x) <= area.maxX
                    && max(a.y, b.y) >= area.minY && min(a.y, b.y) <= area.maxY
            }
        }
        func side(_ a: Vec2, _ b: Vec2, _ p: Vec2) -> Double { (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) }
        let others = steps(second)
        for (a, b) in steps(first) {
            for (c, d) in others
            where side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0 { return true }
        }
        return false
    }
}

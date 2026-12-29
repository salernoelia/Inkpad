import Foundation

/// The connected areas of an image in a few colours.
struct Islands {
    /// For every pixel the number of its area.
    var area: [Int32]
    var labels: [Int32]
    var sizes: [Int]

    init(_ image: Labels) {
        let width = image.width, count = image.pixels.count
        var parent = [Int32](repeating: 0, count: count)
        func root(_ i: Int32) -> Int32 {
            var i = i
            while parent[Int(i)] != i {
                parent[Int(i)] = parent[Int(parent[Int(i)])]
                i = parent[Int(i)]
            }
            return i
        }
        for i in 0..<count {
            parent[i] = Int32(i)
            let label = image.pixels[i]
            if i % width > 0, image.pixels[i - 1] == label { parent[i] = root(Int32(i - 1)) }
            if i >= width, image.pixels[i - width] == label {
                let a = root(Int32(i)), b = root(Int32(i - width))
                // The lower number stays the root, so the result does not depend on the order.
                if a < b { parent[Int(b)] = a } else { parent[Int(a)] = b }
            }
        }
        area = [Int32](repeating: 0, count: count)
        labels = []
        sizes = []
        for i in 0..<count {
            let r = Int(root(Int32(i)))
            if r == i {
                area[i] = Int32(labels.count)
                labels.append(image.pixels[i])
                sizes.append(1)
            } else {
                area[i] = area[r]
                sizes[Int(area[r])] += 1
            }
        }
    }
}

extension Labels {
    /// Areas smaller than `limit` pixels join the neighbour they share the longest border with.
    func withoutSpecks(_ limit: Double) -> Labels {
        guard limit > 1 else { return self }
        var islands = Islands(self)
        let small = islands.sizes.indices.filter { Double(islands.sizes[$0]) < limit }
        guard !small.isEmpty, small.count < islands.sizes.count else { return self }

        var place = [Int32](repeating: -1, count: islands.sizes.count)
        for (k, island) in small.enumerated() { place[island] = Int32(k) }
        var members = small.map { _ in [Int]() }
        for i in islands.area.indices {
            let k = place[Int(islands.area[i])]
            if k >= 0 { members[Int(k)].append(i) }
        }

        var parent = Array(islands.sizes.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { i = parent[i] }
            return i
        }
        let order = small.indices.sorted { (islands.sizes[small[$0]], $0) < (islands.sizes[small[$1]], $1) }
        for k in order {
            let own = small[k]
            guard parent[own] == own, Double(islands.sizes[own]) < limit else { continue }
            var borders: [Int: Int] = [:]
            for i in members[k] {
                let x = i % width
                for next in [x > 0 ? i - 1 : -1, x < width - 1 ? i + 1 : -1, i - width, i + width]
                where next >= 0 && next < pixels.count {
                    let other = root(Int(islands.area[next]))
                    if other != own { borders[other, default: 0] += 1 }
                }
            }
            guard let best = borders.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) })?.key else { continue }
            parent[own] = best
            islands.sizes[best] += islands.sizes[own]
        }
        var result = self
        let final = islands.labels.indices.map { islands.labels[root($0)] }
        for i in pixels.indices { result.pixels[i] = final[Int(islands.area[i])] }
        return result
    }
}

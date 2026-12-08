// Track order of an album page (ADR 0032): pure logic, tested on Linux.

public enum AlbumOrder {
    /// Indices of the input in album order: by disc (unknown = 1), then track number (unknown last), ties keep the
    /// input order. `discs` and `numbers` have one entry per track.
    public static func order(discs: [Int?], numbers: [Int?]) -> [Int] {
        let count: Int = min(discs.count, numbers.count)
        let indices: [Int] = Array(0..<count)
        return indices.sorted { (a: Int, b: Int) -> Bool in
            let discA: Int = discs[a] ?? 1
            let discB: Int = discs[b] ?? 1
            if discA != discB { return discA < discB }
            let numberA: Int = numbers[a] ?? Int.max
            let numberB: Int = numbers[b] ?? Int.max
            if numberA != numberB { return numberA < numberB }
            return a < b
        }
    }

    /// True when the tracks span more than one disc (the page then shows a header per disc).
    public static func hasSeveralDiscs(_ discs: [Int?]) -> Bool {
        var seen: Set<Int> = []
        for disc: Int? in discs {
            seen.insert(disc ?? 1)
            if seen.count > 1 { return true }
        }
        return false
    }
}

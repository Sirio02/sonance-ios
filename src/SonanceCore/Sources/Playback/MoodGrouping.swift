// Mood measurement (slice 7.5): puts the measured tracks in six groups. Pure and deterministic.
//
// Why fixed rules and not a clustering: k-means would find groups that are neat in the numbers but have no name, and
// that change when an album is added. A person must judge these groups by ear, so each one is a sentence:
//   how much the track pushes (level and tempo together), in three parts, then one question for each part:
//   - quiet:  does it sound dark?         no: Calma            yes: Notte
//   - middle: does it go fast?            no: Lente            yes: In movimento
//   - strong: does it sound bright?       no: Potenza          yes: Energia
// In the middle the question is about tempo, because there a slow song and a lively one are what a listener tells apart
// first; at the two ends the colour of the sound says more. There is no "Malinconia": sadness is in the harmony and in
// the words, not in these three numbers.
//
// Everything is relative to the library: "quiet" means quieter than most of the user's own tracks.

public enum MoodGroup: Int, CaseIterable, Sendable {
    case calm = 1
    case night
    case slow
    case moving
    case energy
    case power
}

public struct MoodGroupResult: Sendable, Equatable {
    public let group: MoodGroup
    /// The most typical first, the doubtful ones (near the border with another group) last.
    public let trackIDs: [Int64]
    /// Means of the group; nil when it is empty.
    public let energyDB: Double?
    public let brightnessHz: Double?
    /// Of the tracks with a tempo only.
    public let tempo: Double?
}

public enum MoodGrouping {
    /// How much the level counts in "how much it pushes"; the rest is the tempo. The level leads, because a tempo can
    /// be taken for its double or its half, and such a mistake must not move a track from one end to the other.
    private static let levelShare: Double = 0.7

    /// Invented tracks, from a quiet piano to a loud fast song, that count beside the library's own. With three tracks
    /// in the library they decide what "quiet" means; with a few hundred they weigh little. dB, Hz, BPM.
    private static let reference: [MoodFeatures] = [
        invented(-27, 900, nil), invented(-24, 1_200, 70), invented(-21, 1_700, 110), invented(-20, 2_300, 82),
        invented(-18, 1_500, 95), invented(-17, 2_600, 120), invented(-16, 1_900, 76), invented(-15, 3_000, 104),
        invented(-14, 2_100, 128), invented(-13, 3_300, 132), invented(-12, 1_800, 90), invented(-10, 3_600, 150),
    ]

    private static func invented(_ level: Double, _ brightness: Double, _ tempo: Double?) -> MoodFeatures {
        return MoodFeatures(
            energyDB: level, energyRangeDB: 6, brightnessHz: brightness, tempo: tempo, beatStrength: 0.5)
    }

    /// Always the six groups in their order, some perhaps empty. Tracks with unusable numbers are left out.
    public static func groups(_ measured: [Int64: MoodFeatures]) -> [MoodGroupResult] {
        // By ID: the answer must not depend on the order of a dictionary.
        let tracks: [(id: Int64, features: MoodFeatures)] = measured
            .filter { (entry: (key: Int64, value: MoodFeatures)) -> Bool in entry.value.isUsable }
            .map { (entry: (key: Int64, value: MoodFeatures)) -> (id: Int64, features: MoodFeatures) in
                (id: entry.key, features: entry.value)
            }
            .sorted { (a: (id: Int64, features: MoodFeatures), b: (id: Int64, features: MoodFeatures)) -> Bool in
                a.id < b.id
            }
        let all: [MoodFeatures] = reference
            + tracks.map { (track: (id: Int64, features: MoodFeatures)) -> MoodFeatures in track.features }
        let levels = Ranking(all.map { (features: MoodFeatures) -> Double in features.energyDB })
        let colours = Ranking(all.map { (features: MoodFeatures) -> Double in features.brightnessHz })
        let tempos = Ranking(all.compactMap { (features: MoodFeatures) -> Double? in features.tempo })

        let pushes: [Double] = all.map { (features: MoodFeatures) -> Double in
            push(features, levels: levels, tempos: tempos)
        }
        let ranked = Ranking(pushes)

        var members: [MoodGroup: [(id: Int64, typical: Double)]] = [:]
        for (index, track) in tracks.enumerated() {
            let found: (group: MoodGroup, typical: Double) = place(
                push: ranked.rank(pushes[reference.count + index]),
                colour: colours.rank(track.features.brightnessHz),
                speed: track.features.tempo.map { (bpm: Double) -> Double in tempos.rank(bpm) })
            members[found.group, default: []].append((id: track.id, typical: found.typical))
        }
        return MoodGroup.allCases.map { (group: MoodGroup) -> MoodGroupResult in
            let sorted: [(id: Int64, typical: Double)] = (members[group] ?? [])
                .sorted { (a: (id: Int64, typical: Double), b: (id: Int64, typical: Double)) -> Bool in
                    a.typical != b.typical ? a.typical > b.typical : a.id < b.id
                }
            let ids: [Int64] = sorted.map { (member: (id: Int64, typical: Double)) -> Int64 in member.id }
            return result(group, ids: ids, measured: measured)
        }
    }

    /// 0...1. Without a tempo only the level counts: a wall of guitars in which no beat was found is still loud.
    private static func push(_ features: MoodFeatures, levels: Ranking, tempos: Ranking) -> Double {
        let level: Double = levels.rank(features.energyDB)
        guard let bpm: Double = features.tempo else { return level }
        return levelShare * level + (1 - levelShare) * tempos.rank(bpm)
    }

    /// The group from the three ranks, and how far inside it the track is (0: on a border, 1: as far as it can be).
    private static func place(push: Double, colour: Double, speed: Double?) -> (group: MoodGroup, typical: Double) {
        let third: Double = 1.0 / 3.0
        let colourMargin: Double = abs(colour - 0.5) * 2
        if push < third {
            return (colour < 0.5 ? .night : .calm, min((third - push) * 3, colourMargin))
        }
        if push < 2 * third {
            // No regular beat: with the slow ones, but never as the best example of them.
            let quick: Double = speed ?? 0.25
            return (quick < 0.5 ? .slow : .moving, min(1 - abs(push - 0.5) * 6, abs(quick - 0.5) * 2))
        }
        return (colour < 0.5 ? .power : .energy, min((push - 2 * third) * 3, colourMargin))
    }

    private static func result(_ group: MoodGroup, ids: [Int64], measured: [Int64: MoodFeatures]) -> MoodGroupResult {
        let features: [MoodFeatures] = ids.compactMap { (id: Int64) -> MoodFeatures? in measured[id] }
        return MoodGroupResult(
            group: group, trackIDs: ids,
            energyDB: mean(features.map { (item: MoodFeatures) -> Double in item.energyDB }),
            brightnessHz: mean(features.map { (item: MoodFeatures) -> Double in item.brightnessHz }),
            tempo: mean(features.compactMap { (item: MoodFeatures) -> Double? in item.tempo }))
    }

    private static func mean(_ values: [Double]) -> Double? {
        if values.isEmpty { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

/// Where a value stands among the others: 0 below all, 1 above all, equal values share the middle of their places.
private struct Ranking {
    private let sorted: [Double]

    init(_ values: [Double]) {
        sorted = values.sorted()
    }

    func rank(_ value: Double) -> Double {
        if sorted.isEmpty { return 0.5 }
        let below: Int = count { (other: Double) -> Bool in other < value }
        let upTo: Int = count { (other: Double) -> Bool in other <= value }
        return Double(below + upTo) / Double(2 * sorted.count)
    }

    /// How many values, from the smallest, satisfy a condition that holds up to a point and no further.
    private func count(_ holds: (Double) -> Bool) -> Int {
        var low = 0
        var high: Int = sorted.count
        while low < high {
            let middle: Int = (low + high) / 2
            if holds(sorted[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

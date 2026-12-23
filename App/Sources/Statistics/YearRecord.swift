import Foundation
import SonanceCore

/// What the record of the year shows (ADR 0049 #4): a plain value, independent of the store.
struct YearRecord: Sendable, Equatable {
    /// One album of the year: a stretch of vinyl in the colour of its cover.
    struct Slice: Sendable, Equatable {
        /// Nil: neutral vinyl (no cover, or its colour is not known).
        let palette: PressingPalette?
        /// Listens. Zero, negative and non-finite weights are left out.
        let weight: Double
        /// Names the colour in the list under the disc and for VoiceOver; nil = the colour is not explained.
        let title: String?

        init(palette: PressingPalette?, weight: Double, title: String? = nil) {
            self.palette = palette
            self.weight = weight
            self.title = title
        }
    }

    let year: Int
    /// In any order; the disc shows the heaviest `YearRecordLayout.maximumSlices`.
    let slices: [Slice]
    let listens: Int
    /// Time heard.
    let hours: Double
    let topTrack: String?
    let topArtist: String?

    init(year: Int, slices: [Slice], listens: Int, hours: Double, topTrack: String?, topArtist: String?) {
        self.year = year
        self.slices = slices
        self.listens = listens
        self.hours = hours
        self.topTrack = topTrack
        self.topArtist = topArtist
    }

    /// The arcs of the disc, heaviest first, clockwise from 12 o'clock.
    var arcs: [YearRecordArc] {
        YearRecordLayout.arcs(weights: slices.map(\.weight))
    }

    /// The vinyl of an arc.
    func palette(of arc: YearRecordArc) -> PressingPalette {
        guard let index: Int = arc.slice, slices.indices.contains(index) else { return PressingPalette.classicBlack() }
        return slices[index].palette ?? PressingPalette.classicBlack()
    }
}

/// One stretch of the disc. Angles in radians, clockwise from 12 o'clock.
struct YearRecordArc: Sendable, Equatable {
    /// Index in the weights given; nil = the neutral disc of a year without albums.
    let slice: Int?
    let start: Double
    let sweep: Double

    var end: Double { start + sweep }
}

enum YearRecordLayout {
    static let maximumSlices = 5
    /// Narrower than this an arc is a line, not a colour: 22 degrees.
    static let minimumSweep = 22 * Double.pi / 180
    static let fullTurn = 2 * Double.pi

    /// Weights -> arcs, heaviest first (ties: the order given). Each arc is as wide as its share of the weights shown,
    /// but at least `minimumSweep`; what the small ones gain is taken from the others in proportion. The arcs always
    /// cover the full turn exactly.
    static func arcs(
        weights: [Double], maximumSlices: Int = YearRecordLayout.maximumSlices,
        minimumSweep: Double = YearRecordLayout.minimumSweep
    ) -> [YearRecordArc] {
        let usable: [Int] = weights.indices.filter { (i: Int) -> Bool in weights[i].isFinite && weights[i] > 0 }
        let ranked: [Int] = usable.sorted { (a: Int, b: Int) -> Bool in
            weights[a] != weights[b] ? weights[a] > weights[b] : a < b
        }
        let order: [Int] = Array(ranked.prefix(max(maximumSlices, 1)))
        guard let heaviest: Int = order.first else {
            return [YearRecordArc(slice: nil, start: 0, sweep: fullTurn)]
        }
        // Relative to the heaviest: the sum cannot overflow.
        let shares: [Double] = order.map { (i: Int) -> Double in weights[i] / weights[heaviest] }
        let count: Int = shares.count
        let floor: Double = min(max(minimumSweep, 0), fullTurn / Double(count))

        // Descending order: the arcs to widen are always the last ones. Widening one narrows the others, so the next
        // one is checked again.
        var widened: Int = 0
        var turn: Double = fullTurn
        var total: Double = shares.reduce(0, +)
        while widened < count - 1, turn * shares[count - 1 - widened] / total < floor {
            total -= shares[count - 1 - widened]
            turn -= floor
            widened += 1
        }

        var arcs: [YearRecordArc] = []
        var start: Double = 0
        for position: Int in 0..<count {
            let isLast: Bool = position == count - 1
            let share: Double = position < count - widened ? turn * shares[position] / total : floor
            let sweep: Double = isLast ? fullTurn - start : share  // no rounding gap at 12 o'clock
            arcs.append(YearRecordArc(slice: order[position], start: start, sweep: sweep))
            start += sweep
        }
        return arcs
    }
}

/// The words of the record of the year, shared by the view, VoiceOver, the disc label and the postcard.
enum YearRecordText {
    /// `String(year)`: a year has no thousands separator.
    static func title(_ record: YearRecord) -> String {
        let year: String = String(record.year)
        return String(localized: "Disco dell'anno \(year)")
    }

    static func listens(_ record: YearRecord) -> String {
        let count: Int = max(record.listens, 0)
        return String(localized: "\(count) ascolti")
    }

    /// Whole hours; minutes below one hour.
    static func time(_ record: YearRecord) -> String {
        let hours: Double = record.hours.isFinite ? min(max(record.hours, 0), 1_000_000) : 0
        let minutes: Int = Int((hours * 60).rounded())
        if minutes < 60 { return String(localized: "\(minutes) minuti") }
        let whole: Int = Int(hours.rounded())
        return String(localized: "\(whole) ore")
    }

    /// The ring of the disc label; the year itself is at its centre.
    static func label(_ record: YearRecord) -> DiscLabelText {
        DiscLabelText(
            title: String(localized: "Disco dell'anno"), artist: clean(record.topArtist) ?? "Sonance",
            side: String(localized: "Lato A · 33⅓"))
    }

    /// Everything the picture and the numbers say, in one description.
    static func spoken(_ record: YearRecord) -> String {
        var parts: [String] = [title(record), listens(record), time(record)]
        if let track: String = clean(record.topTrack) {
            parts.append(String(localized: "Brano più ascoltato: \(track)"))
        }
        if let artist: String = clean(record.topArtist) {
            parts.append(String(localized: "Artista più ascoltato: \(artist)"))
        }
        let albums: [String] = record.arcs.compactMap { (arc: YearRecordArc) -> String? in
            arc.slice.flatMap { (i: Int) -> String? in clean(record.slices[i].title) }
        }
        if !albums.isEmpty {
            let names: String = albums.joined(separator: ", ")
            parts.append(String(localized: "I colori del disco: \(names)"))
        }
        return parts.joined(separator: ". ")
    }

    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

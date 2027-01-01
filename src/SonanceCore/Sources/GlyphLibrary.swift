// Our icons (ADR 0061 #3-#4, docs/DESIGN.md "Icons") on a 24 pt grid, y down: every round shape is a groove that does
// not close, every line starts light and ends firm. Pure: the app fills the outlines as one path, non-zero.

public enum Glyph: String, CaseIterable, Sendable {
    case home, library, discover, listens, heart, queue, lyrics, timer, shuffle, repeatAll, add, search, sound,
         archive, info, link, chevronDown, chevronForward, more, previous, play, pause, next
    // The player and the menus (`GlyphLibrary+Signs.swift`, as all that follow).
    case repeatOne, timerRunning, heartFilled, heartOff, airplay, playNext, addToList
    // The library.
    case album, microphone, note, folder, importTracks, inbox, adjust, picture, edit, duplicate, trim
    // Actions.
    case minus, remove, close, trash, share, restore, refresh, sort, upDown, done, ring, expand, collapse
    // Notices.
    case bell, seal, clock, warning, question, offline
    // The sound, in the player (slice 10.6f, ADR 0068).
    case equalizer, crossfade, evenVolume, analog
}

public enum GlyphLibrary {
    public static let grid: Double = 24
    /// The pen lands light and ends firm.
    public static let startWidth: Double = 1.25
    public static let endWidth: Double = 2.05
    /// What the glyph of the active tab adds to the width of its lines: the same drawing with a firmer hand.
    public static let activeExtraWidth: Double = 0.5

    public static func shapes(_ glyph: Glyph) -> [HandShape] {
        switch glyph {
        case .home: return home()
        case .library: return library()
        case .discover: return discover()
        case .listens: return listens()
        case .heart: return heart()
        case .queue: return queue()
        case .lyrics: return lyrics()
        case .timer: return timer()
        case .shuffle: return shuffle()
        case .repeatAll: return repeatAll()
        case .add: return add()
        case .search: return search()
        case .sound: return sound()
        case .archive: return archive()
        case .info: return info()
        case .link: return link()
        case .chevronDown: return chevronDown()
        case .chevronForward: return chevronForward()
        case .more: return more()
        case .previous: return previous()
        case .play: return play()
        case .pause: return pause()
        case .next: return next()
        case .repeatOne: return repeatOne()
        case .timerRunning: return timerRunning()
        case .heartFilled: return heartFilled()
        case .heartOff: return heartOff()
        case .airplay: return airplay()
        case .playNext: return playNext()
        case .addToList: return addToList()
        case .album: return album()
        case .microphone: return microphone()
        case .note: return note()
        case .folder: return folder()
        case .importTracks: return importTracks()
        case .inbox: return inbox()
        case .adjust: return adjust()
        case .picture: return picture()
        case .edit: return edit()
        case .duplicate: return duplicate()
        case .trim: return trim()
        case .minus: return minus()
        case .remove: return remove()
        case .close: return close()
        case .trash: return trash()
        case .share: return share()
        case .restore: return restore()
        case .refresh: return refresh()
        case .sort: return sort()
        case .upDown: return upDown()
        case .done: return done()
        case .ring: return ring()
        case .expand: return expand()
        case .collapse: return collapse()
        case .bell: return bell()
        case .seal: return seal()
        case .clock: return clock()
        case .warning: return warning()
        case .question: return question()
        case .offline: return offline()
        case .equalizer: return equalizer()
        case .crossfade: return crossfade()
        case .evenVolume: return evenVolume()
        case .analog: return analog()
        }
    }

    /// Everything to fill, together, for `glyph`. Not cached: the app keeps the path. `extraWidth`: added to every line.
    /// A dot stays as it is: it would touch the line around it.
    public static func outline(_ glyph: Glyph, extraWidth: Double = 0) -> [[HandPoint]] {
        var polygons: [[HandPoint]] = []
        for shape in shapes(glyph) {
            polygons.append(contentsOf: HandLine.outline(thickened(shape, by: extraWidth)))
        }
        return polygons
    }

    private static func thickened(_ shape: HandShape, by extra: Double) -> HandShape {
        switch shape {
        case .stroke(let stroke):
            return .stroke(HandStroke(
                spans: stroke.spans, startWidth: stroke.startWidth + extra, endWidth: stroke.endWidth + extra))
        case .dot, .polygon:
            return shape
        }
    }

    /// The inside of the heart: a closed polygon (the last point joins the first by itself), wound like the outlines.
    public static let heartFill: [HandPoint] = makeHeartFill()

    /// The inside of the moon, in the same way.
    static let timerFill: [HandPoint] = makeTimerFill()

    /// The line under the active tab, in a 22 x 6 box.
    public static let tabUnderline = HandStroke(
        spans: [HandLine.bowed(p(2, 3), p(20, 3), bow: 0.5)], startWidth: 1.6, endWidth: 2.8)

    /// The progress around the mini-vinyl, in a 70 x 70 box, from 12 o'clock clockwise: trim it with
    /// `HandLine.outline(_:from:to:)`.
    public static let progressArc = HandStroke(
        spans: [HandLine.arc(center: p(35, 35), radius: 32, from: -90, sweep: 360, grow: 0, every: 10)],
        startWidth: 2.0, endWidth: 3.2)

    // MARK: Drawing

    static func p(_ x: Double, _ y: Double) -> HandPoint { HandPoint(x: x, y: y) }

    static func stroke(_ spans: [[HandPoint]], _ start: Double = GlyphLibrary.startWidth,
                       _ end: Double = GlyphLibrary.endWidth) -> HandShape {
        .stroke(HandStroke(spans: spans, startWidth: start, endWidth: end))
    }

    private static let heartLeft: [HandPoint] = [
        p(12, 8.2), p(10.2, 5.7), p(7.4, 4.9), p(4.7, 6.4), p(3.5, 9.4), p(4.7, 13), p(8, 16.8), p(12, 20),
    ]

    private static let heartRight: [HandPoint] = [
        p(12, 20), p(16, 16.8), p(19.3, 13), p(20.5, 9.4), p(19.3, 6.4), p(16.6, 4.9), p(13.8, 5.7), p(12.3, 7.7),
        p(11.7, 9.3),
    ]

    /// The heart's own line, but the right side ends where the left one starts.
    private static func makeHeartFill() -> [HandPoint] {
        var right: [HandPoint] = heartRight
        right[right.count - 1] = heartLeft[0]
        var points: [HandPoint] = HandLine.samples([heartLeft, right])
        points.removeLast()
        return HandLine.wound(points)
    }

    private static let timerLine: [[HandPoint]] = [
        HandLine.arc(center: p(11.5, 12.4), radius: 8.2, from: -103, sweep: -243),
        [p(19.6, 14.9), p(15.2, 14.2), p(11.4, 11), p(10.1, 5.2)],
    ]

    private static func makeTimerFill() -> [HandPoint] {
        var points: [HandPoint] = HandLine.samples(timerLine)
        points.removeLast()
        return HandLine.wound(points)
    }

    // MARK: Glyphs

    private static func home() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([
            p(5.2, 20), p(5, 11.3), p(12, 4.8), p(19, 11.2), p(19, 20), p(6.8, 20.1),
        ]))
        let b: HandShape = stroke([
            HandLine.arc(center: p(12, 14.7), radius: 2.3, from: -70, sweep: 330, grow: -0.14),
        ], 1.1, 1.7)
        return [a, b]
    }

    private static func library() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(3.2, 20.2), p(20.8, 19.9))])
        let b: HandShape = stroke([HandLine.bowed(p(6, 4.6), p(6.1, 19.4))])
        let c: HandShape = stroke([HandLine.bowed(p(10.4, 5), p(10.5, 19.4))])
        let d: HandShape = stroke([HandLine.bowed(p(14.4, 6.6), p(18.8, 19.2))])
        return [a, b, c, d]
    }

    private static func discover() -> [HandShape] {
        let a: HandShape = stroke([HandLine.arc(center: p(12, 12), radius: 8.7, from: -110, sweep: 342, grow: -0.05)])
        let b: HandShape = stroke(HandLine.corners([
            p(15.3, 8.7), p(13.3, 13.3), p(8.7, 15.3), p(10.7, 10.7), p(14.9, 8.9),
        ]), 1.1, 1.6)
        return [a, b]
    }

    private static func listens() -> [HandShape] {
        let a: HandShape = stroke([
            HandLine.arc(center: p(12, 12), radius: 9.4, from: 0, sweep: -790, grow: -0.7, every: 24),
        ], 1.0, 2.3)
        let b: HandShape = .dot(center: p(12, 12), radius: 1.25)
        return [a, b]
    }

    static func heart() -> [HandShape] {
        let a: HandShape = stroke([heartLeft, heartRight])
        return [a]
    }

    private static func queue() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(4, 7), p(15.6, 6.9))])
        let b: HandShape = stroke([HandLine.bowed(p(4, 12), p(15.6, 12.1))])
        let c: HandShape = stroke([HandLine.bowed(p(4, 17), p(10.8, 17))])
        let d: HandShape = stroke(HandLine.corners([
            p(16.5, 14.4), p(20.7, 17.2), p(16.6, 20), p(16.5, 15.2),
        ]), 1.2, 1.7)
        return [a, b, c, d]
    }

    /// The words of a song: a balloon with two lines (slice 10.5; three plain lines read as the queue beside it).
    private static func lyrics() -> [HandShape] {
        let round: [[HandPoint]] = [
            [
                p(8, 17.3), p(4.8, 16.3), p(3.5, 13), p(3.6, 8.8), p(5.3, 5.6), p(9, 4.5), p(15, 4.5), p(18.7, 5.6),
                p(20.4, 8.9), p(20.4, 13), p(18.8, 16.2), p(15.4, 17.3), p(12.6, 17.4),
            ],
        ]
        let tail: [[HandPoint]] = HandLine.corners([p(12.6, 17.4), p(8.2, 20.9), p(8.1, 18.1)])
        let a: HandShape = stroke(round + tail)
        let b: HandShape = stroke([HandLine.bowed(p(7.9, 9), p(16.1, 8.9))], 1.3, 1.8)
        let c: HandShape = stroke([HandLine.bowed(p(7.9, 12.9), p(13.2, 12.9))], 1.3, 1.8)
        return [a, b, c]
    }

    static func timer() -> [HandShape] {
        let a: HandShape = stroke(timerLine)
        return [a]
    }

    private static func shuffle() -> [HandShape] {
        let a: HandShape = stroke([[
            p(4, 7.2), p(7.4, 7.3), p(10, 9.6), p(13.6, 14.7), p(16.6, 16.8), p(19.6, 17),
        ]])
        let b: HandShape = stroke([[
            p(4, 17), p(7.4, 16.8), p(10, 14.5), p(13.6, 9.3), p(16.6, 7.2), p(19.6, 7),
        ]])
        let c: HandShape = stroke(HandLine.corners([p(17.6, 4.6), p(20.1, 7), p(17.6, 9.4)]), 1.4, 1.9)
        let d: HandShape = stroke(HandLine.corners([p(17.6, 14.6), p(20.1, 17), p(17.6, 19.4)]), 1.4, 1.9)
        return [a, b, c, d]
    }

    static func repeatAll() -> [HandShape] {
        let a: HandShape = stroke([[
            p(4, 11.8), p(4.1, 9.8), p(5.2, 7.6), p(7.8, 6.6), p(12, 6.5), p(19.6, 6.5),
        ]])
        let b: HandShape = stroke(HandLine.corners([p(17, 3.6), p(20, 6.5), p(17, 9.4)]), 1.4, 1.9)
        let c: HandShape = stroke([[
            p(20, 12.2), p(19.9, 14.2), p(18.8, 16.4), p(16.2, 17.4), p(12, 17.5), p(4.4, 17.5),
        ]])
        let d: HandShape = stroke(HandLine.corners([p(7, 14.6), p(4, 17.5), p(7, 20.4)]), 1.4, 1.9)
        return [a, b, c, d]
    }

    private static func add() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(12, 5), p(12, 19))])
        let b: HandShape = stroke([HandLine.bowed(p(5, 12), p(19, 12))])
        return [a, b]
    }

    private static func search() -> [HandShape] {
        let a: HandShape = stroke([
            HandLine.arc(center: p(10.8, 10.8), radius: 6.4, from: 62, sweep: 338, grow: -0.06),
        ])
        let b: HandShape = stroke([HandLine.bowed(p(15.6, 15.6), p(20.3, 20.3), bow: 0.1)], 1.7, 2.3)
        return [a, b]
    }

    /// "Suono": a loudspeaker and its two waves.
    private static func sound() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([
            p(3.5, 9.7), p(7.5, 9.6), p(12.1, 5.3), p(12.2, 18.7), p(7.5, 14.5), p(3.5, 14.4), p(3.5, 10.5),
        ]))
        let b: HandShape = stroke([
            HandLine.arc(center: p(12.4, 12), radius: 4, from: -48, sweep: 96, every: 16),
        ], 1.3, 1.8)
        let c: HandShape = stroke([
            HandLine.arc(center: p(12.4, 12), radius: 7.6, from: -50, sweep: 100, every: 14),
        ], 1.3, 2.05)
        return [a, b, c]
    }

    /// The equalizer: three sliders ("Suono" until slice 10.6f).
    static func equalizer() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(6, 4), p(6, 11.6), bow: 0.1)], 1.3, 1.6)
        let b: HandShape = stroke([
            HandLine.arc(center: p(6, 14.5), radius: 2.3, from: -90, sweep: 335, grow: -0.1),
        ], 1.3, 1.8)
        let c: HandShape = stroke([HandLine.bowed(p(6, 17.4), p(6, 20), bow: 0)], 1.8, 2.0)
        let d: HandShape = stroke([HandLine.bowed(p(12, 4), p(12, 5.8), bow: 0)], 1.3, 1.4)
        let e: HandShape = stroke([
            HandLine.arc(center: p(12, 8.6), radius: 2.3, from: -90, sweep: 335, grow: -0.1),
        ], 1.3, 1.8)
        let f: HandShape = stroke([HandLine.bowed(p(12, 11.5), p(12, 20), bow: 0.1)], 1.6, 2.0)
        let g: HandShape = stroke([HandLine.bowed(p(18, 4), p(18, 9.8), bow: 0.1)], 1.3, 1.6)
        let h: HandShape = stroke([
            HandLine.arc(center: p(18, 12.6), radius: 2.3, from: -90, sweep: 335, grow: -0.1),
        ], 1.3, 1.8)
        let i: HandShape = stroke([HandLine.bowed(p(18, 15.5), p(18, 20), bow: 0)], 1.8, 2.0)
        return [a, b, c, d, e, f, g, h, i]
    }

    private static func archive() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(3.6, 5.2), p(20.4, 5), p(20.5, 8.6), p(3.5, 8.7), p(3.6, 6)]))
        let b: HandShape = stroke(HandLine.corners([p(5, 9.2), p(5.1, 19), p(19, 19.1), p(19, 9.2)]))
        let c: HandShape = stroke([HandLine.bowed(p(10, 12.7), p(14, 12.7), bow: 0)], 1.5, 1.9)
        return [a, b, c]
    }

    private static func info() -> [HandShape] {
        let a: HandShape = stroke([HandLine.arc(center: p(12, 12), radius: 8.7, from: -60, sweep: 340, grow: -0.05)])
        let b: HandShape = stroke([HandLine.bowed(p(12, 11), p(12, 16.6), bow: 0.08)], 1.5, 2.1)
        let c: HandShape = .dot(center: p(12, 7.7), radius: 1.0)
        return [a, b, c]
    }

    private static func link() -> [HandShape] {
        let a: HandShape = stroke([[
            p(10, 14.2), p(11.7, 15.3), p(14, 15.3), p(16, 13.9), p(19, 10.9), p(20.2, 8.6), p(19.7, 6.1),
            p(17.9, 4.3), p(15.4, 3.8), p(13.1, 5), p(12, 6.1),
        ]])
        let b: HandShape = stroke([[
            p(14, 9.8), p(12.3, 8.7), p(10, 8.7), p(8, 10.1), p(5, 13.1), p(3.8, 15.4), p(4.3, 17.9), p(6.1, 19.7),
            p(8.6, 20.2), p(10.9, 19), p(12, 17.9),
        ]])
        return [a, b]
    }

    private static func chevronDown() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(6, 9), p(12, 15), p(18, 9)]), 1.4, 2.2)
        return [a]
    }

    private static func chevronForward() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(9, 6), p(15, 12), p(9, 18)]), 1.4, 2.2)
        return [a]
    }

    private static func more() -> [HandShape] {
        let a: HandShape = .dot(center: p(5, 12), radius: 1.35)
        let b: HandShape = .dot(center: p(12, 12), radius: 1.5)
        let c: HandShape = .dot(center: p(19, 12), radius: 1.65)
        return [a, b, c]
    }

    private static func previous() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(18.4, 5.6), p(18.4, 18.4), p(8.6, 12), p(17.8, 6)]), 1.4, 2.0)
        let b: HandShape = stroke([HandLine.bowed(p(5.5, 5.5), p(5.5, 18.5), bow: 0.1)], 1.6, 2.3)
        return [a, b]
    }

    private static func play() -> [HandShape] {
        let corners: [HandPoint] = [p(8.2, 5.4), p(18.8, 12), p(8.2, 18.6)]
        let a: HandShape = .polygon(corners)
        // The board fills it and also strokes its edge (1.6, round joins): that is what rounds the corners.
        let b: HandShape = stroke([
            [corners[0], corners[1]], [corners[1], corners[2]], [corners[2], corners[0]],
        ], 1.6, 1.6)
        return [a, b]
    }

    private static func pause() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(8.2, 5.8), p(8, 18.2), bow: 0.1)], 2.6, 3.3)
        let b: HandShape = stroke([HandLine.bowed(p(16, 5.8), p(15.8, 18.2), bow: 0.1)], 2.6, 3.3)
        return [a, b]
    }

    private static func next() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(5.6, 5.6), p(5.6, 18.4), p(15.4, 12), p(6.2, 6)]), 1.4, 2.0)
        let b: HandShape = stroke([HandLine.bowed(p(18.5, 5.5), p(18.5, 18.5), bow: 0.1)], 1.6, 2.3)
        return [a, b]
    }
}

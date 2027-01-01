// The glyphs of slice 10.5 (docs/DESIGN.md "Icons"): the player and the menus, the library, actions, notices.
// Same grid, same hand as `GlyphLibrary.swift`.

extension GlyphLibrary {
    // MARK: Shared parts

    /// The circle around a sign: a groove that does not close.
    private static let openRing: [HandPoint] = HandLine.arc(
        center: p(12, 12), radius: 8.7, from: -110, sweep: 342, grow: -0.05)

    /// What something is put into, or taken out of.
    private static let tray: [[HandPoint]] = HandLine.corners([p(4, 14.4), p(4.1, 19.5), p(19.9, 19.4), p(20, 14.2)])

    // MARK: The player

    static func repeatOne() -> [HandShape] {
        let one: HandShape = stroke(HandLine.corners([p(10.4, 10.5), p(12.4, 9.3), p(12.3, 14.8)]), 1.35, 1.9)
        return repeatAll() + [one]
    }

    /// The liked heart: its line, and the inside grown from it.
    static func heartFilled() -> [HandShape] { heart() + [.polygon(heartFill)] }

    /// The heart with a line through it; the heart's own line stops on both sides of it.
    static func heartOff() -> [HandShape] {
        let a: HandShape = stroke([[p(11.9, 8), p(11.2, 6.7), p(10.1, 5.7)]])
        let b: HandShape = stroke([
            [p(3.9, 8), p(3.5, 9.6), p(4.7, 13), p(8, 16.8), p(12, 20), p(13.3, 19)],
        ], 1.5, 2.05)
        let c: HandShape = stroke([
            [
                p(17.6, 15), p(19.3, 13), p(20.5, 9.4), p(19.3, 6.4), p(16.6, 4.9), p(13.8, 5.7), p(12.3, 7.7),
            ],
        ], 1.5, 2.05)
        let d: HandShape = stroke([HandLine.bowed(p(4.6, 4.4), p(19.6, 20.2))])
        return [a, b, c, d]
    }

    /// The moon while the timer runs: its line, and the inside grown from it.
    static func timerRunning() -> [HandShape] { timer() + [.polygon(timerFill)] }

    static func airplay() -> [HandShape] {
        let a: HandShape = stroke([
            HandLine.arc(center: p(12, 11), radius: 8.3, from: 130, sweep: 280, grow: -0.03, every: 20),
        ])
        let b: HandShape = stroke([
            HandLine.arc(center: p(12, 11), radius: 4.4, from: 142, sweep: 256, grow: -0.03, every: 20),
        ], 1.15, 1.75)
        let c: HandShape = stroke(HandLine.corners([p(12, 14), p(16.4, 20.4), p(7.6, 20.5), p(11.6, 14.6)]), 1.4, 1.9)
        return [a, b, c]
    }

    static func playNext() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(4, 7), p(10.8, 7))])
        let b: HandShape = stroke([HandLine.bowed(p(4, 12), p(15.6, 12.1))])
        let c: HandShape = stroke([HandLine.bowed(p(4, 17), p(15.6, 16.9))])
        let d: HandShape = stroke(HandLine.corners([p(16.5, 4), p(20.7, 6.8), p(16.6, 9.6), p(16.5, 4.8)]), 1.2, 1.7)
        return [a, b, c, d]
    }

    static func addToList() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(4, 7), p(19.4, 6.9))])
        let b: HandShape = stroke([HandLine.bowed(p(4, 12), p(12, 12.1))])
        let c: HandShape = stroke([HandLine.bowed(p(4, 17), p(10, 17))])
        let d: HandShape = stroke([HandLine.bowed(p(17, 12.4), p(17, 20.2))], 1.4, 2)
        let e: HandShape = stroke([HandLine.bowed(p(13.1, 16.3), p(20.9, 16.3))], 1.4, 2)
        return [a, b, c, d, e]
    }

    static func album() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(3.3, 4.8), p(12.9, 4.7), p(13, 19.2), p(3.4, 19.3), p(3.3, 5.6)]))
        let b: HandShape = stroke([HandLine.arc(center: p(13.4, 12), radius: 7.2, from: -72, sweep: 146, every: 18)])
        let c: HandShape = stroke([
            HandLine.arc(center: p(13.4, 12), radius: 2.8, from: -56, sweep: 112, every: 18),
        ], 1.3, 1.7)
        return [a, b, c]
    }

    static func microphone() -> [HandShape] {
        let a: HandShape = stroke([
            HandLine.bowed(p(8.8, 11), p(8.8, 7), bow: 0.1),
            HandLine.arc(center: p(12, 7), radius: 3.2, from: 180, sweep: 180),
            HandLine.bowed(p(15.2, 7), p(15.2, 11), bow: 0.1),
            HandLine.arc(center: p(12, 11), radius: 3.2, from: 0, sweep: 172),
        ])
        let b: HandShape = stroke([HandLine.arc(center: p(12, 11.2), radius: 6.6, from: 174, sweep: -168, every: 20)])
        let c: HandShape = stroke([HandLine.bowed(p(12, 18), p(12, 20.8), bow: 0.1)], 1.6, 2)
        return [a, b, c]
    }

    static func note() -> [HandShape] {
        let a: HandShape = stroke([
            HandLine.arc(center: p(8.1, 17), radius: 2.9, from: 25, sweep: 330),
            [p(11, 16.7), p(11.1, 10.4), p(11, 4)],
            [p(11, 4), p(12.6, 7), p(16, 8.6), p(17.4, 11), p(16.6, 13.8)],
        ])
        return [a]
    }

    static func folder() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([
            p(3.6, 18.8), p(3.5, 5.4), p(9.2, 5.3), p(11.3, 8), p(20.4, 7.9), p(20.5, 18.9), p(4.5, 19),
        ]))
        return [a]
    }

    static func importTracks() -> [HandShape] {
        let a: HandShape = stroke(tray)
        let b: HandShape = stroke([HandLine.bowed(p(12, 3.8), p(12, 14.6))])
        let c: HandShape = stroke(HandLine.corners([p(7.9, 10.8), p(12, 14.9), p(16.1, 10.8)]), 1.4, 1.9)
        return [a, b, c]
    }

    static func inbox() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([
            p(3.6, 13.4), p(6.5, 5.3), p(17.5, 5.2), p(20.4, 13.3), p(20.3, 19), p(3.7, 19.1), p(3.6, 14.2),
        ]))
        let b: HandShape = stroke([
            HandLine.bowed(p(4.4, 13.4), p(8.4, 13.4)),
            [p(8.4, 13.4), p(9.4, 15.6), p(12, 16.4), p(14.6, 15.6), p(15.6, 13.4)],
            HandLine.bowed(p(15.6, 13.4), p(19.8, 13.3)),
        ], 1.2, 1.8)
        return [a, b]
    }

    static func adjust() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(3.8, 7.2), p(11.9, 7.2))], 1.3, 1.7)
        let b: HandShape = stroke([
            HandLine.arc(center: p(14.6, 7.2), radius: 2.4, from: 180, sweep: 338, grow: -0.08),
        ], 1.3, 1.8)
        let c: HandShape = stroke([HandLine.bowed(p(17.4, 7.2), p(20.2, 7.2), bow: 0)], 1.7, 1.95)
        let d: HandShape = stroke([HandLine.bowed(p(3.8, 16.8), p(6.3, 16.8), bow: 0)], 1.3, 1.5)
        let e: HandShape = stroke([
            HandLine.arc(center: p(9.1, 16.8), radius: 2.4, from: 180, sweep: 338, grow: -0.08),
        ], 1.3, 1.8)
        let f: HandShape = stroke([HandLine.bowed(p(11.9, 16.8), p(20.2, 16.8))], 1.5, 2)
        return [a, b, c, d, e, f]
    }

    static func picture() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(3.6, 5.2), p(20.4, 5.1), p(20.4, 18.9), p(3.6, 19), p(3.6, 6)]))
        let b: HandShape = stroke([
            HandLine.arc(center: p(8.7, 9.7), radius: 1.8, from: -60, sweep: 335, grow: -0.1),
        ], 1.1, 1.6)
        let c: HandShape = stroke(HandLine.corners([p(5.6, 18.4), p(13.6, 11), p(19.8, 16.6)]), 1.2, 1.8)
        return [a, b, c]
    }

    static func edit() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([
            p(4.3, 19.7), p(5.6, 14.9), p(15.8, 4.6), p(19.4, 8.2), p(9.1, 18.4), p(5, 19.6),
        ]))
        let b: HandShape = stroke([HandLine.bowed(p(13.4, 7.3), p(16.7, 10.6), bow: 0.1)], 1.2, 1.6)
        return [a, b]
    }

    static func duplicate() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([
            p(8.6, 8.8), p(20.2, 8.7), p(20.2, 20.2), p(8.6, 20.3), p(8.6, 9.6),
        ]))
        let b: HandShape = stroke(HandLine.corners([p(15.4, 6), p(15.3, 3.8), p(3.8, 3.7), p(3.7, 15.2), p(5.8, 15.3)]))
        return [a, b]
    }

    /// A line and the stroke that divides it (slice 10.6b).
    static func trim() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(3, 12), p(8.6, 12.1))], 1.3, 1.6)
        let b: HandShape = stroke([HandLine.bowed(p(15.4, 11.9), p(21, 12))], 1.7, 2)
        let c: HandShape = stroke([HandLine.bowed(p(14.4, 4), p(9.6, 20))], 1.4, 2.1)
        return [a, b, c]
    }

    static func minus() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(5, 12), p(19, 12))])
        return [a]
    }

    static func remove() -> [HandShape] {
        let a: HandShape = stroke([openRing])
        let b: HandShape = stroke([HandLine.bowed(p(8, 12), p(16, 12))], 1.5, 2.1)
        return [a, b]
    }

    static func close() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(6.2, 6.2), p(17.8, 17.8))])
        let b: HandShape = stroke([HandLine.bowed(p(17.8, 6.2), p(6.2, 17.8))])
        return [a, b]
    }

    static func trash() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(4.2, 6.9), p(19.8, 6.8))])
        let b: HandShape = stroke(HandLine.corners([p(9, 6.5), p(9.3, 3.9), p(14.7, 3.8), p(15, 6.4)]), 1.2, 1.7)
        let c: HandShape = stroke(HandLine.corners([p(6.1, 7.3), p(7.1, 20.1), p(16.9, 20), p(17.9, 7.3)]))
        let d: HandShape = stroke([HandLine.bowed(p(10.2, 10.6), p(10.4, 16.5))], 1.1, 1.6)
        let e: HandShape = stroke([HandLine.bowed(p(13.8, 10.6), p(13.6, 16.5))], 1.1, 1.6)
        return [a, b, c, d, e]
    }

    static func share() -> [HandShape] {
        let a: HandShape = stroke(tray)
        let b: HandShape = stroke([HandLine.bowed(p(12, 15), p(12, 4.2))])
        let c: HandShape = stroke(HandLine.corners([p(7.9, 8), p(12, 3.9), p(16.1, 8)]), 1.4, 1.9)
        return [a, b, c]
    }

    static func restore() -> [HandShape] {
        let a: HandShape = stroke([HandLine.arc(center: p(12.2, 12.6), radius: 7.9, from: 158, sweep: -300)])
        let b: HandShape = stroke(HandLine.corners([p(5.3, 3.7), p(5.5, 8.2), p(10, 8.2)]), 1.4, 1.9)
        return [a, b]
    }

    static func refresh() -> [HandShape] {
        let a: HandShape = stroke([HandLine.arc(center: p(11.8, 12.6), radius: 7.9, from: 22, sweep: 300)])
        let b: HandShape = stroke(HandLine.corners([p(18.7, 3.7), p(18.5, 8.2), p(14, 8.2)]), 1.4, 1.9)
        return [a, b]
    }

    static func sort() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(8, 19.2), p(8, 5.2))])
        let b: HandShape = stroke(HandLine.corners([p(4.7, 8.4), p(8, 5), p(11.3, 8.4)]), 1.4, 1.9)
        let c: HandShape = stroke([HandLine.bowed(p(16, 4.8), p(16, 18.8))])
        let d: HandShape = stroke(HandLine.corners([p(12.7, 15.6), p(16, 19), p(19.3, 15.6)]), 1.4, 1.9)
        return [a, b, c, d]
    }

    static func upDown() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(7.2, 9.3), p(12, 4.6), p(16.8, 9.3)]), 1.4, 2.2)
        let b: HandShape = stroke(HandLine.corners([p(7.2, 14.7), p(12, 19.4), p(16.8, 14.7)]), 1.4, 2.2)
        return [a, b]
    }

    static func done() -> [HandShape] {
        let a: HandShape = stroke([openRing])
        let b: HandShape = stroke(HandLine.corners([p(8.1, 12.4), p(11, 15.3), p(15.9, 8.9)]), 1.5, 2.2)
        return [a, b]
    }

    static func ring() -> [HandShape] {
        let a: HandShape = stroke([openRing])
        return [a]
    }

    static func expand() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(10.4, 10.4), p(4.6, 4.6), bow: 0.1)])
        let b: HandShape = stroke(HandLine.corners([p(4.4, 10.6), p(4.3, 4.3), p(10.6, 4.3)]), 1.3, 1.8)
        let c: HandShape = stroke([HandLine.bowed(p(13.6, 13.6), p(19.4, 19.4), bow: 0.1)])
        let d: HandShape = stroke(HandLine.corners([p(19.6, 13.4), p(19.7, 19.7), p(13.4, 19.7)]), 1.3, 1.8)
        return [a, b, c, d]
    }

    static func collapse() -> [HandShape] {
        let a: HandShape = stroke([HandLine.bowed(p(3.9, 3.9), p(10, 10), bow: 0.1)])
        let b: HandShape = stroke(HandLine.corners([p(10.1, 3.9), p(10.2, 10.2), p(3.9, 10.2)]), 1.3, 1.8)
        let c: HandShape = stroke([HandLine.bowed(p(20.1, 20.1), p(14, 14), bow: 0.1)])
        let d: HandShape = stroke(HandLine.corners([p(13.9, 20.1), p(13.8, 13.8), p(20.1, 13.8)]), 1.3, 1.8)
        return [a, b, c, d]
    }

    static func bell() -> [HandShape] {
        let a: HandShape = stroke([
            [
                p(4.9, 17.2), p(6.4, 15), p(6.7, 11), p(7.8, 7), p(12, 4.8), p(16.2, 7), p(17.3, 11), p(17.6, 15),
                p(19.1, 17.1),
            ],
            HandLine.bowed(p(19.1, 17.1), p(5.8, 17.3)),
        ])
        let b: HandShape = stroke([[p(9.9, 19.7), p(12, 20.9), p(14.1, 19.6)]], 1.3, 1.8)
        let c: HandShape = stroke([HandLine.bowed(p(12, 2.8), p(12, 4.6), bow: 0)], 1.5, 1.8)
        return [a, b, c]
    }

    static func seal() -> [HandShape] {
        let a: HandShape = stroke([
            [
                p(10.42, 3.04), p(13.64, 4.58), p(17.22, 4.55), p(18.41, 7.92), p(20.96, 10.42), p(19.42, 13.64),
                p(19.45, 17.22), p(16.08, 18.41), p(13.58, 20.96), p(10.36, 19.42), p(6.78, 19.45), p(5.59, 16.08),
                p(3.04, 13.58), p(4.58, 10.36), p(4.55, 6.78), p(7.92, 5.59), p(9.1, 4.03),
            ],
        ])
        let b: HandShape = stroke(HandLine.corners([p(8.6, 12.3), p(11.1, 14.8), p(15.3, 9.4)]), 1.4, 2)
        return [a, b]
    }

    static func clock() -> [HandShape] {
        let a: HandShape = stroke([openRing])
        let b: HandShape = stroke(HandLine.corners([p(12, 6.9), p(12, 12.3), p(15.6, 14.3)]), 1.4, 1.9)
        return [a, b]
    }

    static func warning() -> [HandShape] {
        let a: HandShape = stroke(HandLine.corners([p(12.1, 4.2), p(20.8, 19.3), p(3.2, 19.4), p(11.5, 5.1)]))
        let b: HandShape = stroke([HandLine.bowed(p(12, 10), p(12, 14.3), bow: 0.08)], 1.5, 2.1)
        let c: HandShape = .dot(center: p(12, 16.8), radius: 1)
        return [a, b, c]
    }

    static func question() -> [HandShape] {
        let a: HandShape = stroke([HandLine.arc(center: p(12, 12), radius: 8.7, from: -60, sweep: 340, grow: -0.05)])
        let b: HandShape = stroke([
            [
                p(9.4, 9.7), p(10.1, 7.9), p(12.1, 7.2), p(14.1, 8.1), p(14.4, 10), p(13.2, 11.5), p(12.1, 12.6),
                p(12, 13.9),
            ],
        ], 1.4, 1.95)
        let c: HandShape = .dot(center: p(12, 16.6), radius: 1)
        return [a, b, c]
    }

    static func offline() -> [HandShape] {
        let a: HandShape = .dot(center: p(11.4, 18.9), radius: 1.4)
        let b: HandShape = stroke([
            HandLine.arc(center: p(12, 18.7), radius: 7.2, from: -62, sweep: 22, every: 10),
        ], 1.5, 1.9)
        let c: HandShape = stroke([
            HandLine.arc(center: p(12, 18.7), radius: 6.6, from: -142, sweep: 28, every: 10),
        ], 1.3, 1.7)
        let d: HandShape = stroke([
            HandLine.arc(center: p(12, 18.7), radius: 12.2, from: -92, sweep: 48, every: 10),
        ], 1.4, 2.05)
        let e: HandShape = stroke([
            HandLine.arc(center: p(12, 18.7), radius: 11.8, from: -138, sweep: 12, every: 5),
        ], 1.3, 1.7)
        let f: HandShape = stroke([HandLine.bowed(p(4.9, 4.4), p(18.9, 20.2))])
        return [a, b, c, d, e, f]
    }

    // MARK: The sound, in the player (slice 10.6f)

    /// The crossfade: two records that overlap, one leaving and one coming.
    static func crossfade() -> [HandShape] {
        let a: HandShape = stroke([
            HandLine.arc(center: p(8.7, 12), radius: 5.5, from: 40, sweep: 338, grow: -0.05),
        ], 1.25, 1.9)
        let b: HandShape = stroke([
            HandLine.arc(center: p(15.3, 12), radius: 5.5, from: 220, sweep: 338, grow: -0.05),
        ], 1.3, 2.05)
        return [a, b]
    }

    /// Even volume: four bars of the music, and the one line they all reach.
    static func evenVolume() -> [HandShape] {
        var shapes: [HandShape] = [stroke([HandLine.bowed(p(3.4, 6.2), p(20.6, 6.2), bow: 0.3)], 1.25, 1.9)]
        for x: Double in [6, 10, 14, 18] {
            shapes.append(stroke([HandLine.bowed(p(x, 19.6), p(x, 10.2), bow: 0.1)], 1.3, 1.9))
        }
        return shapes
    }

    /// "Analogico": a record, and the arm on it.
    static func analog() -> [HandShape] {
        let a: HandShape = stroke([
            HandLine.arc(center: p(10.4, 13.2), radius: 7.3, from: -38, sweep: 338, grow: -0.05),
        ])
        let b: HandShape = .dot(center: p(10.4, 13.2), radius: 1.25)
        let c: HandShape = stroke(HandLine.corners([p(19.6, 3.8), p(19.9, 9.4), p(15.2, 13.4)]), 1.3, 2.1)
        let d: HandShape = .dot(center: p(19.6, 3.9), radius: 1.5)
        return [a, b, c, d]
    }
}

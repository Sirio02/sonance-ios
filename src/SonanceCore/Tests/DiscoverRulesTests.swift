import XCTest
@testable import SonanceCore

final class DiscoverRulesTests: XCTestCase {
    private let entry: DiscoverEntry = DiscoverEntry(
        id: "ab012", title: "[AB012] Banda Uno - Porto", creators: ["Banda Uno"],
        licenseURL: "http://creativecommons.org/licenses/by-nc/3.0/", date: "2011-05-06", subjects: ["jazz"],
        collections: ["fav-qualcuno", "netlabels", "etichetta"], totalBytes: 90_000_000)

    private func mp3(
        _ name: String, _ title: String? = nil, track: String? = nil, length: String? = "200", bytes: Int64? = 8_000_000,
        format: String = "VBR MP3", madeFrom: String? = nil
    ) -> DiscoverSourceFile {
        return DiscoverSourceFile(
            name: name, format: format, isOriginal: madeFrom == nil, madeFrom: madeFrom, title: title, track: track,
            length: length, bytes: bytes)
    }

    private func rejection(_ change: (inout DiscoverEntry) -> Void) -> DiscoverRejection? {
        var changed: DiscoverEntry = entry
        change(&changed)
        if case .failure(let reason) = DiscoverRules.summary(of: changed) { return reason }
        return nil
    }

    private func names(_ files: [DiscoverSourceFile]) throws -> [String] {
        return try DiscoverRules.record(of: entry, files: files).get().tracks.map { (track: DiscoverTrack) -> String in
            track.fileName
        }
    }

    private func recordRejection(_ files: [DiscoverSourceFile]) -> DiscoverRejection? {
        if case .failure(let reason) = DiscoverRules.record(of: entry, files: files) { return reason }
        return nil
    }

    // MARK: Shelf

    func testAGoodRecord() throws {
        let summary: DiscoverSummary = try DiscoverRules.summary(of: entry).get()
        XCTAssertEqual(summary.title, "Porto")
        XCTAssertEqual(summary.artist, "Banda Uno")
        XCTAssertEqual(summary.label, "etichetta", "the list of a person is not a label")
        XCTAssertEqual(summary.year, 2011)
        XCTAssertEqual(summary.license.name, "CC BY-NC 3.0")
    }

    func testWhatIsLeftOut() {
        XCTAssertNil(rejection { _ in })
        XCTAssertEqual(rejection { $0.licenseURL = nil }, .noLicense)
        XCTAssertEqual(rejection { $0.licenseURL = "https://example.org/mine" }, .noLicense)
        XCTAssertEqual(rejection { $0.title = " - " }, .noTitle)
        XCTAssertEqual(rejection { $0.creators = []; $0.title = "Porto" }, .noArtist)
        XCTAssertEqual(rejection { $0.totalBytes = 3_000_000_000 }, .tooLarge)
        XCTAssertEqual(rejection { $0.id = "../porto" }, .badID)
        XCTAssertEqual(rejection { $0.id = "" }, .badID)
        XCTAssertEqual(rejection { $0.id = "porto/uno" }, .badID)
    }

    func testPodcastsAndBroadcastsAreNotRecords() {
        XCTAssertEqual(rejection { $0.title = "Porto Podcast 22" }, .notARecord)
        XCTAssertEqual(rejection { $0.title = "Porto Episode 5: Sera" }, .notARecord)
        XCTAssertEqual(rejection { $0.title = "Porto Transmission No. 212" }, .notARecord)
        XCTAssertEqual(rejection { $0.subjects = ["techno", "DJ-Set"] }, .notARecord)
        XCTAssertEqual(rejection { $0.subjects = ["jazz, Radio, live"] }, .notARecord)
        XCTAssertNil(rejection { $0.title = "Radio Porto" }, "a word in a title is not a broadcast")
        XCTAssertNil(rejection { $0.title = "Transmission" })
        XCTAssertNil(rejection { $0.subjects = ["radio rock"] })
    }

    // MARK: Tracks

    func testTracksInTheirOrder() throws {
        let files: [DiscoverSourceFile] = [
            mp3("b.mp3", "Sera", track: "2/2"), mp3("a.mp3", "Notte", track: "10"), mp3("c.mp3", "Alba", track: "01"),
        ]
        let record: DiscoverRecord = try DiscoverRules.record(of: entry, files: files).get()
        XCTAssertEqual(record.tracks.map(\.title), ["Alba", "Sera", "Notte"])
        XCTAssertEqual(record.tracks.map(\.number), [1, 2, 3])
        XCTAssertEqual(record.totalBytes, 24_000_000)
        XCTAssertEqual(record.totalSeconds, 600)
        XCTAssertNil(record.coverFileName)
    }

    func testDoubtfulNumbersGiveWayToTheNames() throws {
        XCTAssertEqual(
            try names([mp3("10 a.mp3", "A", track: "1"), mp3("2 b.mp3", "B", track: "1")]), ["2 b.mp3", "10 a.mp3"])
        XCTAssertEqual(try names([mp3("2 b.mp3", "B", track: "1"), mp3("1 a.mp3", "A")]), ["1 a.mp3", "2 b.mp3"])
        XCTAssertEqual(
            try names([mp3("CD2/1.mp3", "C", track: "1"), mp3("CD1/2.mp3", "B", track: "2"),
                       mp3("CD1/1.mp3", "A", track: "1")]),
            ["CD1/1.mp3", "CD1/2.mp3", "CD2/1.mp3"])
    }

    func testOneFilePerTrack() throws {
        let flac = DiscoverSourceFile(name: "1.flac", format: "Flac", title: "Alba", length: "200", bytes: 30_000_000)
        // The site's own copies and its 64 kbps preview stay out.
        XCTAssertEqual(
            try names([
                flac, mp3("1.mp3", "Alba"), mp3("1_vbr.mp3", "Alba", madeFrom: "1.mp3"),
                mp3("1_64kb.mp3", "Alba", format: "64Kbps MP3", madeFrom: "1.mp3"),
            ]), ["1.mp3"])
        // The same track at two rates: the bigger one.
        XCTAssertEqual(
            try names([
                mp3("vbr/1.mp3", "Alba", track: "1", length: "03:20"),
                mp3("320/1.mp3", "Alba", track: "1", length: "200.7", bytes: 9_000_000, format: "320Kbps MP3"),
            ]), ["320/1.mp3"])
        // Two tracks of the same name are two tracks.
        XCTAssertEqual(try names([mp3("1.mp3", "Alba", track: "1"), mp3("2.mp3", "Alba", track: "2")]).count, 2)
    }

    func testALosslessRecordPlaysFromTheCopiesOfTheSite() throws {
        let wav = DiscoverSourceFile(name: "Alba.wav", format: "WAVE", length: "200", bytes: 30_000_000)
        let copies: DiscoverRecord = try DiscoverRules.record(of: entry, files: [
            wav, mp3("Alba.mp3", bytes: 3_000_000, format: "128Kbps MP3", madeFrom: "Alba.wav"),
            mp3("Alba_vbr.mp3", bytes: 5_000_000, madeFrom: "Alba.wav"),
        ]).get()
        XCTAssertEqual(copies.tracks.map(\.fileName), ["Alba_vbr.mp3"])
        XCTAssertEqual(copies.tracks.map(\.title), ["Alba"])
        // One MP3 of everything beside the album in FLAC.
        XCTAssertEqual(
            try names([
                mp3("tutto.mp3", "Tutto", length: "400"), mp3("1.mp3", "Alba", madeFrom: "1.flac"),
                mp3("2.mp3", "Sera", madeFrom: "2.flac"),
            ]), ["1.mp3", "2.mp3"])
    }

    func testATrackThatIsOnlyLosslessCompletesTheRecord() throws {
        let files: [DiscoverSourceFile] = [
            mp3("01 Alba.mp3", "Alba", length: "200"), mp3("02 Sera.mp3", "Sera", length: "300"),
            // The site's copies of the same two in FLAC, and of a third one in WAV.
            mp3("01 Alba_vbr.mp3", "Alba", length: "201", madeFrom: "01 Alba.flac"),
            mp3("02 Sera_vbr.mp3", length: "300", madeFrom: "02 Sera.flac"),
            mp3("03 Notte_vbr.mp3", length: "250", madeFrom: "03 Notte.wav"),
        ]
        XCTAssertEqual(try names(files), ["01 Alba.mp3", "02 Sera.mp3", "03 Notte_vbr.mp3"])
        // A mix of the whole record in WAV adds nothing.
        XCTAssertEqual(
            try names(Array(files.prefix(2)) + [mp3("mix.mp3", "Mix", length: "495", madeFrom: "mix.wav")]).count, 2)
    }

    func testTwoRatesWithoutTags() throws {
        XCTAssertEqual(
            try names([
                mp3("vbr/01 Alba.mp3"), mp3("320/01 Alba.mp3", bytes: 9_000_000), mp3("vbr/02 Sera.mp3", length: "90"),
                mp3("320/02 Sera.mp3", length: "91", bytes: 9_000_000),
            ]), ["320/01 Alba.mp3", "320/02 Sera.mp3"])
        XCTAssertEqual(
            try names([mp3("CD1/01.mp3", "Alba"), mp3("CD2/01.mp3", "Sera"), mp3("CD3/01.mp3")]).count, 3,
            "the first tracks of three discs")
    }

    func testACopyTakesLengthAndTagsFromItsSource() throws {
        let flac = DiscoverSourceFile(
            name: "02.flac", format: "Flac", title: "Sera", artist: "Banda Due", track: "2", length: "428.45",
            bytes: 30_000_000)
        let record: DiscoverRecord = try DiscoverRules.record(
            of: entry, files: [flac, mp3("02_vbr.mp3", length: "39:40", madeFrom: "02.flac")]).get()
        XCTAssertEqual(record.tracks.map(\.seconds), [428.45])
        XCTAssertEqual(record.tracks.map(\.title), ["Sera"])
        XCTAssertEqual(record.tracks.map(\.artist), ["Banda Due"])
    }

    func testNumbersWrittenInTheTitles() throws {
        func titles(_ files: [DiscoverSourceFile]) throws -> [String] {
            return try DiscoverRules.record(of: entry, files: files).get().tracks.map(\.title)
        }
        XCTAssertEqual(
            try titles([
                mp3("a.mp3", "01 - Alba", track: "1"), mp3("b.mp3", "02. Sera", track: "2"),
                mp3("c.mp3", "Notte", track: "3"),
            ]),
            ["Alba", "Sera", "Notte"])
        XCTAssertEqual(
            try titles([
                mp3("a.mp3", "1 Giorno", track: "1"), mp3("b.mp3", "Sera", track: "2"),
                mp3("c.mp3", "99 Rose", track: "3"),
            ]),
            ["1 Giorno", "Sera", "99 Rose"])
    }

    func testTracksWithoutAFileToPlayOrTooBig() {
        XCTAssertEqual(recordRejection([]), .noMP3)
        XCTAssertEqual(recordRejection([mp3("1.ogg", "Alba", format: "Ogg Vorbis")]), .noMP3)
        XCTAssertEqual(recordRejection([mp3("1.mp3", "Alba", bytes: nil)]), .noMP3)
        XCTAssertEqual(recordRejection([mp3("1.mp3", "Alba", length: "57:00")]), .tooLarge)
        XCTAssertEqual(recordRejection([mp3("1.mp3", "Alba", bytes: 198_000_000)]), .tooLarge)
        let many: [DiscoverSourceFile] = (1...41).map { (number: Int) -> DiscoverSourceFile in
            mp3("\(number).mp3", "Brano \(number)", bytes: 1_000_000)
        }
        XCTAssertEqual(recordRejection(many), .tooLarge)
        XCTAssertNil(recordRejection(Array(many.dropLast())))
    }

    func testNamesOfTheTracks() throws {
        XCTAssertEqual(recordRejection([mp3("01.mp3"), mp3("02.mp3"), mp3("03 Sera.mp3")]), .untitledTracks)
        let record: DiscoverRecord = try DiscoverRules.record(
            of: entry, files: [mp3("01 Alba.mp3"), mp3("02.mp3"), mp3("03 - Banda Uno - Sera.mp3")]).get()
        XCTAssertEqual(record.tracks.map(\.title), ["Alba", "Porto 2", "Sera"])
        XCTAssertEqual(record.tracks.map(\.artist), ["Banda Uno", "Banda Uno", "Banda Uno"])
    }

    func testABigItemOpensWhenItsTracksAreFine() {
        var heavy: DiscoverEntry = entry
        heavy.totalBytes = 3_000_000_000
        XCTAssertNoThrow(try DiscoverRules.record(of: heavy, files: [mp3("1.mp3", "Alba")]).get())
    }

    func testLengths() {
        XCTAssertEqual(DiscoverRules.seconds("264.71"), 264.71)
        XCTAssertEqual(DiscoverRules.seconds("04:29"), 269)
        XCTAssertEqual(DiscoverRules.seconds("1:02:03"), 3723)
        for text: String? in [nil, "", "0", "a:b", "-5", "nan"] { XCTAssertNil(DiscoverRules.seconds(text)) }
    }

    // MARK: Cover

    func testTheFrontIsTheCover() {
        func picture(_ name: String, bytes: Int64 = 300_000, isOriginal: Bool = true) -> DiscoverSourceFile {
            return DiscoverSourceFile(name: name, format: "JPEG", isOriginal: isOriginal, bytes: bytes)
        }
        let back: DiscoverSourceFile = picture("ab012_back.jpg")
        let tile: DiscoverSourceFile = picture("__ia_thumb.jpg", bytes: 20_000)
        XCTAssertEqual(DiscoverRules.cover([back, tile, picture("ab012_front.png")]), "ab012_front.png")
        XCTAssertEqual(DiscoverRules.cover([back, picture("z.jpg"), picture("Cover.JPG")]), "Cover.JPG")
        XCTAssertEqual(DiscoverRules.cover([tile, back, picture("ab012b.jpg"), picture("ab012a.jpg")]), "ab012a.jpg")
        XCTAssertEqual(DiscoverRules.cover([tile, back]), "ab012_back.jpg")
        XCTAssertEqual(DiscoverRules.cover([tile]), "__ia_thumb.jpg")
        XCTAssertEqual(
            DiscoverRules.cover([picture("feedback_back.jpg"), picture("feedback_front.jpg")]), "feedback_front.jpg")
        XCTAssertEqual(DiscoverRules.cover([picture("a.jpg"), picture("feedback_cover.jpg")]), "feedback_cover.jpg")
        XCTAssertEqual(
            DiscoverRules.cover([picture("Archive.org_icon.jpg"), picture("badge.jpg", bytes: 22_000), picture("z.jpg")]),
            "z.jpg")
        XCTAssertEqual(
            DiscoverRules.cover([picture("front.png", bytes: 9_000_000), picture("cover.jpg")]), "cover.jpg",
            "more than the app downloads for a picture")
        XCTAssertNil(DiscoverRules.cover([
            picture("front.jpg", bytes: 90_000_000), picture("front.jpg", bytes: 900),
            picture("front_thumb.jpg", isOriginal: false), picture("front.pdf"),
        ]))
    }
}

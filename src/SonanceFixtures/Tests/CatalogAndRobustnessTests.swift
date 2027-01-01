import SonanceCore
import SonanceFixtures
import XCTest

final class FixtureCatalogTests: XCTestCase {
    /// What the pure parsers read from a pure fixture (empty when the container has no tag).
    private func read(_ spec: FixtureSpec, _ bytes: [UInt8]) -> TagSet? {
        switch spec.kind {
        case .mp3:
            return ID3v2.parse(bytes)?.tags ?? TagSet()
        case .flac:
            return FLACMetadata.parse(bytes)?.tags
        case .wav:
            return RIFFTags.parse(bytes)?.merged
        case .m4aAAC, .m4aALAC:
            return MP4Tags.parse(bytes)
        }
    }

    func testCatalogListsTheTwelveFixtures() {
        XCTAssertEqual(
            FixtureCatalog.all.map { $0.id },
            ["mp3-id3v23", "mp3-id3v24", "mp3-untagged", "flac-tagged", "flac-untagged", "wav-info", "wav-info-utf8", "wav-id3",
             "wav-untagged", "m4a-aac", "m4a-alac", "m4a-untagged"])
        XCTAssertEqual(Set(FixtureCatalog.all.map { $0.id }).count, FixtureCatalog.all.count)
        XCTAssertEqual(FixtureCatalog.spec(id: "flac-tagged")?.fileExtension, "flac")
        XCTAssertNil(FixtureCatalog.spec(id: "nope"))
    }

    func testPureFixturesRoundTrip() throws {
        var checked = 0
        for spec in FixtureCatalog.all where !spec.needsAppleEncoder {
            let bytes = try XCTUnwrap(FixtureCatalog.bytes(for: spec), spec.id)
            XCTAssertFalse(bytes.isEmpty, spec.id)
            let tags = try XCTUnwrap(read(spec, bytes), spec.id)
            assertTags(tags, spec.expected, spec.id)
            // Fields the container cannot carry must not appear either.
            for field in TagField.allCases where !field.isPresent(in: spec.expected) {
                XCTAssertFalse(field.isPresent(in: tags), "\(spec.id) \(field.rawValue) should be absent")
            }
            checked += 1
        }
        XCTAssertEqual(checked, 9)
    }

    func testAppleEncoderFixturesHaveNoPureBytes() {
        for spec in FixtureCatalog.all where spec.needsAppleEncoder {
            XCTAssertNil(FixtureCatalog.bytes(for: spec), spec.id)
            XCTAssertEqual(spec.fileExtension, "m4a")
        }
        XCTAssertEqual(FixtureCatalog.all.filter { $0.needsAppleEncoder }.count, 3)
    }

    func testBytesAreDeterministic() {
        for spec in FixtureCatalog.all where !spec.needsAppleEncoder {
            XCTAssertEqual(FixtureCatalog.bytes(for: spec), FixtureCatalog.bytes(for: spec), spec.id)
        }
    }

    func testExpectedTagSetsReflectTheContainer() throws {
        let wavInfo = try XCTUnwrap(FixtureCatalog.spec(id: "wav-info")).expected
        XCTAssertNil(wavInfo.artwork)
        XCTAssertNil(wavInfo.albumArtist)
        XCTAssertNil(wavInfo.discNumber)
        XCTAssertTrue(wavInfo.replayGain.isEmpty)
        XCTAssertNil(wavInfo.iTunNormGainDB)
        let flac = try XCTUnwrap(FixtureCatalog.spec(id: "flac-tagged")).expected
        XCTAssertNil(flac.iTunNormGainDB)
        XCTAssertNotNil(flac.artwork)
        for id in ["mp3-untagged", "flac-untagged", "wav-untagged", "m4a-untagged"] {
            XCTAssertTrue(try XCTUnwrap(FixtureCatalog.spec(id: id)).expected.isEmpty, id)
        }
        XCTAssertEqual(
            try XCTUnwrap(FixtureTags.full.iTunNormGainDB), FixtureTags.iTunNORMGainDB, accuracy: 1e-12)
    }

    func testITunNORMStringDecodesToTheExpectedGain() throws {
        let gain = try XCTUnwrap(ReplayGain.parseITunNorm(FixtureTags.iTunNORMString))
        XCTAssertEqual(gain, FixtureTags.iTunNORMGainDB, accuracy: 1e-9)
    }

    func testFixtureValuesAreClearlyFictional() throws {
        // The cover is a generated PNG, the strings are invented (public repository).
        let cover = try XCTUnwrap(FixtureTags.full.artwork)
        XCTAssertEqual(Array(cover.bytes.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertEqual(FixtureTags.full.artist, "Banda Ünïcode")
        XCTAssertEqual(FixtureTags.full.album, "Sintetico Vol. 1")
    }
}

final class ParserRobustnessTests: XCTestCase {
    private func runAllParsers(_ bytes: [UInt8]) {
        _ = ID3v2.parse(bytes)
        _ = ID3v2.leadingTagSize(in: bytes)
        _ = FLACMetadata.parse(bytes)
        _ = RIFFTags.parse(bytes)
        _ = MP4Tags.parse(bytes)
    }

    /// Pure fixtures plus two synthetic MP4 files carrying the full tag set.
    private func corpus() throws -> [(String, [UInt8])] {
        var files: [(String, [UInt8])] = []
        for spec in FixtureCatalog.all where !spec.needsAppleEncoder {
            let bytes = try XCTUnwrap(FixtureCatalog.bytes(for: spec))
            files.append((spec.id, bytes))
        }
        for moovFirst in [true, false] {
            let bytes = try mp4(moovFirst: moovFirst)
            files.append((moovFirst ? "mp4-moov-first" : "mp4-mdat-first", bytes))
        }
        return files
    }

    private func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        let size = payload.count + 8
        var out: [UInt8] = [
            UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF), UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF),
        ]
        out += asciiBytes(type)
        return out + payload
    }

    private func mp4(moovFirst: Bool) throws -> [UInt8] {
        let table = box("stco", [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 40])
        let moov = box("moov", box("trak", box("mdia", box("minf", box("stbl", table)))))
        let ftyp = box("ftyp", asciiBytes("M4A ") + [0, 0, 0, 0])
        let mdat = box("mdat", [UInt8](repeating: 7, count: 64))
        let file = moovFirst ? ftyp + moov + mdat : ftyp + mdat + moov
        return try XCTUnwrap(
            MP4MetadataInjector.inject(into: file, tags: FixtureTags.full, iTunNORM: FixtureTags.iTunNORMString))
    }

    func testTruncationAtManyLengths() throws {
        var random = TestRandom(seed: 0x5EED_0001)
        var cases = 0
        for (_, bytes) in try corpus() {
            var lengths = Array(0 ..< min(100, bytes.count))
            lengths.append(bytes.count - 1)
            lengths.append(bytes.count / 2)
            for _ in 0 ..< 80 {
                let length = random.below(bytes.count)
                lengths.append(length)
            }
            for length in lengths where length >= 0 && length <= bytes.count {
                runAllParsers(Array(bytes[0 ..< length]))
                cases += 1
            }
        }
        XCTAssertGreaterThan(cases, 1500)
    }

    func testRandomByteFlips() throws {
        var random = TestRandom(seed: 0x5EED_0002)
        var cases = 0
        for (_, bytes) in try corpus() {
            let window = min(bytes.count, 20_000)
            for _ in 0 ..< 250 {
                var mutated = bytes
                let flips = 1 + random.below(4)
                for _ in 0 ..< flips {
                    // Mostly inside the metadata, sometimes anywhere.
                    let anywhere = random.below(5) == 0
                    let position = random.below(anywhere ? bytes.count : window)
                    let replacement = random.byte()
                    mutated[position] = replacement
                }
                runAllParsers(mutated)
                cases += 1
            }
        }
        XCTAssertGreaterThan(cases, 2000)
    }

    func testFlipsOfHeaderBytesOnly() throws {
        // Exhaustive single-byte changes over the first 64 bytes of each fixture (0x00, 0xFF, 0x7F, 0x80).
        var cases = 0
        for (_, bytes) in try corpus() {
            for position in 0 ..< min(64, bytes.count) {
                for value in [UInt8(0x00), 0xFF, 0x7F, 0x80] {
                    var mutated = bytes
                    mutated[position] = value
                    runAllParsers(mutated)
                    cases += 1
                }
            }
        }
        XCTAssertGreaterThan(cases, 1000)
    }

    func testRandomGarbageAndFakeHeaders() {
        var random = TestRandom(seed: 0x5EED_0003)
        let prefixes: [[UInt8]] = [
            [], asciiBytes("ID3") + [4, 0, 0], asciiBytes("fLaC"), asciiBytes("RIFF") + [0, 0, 0, 0] + asciiBytes("WAVE"),
            [0, 0, 0, 24] + asciiBytes("ftypM4A "), [0, 0, 0, 40] + asciiBytes("moov"),
        ]
        var cases = 0
        for _ in 0 ..< 1500 {
            var bytes = prefixes[random.below(prefixes.count)]
            let tail = random.below(300)
            for _ in 0 ..< tail { bytes.append(random.byte()) }
            runAllParsers(bytes)
            cases += 1
        }
        XCTAssertEqual(cases, 1500)
    }

    func testOversizedDeclaredLengthsReturnNil() {
        // ID3: header size above the cap; v2.4 frame size above the cap (sync-safe 0x0FFFFFFF).
        XCTAssertNil(ID3v2.parse(asciiBytes("ID3") + [4, 0, 0, 0x7F, 0x7F, 0x7F, 0x7F] + [UInt8](repeating: 0, count: 32)))
        let hugeFrame = asciiBytes("TIT2") + [0x7F, 0x7F, 0x7F, 0x7F, 0, 0, 0x03, 0x41]
        let tag = ID3v2Writer.tag(frames: [hugeFrame], version: .v24)
        XCTAssertNil(ID3v2.parse(tag))
        // RIFF: a LIST chunk of 4 GiB - 16 bytes.
        let riff = asciiBytes("RIFF") + [0, 0, 0, 0] + asciiBytes("WAVE") + asciiBytes("LIST") + [0xF0, 0xFF, 0xFF, 0xFF]
        XCTAssertNil(RIFFTags.parse(riff))
        // MP4: moov of 2 GiB, and a 64-bit moov of 1 TiB.
        XCTAssertNil(MP4Tags.parse([0x7F, 0xFF, 0xFF, 0xFF] + asciiBytes("moov") + [UInt8](repeating: 0, count: 8)))
        XCTAssertNil(
            MP4Tags.parse([0, 0, 0, 1] + asciiBytes("moov") + [0, 0, 1, 0, 0, 0, 0, 0] + [UInt8](repeating: 0, count: 8)))
    }

    func testOversizedInnerLengthsDoNotCrashOrAllocate() throws {
        // MP4: an ilst text item whose data box declares 1 GiB (the box really holds 10 bytes).
        let hugeData: [UInt8] = [0x40, 0, 0, 0] + asciiBytes("data") + [0, 0, 0, 1, 0, 0, 0, 0, 65, 66]
        let item = box("aART", hugeData)
        let ilst = box("ilst", item)
        let meta = box("meta", [0, 0, 0, 0] + handler("mdir") + ilst)
        let moov = box("moov", box("udta", meta))
        let parsed = try XCTUnwrap(MP4Tags.parse(moov))
        XCTAssertNil(parsed.albumArtist, "the oversized item is skipped")
    }

    /// hdlr box: version/flags, pre_defined, handler type, manufacturer + flags + name (24 bytes of payload at least).
    private func handler(_ type: String) -> [UInt8] {
        box("hdlr", [0, 0, 0, 0, 0, 0, 0, 0] + asciiBytes(type) + [UInt8](repeating: 0, count: 13))
    }

    private func textItem(_ type: [UInt8], _ text: String) -> [UInt8] {
        let data = box("data", [0, 0, 0, 1, 0, 0, 0, 0] + asciiBytes(text))
        var out: [UInt8] = [0, 0, 0, UInt8(data.count + 8)]
        out += type
        return out + data
    }

    func testMetaWithoutMdirHandlerIsSkippedAndTheNextOneWins() throws {
        let title: [UInt8] = [0xA9, 0x6E, 0x61, 0x6D]  // (c)nam
        // QuickTime-style moov > meta with handler "mdta" comes first and must be ignored.
        let quickTime = box("meta", [0, 0, 0, 0] + handler("mdta") + box("ilst", textItem(title, "wrong")))
        let itunes = box("udta", box("meta", [0, 0, 0, 0] + handler("mdir") + box("ilst", textItem(title, "right"))))
        let moov = box("moov", quickTime + itunes)
        XCTAssertEqual(try XCTUnwrap(MP4Tags.parse(moov)).title, "right")

        // Without any mdir meta the file has no readable tags (empty set, not nil).
        let onlyQuickTime = box("moov", quickTime)
        XCTAssertEqual(MP4Tags.parse(onlyQuickTime), TagSet())

        // A meta without an hdlr box is not an iTunes meta either.
        let noHandler = box("moov", box("udta", box("meta", [0, 0, 0, 0] + box("ilst", textItem(title, "x")))))
        XCTAssertEqual(MP4Tags.parse(noHandler), TagSet())

        // A truncated hdlr does not trap.
        let shortHandler = box("moov", box("udta", box("meta", [0, 0, 0, 0] + box("hdlr", [0, 0, 0, 0]) + box("ilst", []))))
        XCTAssertEqual(MP4Tags.parse(shortHandler), TagSet())
    }
}

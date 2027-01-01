import SonanceCore
import SonanceFixtures
import XCTest

final class MP4InjectorTests: XCTestCase {
    private let full = FixtureTags.full
    private let norm = FixtureTags.iTunNORMString

    // MARK: Synthetic MP4 skeleton

    private func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        let size = UInt32(payload.count + 8)
        out += [UInt8(size >> 24), UInt8((size >> 16) & 0xFF), UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)]
        for scalar in type.unicodeScalars { out.append(UInt8(truncatingIfNeeded: scalar.value)) }
        return out + payload
    }

    private func u32(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private func u64(_ value: Int) -> [UInt8] {
        u32(value >> 32) + u32(value & 0xFFFF_FFFF)
    }

    private struct Skeleton {
        var file: [UInt8]
        var chunk1: [UInt8]
        var chunk2: [UInt8]
        var moovStart: Int
    }

    private let chunk1: [UInt8] = (0 ..< 16).map { UInt8(0xA0 + $0) }
    private let chunk2: [UInt8] = (0 ..< 16).map { UInt8(0xB0 + $0) }

    /// ftyp, moov (mvhd + two traks with one chunk-offset table each, optionally an old udta), mdat.
    private func skeleton(moovFirst: Bool, use64: Bool, oldUdta: Bool) -> Skeleton {
        func moov(_ offset1: Int, _ offset2: Int) -> [UInt8] {
            let table: [UInt8]
            if use64 {
                table = box("co64", [0, 0, 0, 0] + u32(2) + u64(offset1) + u64(offset2))
            } else {
                table = box("stco", [0, 0, 0, 0] + u32(2) + u32(offset1) + u32(offset2))
            }
            let trak = box("trak", box("mdia", box("minf", box("stbl", table))))
            var payload = box("mvhd", [UInt8](repeating: 0, count: 100)) + trak + trak
            if oldUdta {
                let oldTitle = box("\u{A9}nam", box("data", [0, 0, 0, 1, 0, 0, 0, 0] + asciiBytes("Old")))
                // An encoder-style meta: hdlr "mdir", an old title (replaced) and iTunSMPB (must survive).
                let hdlr = box("hdlr", [UInt8](repeating: 0, count: 8) + asciiBytes("mdir") + [UInt8](repeating: 0, count: 13))
                let smpb = box(
                    "----",
                    box("mean", [0, 0, 0, 0] + asciiBytes("com.apple.iTunes"))
                        + box("name", [0, 0, 0, 0] + asciiBytes("iTunSMPB"))
                        + box("data", [0, 0, 0, 1, 0, 0, 0, 0] + asciiBytes(" 00000000 00000840")))
                let meta = box("meta", [0, 0, 0, 0] + hdlr + box("ilst", oldTitle + smpb))
                payload += box("udta", box("free", [0, 0, 0, 0, 0]) + meta)
            }
            return box("moov", payload)
        }
        let ftyp = box("ftyp", asciiBytes("M4A ") + [0, 0, 0, 0] + asciiBytes("M4A mp42isom"))
        let mdat = box("mdat", chunk1 + chunk2)
        let moovSize = moov(0, 0).count
        let file: [UInt8]
        let moovStart: Int
        if moovFirst {
            let first = ftyp.count + moovSize + 8
            moovStart = ftyp.count
            file = ftyp + moov(first, first + 16) + mdat
        } else {
            let first = ftyp.count + 8
            moovStart = ftyp.count + mdat.count
            file = ftyp + mdat + moov(first, first + 16)
        }
        return Skeleton(file: file, chunk1: chunk1, chunk2: chunk2, moovStart: moovStart)
    }

    /// Entries of every stco (4-byte) or co64 (8-byte) table found in the file.
    private func tables(_ file: [UInt8], type: String, entrySize: Int) -> [[Int]] {
        var result: [[Int]] = []
        var from = 0
        let needle = asciiBytes(type)
        while from < file.count {
            guard let found = firstIndex(of: needle, in: Array(file[from...])) else { break }
            let index = from + found
            let count = readU32BE(file, at: index + 8) ?? 0
            var entries: [Int] = []
            for item in 0 ..< count {
                let at = index + 12 + item * entrySize
                if let value = (entrySize == 4 ? readU32BE(file, at: at) : readU64BE(file, at: at)) {
                    entries.append(value)
                }
            }
            result.append(entries)
            from = index + 4
        }
        return result
    }

    private func assertChunksResolve(_ file: [UInt8], use64: Bool, _ label: String, line: UInt = #line) {
        let found = tables(file, type: use64 ? "co64" : "stco", entrySize: use64 ? 8 : 4)
        XCTAssertEqual(found.count, 2, label, line: line)
        for entries in found {
            XCTAssertEqual(entries.count, 2, label, line: line)
            guard entries.count == 2, entries[1] + 16 <= file.count else { continue }
            XCTAssertEqual(Array(file[entries[0] ..< entries[0] + 16]), chunk1, label, line: line)
            XCTAssertEqual(Array(file[entries[1] ..< entries[1] + 16]), chunk2, label, line: line)
        }
    }

    private func topLevelTypes(_ file: [UInt8]) -> [String] {
        MP4Boxes.children(in: file, range: 0 ..< file.count).map { $0.type }
    }

    /// moov > udta > meta, with its children.
    private func metaBox(_ file: [UInt8]) -> (meta: MP4Box, children: [MP4Box], udtaChildren: [MP4Box])? {
        let top = MP4Boxes.children(in: file, range: 0 ..< file.count)
        guard let moov = top.first(where: { $0.type == "moov" }) else { return nil }
        let moovChildren = MP4Boxes.children(in: file, range: moov.payloadRange)
        guard let udta = moovChildren.first(where: { $0.type == "udta" }) else { return nil }
        let udtaChildren = MP4Boxes.children(in: file, range: udta.payloadRange)
        guard let meta = udtaChildren.first(where: { $0.type == "meta" }) else { return nil }
        let children = MP4Boxes.children(in: file, range: meta.payloadStart + 4 ..< meta.end)
        return (meta, children, udtaChildren)
    }

    // MARK: Tests

    func testMoovBeforeMdatShiftsChunkOffsets() throws {
        for use64 in [false, true] {
            let source = skeleton(moovFirst: true, use64: use64, oldUdta: false)
            assertChunksResolve(source.file, use64: use64, "source")
            let result = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: full, iTunNORM: norm))
            XCTAssertGreaterThan(result.count, source.file.count)
            XCTAssertEqual(topLevelTypes(result), ["ftyp", "moov", "mdat"])
            assertChunksResolve(result, use64: use64, "moov first, co64 \(use64)")
            assertTags(try XCTUnwrap(MP4Tags.parse(result)), full, "m4a moov first")
        }
    }

    func testMdatBeforeMoovKeepsChunkOffsets() throws {
        for use64 in [false, true] {
            let source = skeleton(moovFirst: false, use64: use64, oldUdta: false)
            let before = tables(source.file, type: use64 ? "co64" : "stco", entrySize: use64 ? 8 : 4)
            let result = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: full, iTunNORM: norm))
            XCTAssertEqual(topLevelTypes(result), ["ftyp", "mdat", "moov"])
            XCTAssertEqual(tables(result, type: use64 ? "co64" : "stco", entrySize: use64 ? 8 : 4), before)
            assertChunksResolve(result, use64: use64, "mdat first, co64 \(use64)")
            assertTags(try XCTUnwrap(MP4Tags.parse(result)), full, "m4a mdat first")
        }
    }

    func testExistingUdtaIsReplacedAndKeepsOtherBoxes() throws {
        let source = skeleton(moovFirst: true, use64: false, oldUdta: true)
        XCTAssertEqual(MP4Tags.parse(source.file)?.title, "Old")
        let result = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: full, iTunNORM: norm))
        let parts = try XCTUnwrap(metaBox(result))
        XCTAssertEqual(parts.udtaChildren.map { $0.type }, ["free", "meta"])
        XCTAssertEqual(MP4Tags.parse(result)?.title, full.title)
        assertChunksResolve(result, use64: false, "old udta")
        // Exactly one title survives (ours) and the encoder's iTunSMPB item is kept.
        let ilst = try XCTUnwrap(parts.children.first(where: { $0.type == "ilst" }))
        let itemTypes = MP4Boxes.children(in: result, range: ilst.payloadRange).map { $0.type }
        XCTAssertEqual(itemTypes.filter { $0 == "\u{A9}nam" }.count, 1)
        XCTAssertEqual(itemTypes.filter { $0 == "----" }.count, 6)  // 4 ReplayGain + iTunNORM + iTunSMPB
        let smpbName = asciiBytes("iTunSMPB")
        let found = result.indices.dropLast(smpbName.count).contains { Array(result[$0 ..< $0 + smpbName.count]) == smpbName }
        XCTAssertTrue(found, "iTunSMPB preserved")
    }

    func testInjectingTwiceReplacesAndCanShrink() throws {
        let source = skeleton(moovFirst: true, use64: false, oldUdta: false)
        let big = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: full, iTunNORM: norm))
        let small = try XCTUnwrap(MP4MetadataInjector.inject(into: big, tags: TagSet(title: "Piccolo")))
        XCTAssertLessThan(small.count, big.count, "negative size delta")
        assertChunksResolve(small, use64: false, "after shrinking")
        let tags = try XCTUnwrap(MP4Tags.parse(small))
        XCTAssertEqual(tags.title, "Piccolo")
        XCTAssertNil(tags.artist)
        XCTAssertNil(tags.artwork)
        let parts = try XCTUnwrap(metaBox(small))
        XCTAssertEqual(parts.udtaChildren.map { $0.type }, ["meta"])
    }

    func testItemLayouts() throws {
        let source = skeleton(moovFirst: true, use64: false, oldUdta: false)
        let result = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: full, iTunNORM: norm))
        let parts = try XCTUnwrap(metaBox(result))
        XCTAssertEqual(parts.children.map { $0.type }, ["hdlr", "ilst"])

        let hdlr = parts.children[0]
        XCTAssertEqual(hdlr.end - hdlr.start, 33)
        XCTAssertEqual(Array(result[hdlr.start + 16 ..< hdlr.start + 24]), asciiBytes("mdirappl"))

        let ilst = parts.children[1]
        let items = MP4Boxes.children(in: result, range: ilst.payloadRange)
        XCTAssertEqual(
            items.map { $0.type },
            ["\u{A9}nam", "\u{A9}ART", "\u{A9}alb", "aART", "\u{A9}gen", "\u{A9}day", "trkn", "disk", "covr",
             "----", "----", "----", "----", "----"])

        func dataBox(_ type: String) throws -> MP4Box {
            let item = try XCTUnwrap(items.first(where: { $0.type == type }))
            return try XCTUnwrap(MP4Boxes.children(in: result, range: item.payloadRange).first)
        }
        let track = try dataBox("trkn")
        XCTAssertEqual(track.end - track.payloadStart - 8, 8, "trkn carries 8 bytes")
        let disc = try dataBox("disk")
        XCTAssertEqual(disc.end - disc.payloadStart - 8, 6, "disk carries 6 bytes")
        let cover = try dataBox("covr")
        XCTAssertEqual(Array(result[cover.payloadStart ..< cover.payloadStart + 4]), [0, 0, 0, 14], "PNG data type")
        let title = try dataBox("\u{A9}nam")
        XCTAssertEqual(Array(result[title.payloadStart ..< title.payloadStart + 4]), [0, 0, 0, 1], "UTF-8 data type")
    }

    func testIdentifiersRoundTripAsPicardFreeformItems() throws {
        let source = skeleton(moovFirst: true, use64: false, oldUdta: false)
        let result = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: FixtureTags.identified))
        let parsed = try XCTUnwrap(MP4Tags.parse(result))
        XCTAssertEqual(parsed.recordingMBID, FixtureTags.identified.recordingMBID)
        XCTAssertEqual(parsed.releaseGroupMBID, FixtureTags.identified.releaseGroupMBID)
        XCTAssertEqual(parsed.isrc, FixtureTags.identified.isrc)
        let plain: [UInt8] = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: full))
        XCTAssertNil(try XCTUnwrap(MP4Tags.parse(plain)).recordingMBID, "no identifiers in the older fixtures")
    }

    func testJPEGCoverUsesDataType13() throws {
        let tags = TagSet(artwork: TagArtwork(bytes: [0xFF, 0xD8, 0xFF, 0xE0, 1, 2], mimeType: "image/jpeg"))
        let source = skeleton(moovFirst: true, use64: false, oldUdta: false)
        let result = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: tags))
        let parsed = try XCTUnwrap(MP4Tags.parse(result))
        XCTAssertEqual(parsed.artwork?.mimeType, "image/jpeg")
        XCTAssertEqual(parsed.artwork?.bytes, [0xFF, 0xD8, 0xFF, 0xE0, 1, 2])
    }

    func testRejectsFilesItCannotRewrite() throws {
        XCTAssertNil(MP4MetadataInjector.inject(into: [], tags: full))
        XCTAssertNil(MP4MetadataInjector.inject(into: box("ftyp", asciiBytes("M4A ") + [0, 0, 0, 0]), tags: full))

        let source = skeleton(moovFirst: true, use64: false, oldUdta: false)
        // Cut inside moov: the box is truncated.
        XCTAssertNil(MP4MetadataInjector.inject(into: Array(source.file[0 ..< source.moovStart + 60]), tags: full))

        // A chunk table that declares more entries than it holds.
        var broken = source.file
        let table = try XCTUnwrap(firstIndex(of: asciiBytes("stco"), in: broken))
        broken[table + 8] = 0x7F  // entry count 0x7F000002
        XCTAssertNil(MP4MetadataInjector.inject(into: broken, tags: full))
    }

    func testEmptyTagSetStillWritesAValidMeta() throws {
        let source = skeleton(moovFirst: true, use64: false, oldUdta: false)
        let result = try XCTUnwrap(MP4MetadataInjector.inject(into: source.file, tags: TagSet()))
        XCTAssertEqual(MP4Tags.parse(result), TagSet())
        assertChunksResolve(result, use64: false, "empty tags")
    }
}

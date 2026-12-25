import Foundation

/// What "Scopri" shows (slice 8.0, ADR 0051): records with a Creative Commons licence, an author, a title and one MP3 per
/// track. No podcasts, no radio shows, no huge collections. Pure.
public enum DiscoverRules {
    /// Every file of the item, generated ones included: a cheap sign of a huge collection before its tracks are known.
    public static let maximumItemBytes: Int64 = 1_000_000_000
    static let maximumTracks: Int = 40
    /// What "Aggiungi alla libreria" may download.
    static let maximumRecordBytes: Int64 = 400_000_000
    /// A longer file is a mix or a broadcast, and the first sound waits for the whole of it.
    static let maximumTrackSeconds: Double = 30 * 60
    public static let maximumTrackBytes: Int64 = 80_000_000
    /// A larger picture is never chosen, and the app stops a download that passes it.
    public static let maximumCoverBytes: Int64 = 6_000_000
    static let coverBytes: ClosedRange<Int64> = 5_000...maximumCoverBytes
    static let maximumIDLength: Int = 200

    private static let notRecordSubjects: Set<String> = [
        "radio", "radio show", "radio shows", "radioshow", "radio program", "broadcast", "broadcasting", "audiobook",
        "audiobooks", "audio book", "interview", "interviews", "lecture", "talk show", "prank", "prank calls",
    ]
    /// In a title or a subject.
    private static let notRecordPhrases: [String] = [
        "podcast", "podcasts", "bloccast", "radio show", "radioshow", "dj mix", "dj set", "djset", "mixtape", "megamix",
        "audiobook",
    ]

    // MARK: - A record on a shelf

    public static func summary(of entry: DiscoverEntry) -> Result<DiscoverSummary, DiscoverRejection> {
        guard isValidID(entry.id) else { return .failure(.badID) }
        guard let license: CreativeCommonsLicense = CreativeCommonsLicense(url: entry.licenseURL ?? "") else {
            return .failure(.noLicense)
        }
        if let bytes: Int64 = entry.totalBytes, bytes > maximumItemBytes { return .failure(.tooLarge) }
        let title: String = entry.title ?? ""
        guard DiscoverNames.hasLetterOrDigit(title) else { return .failure(.noTitle) }
        if isNotARecord(title: title, subjects: entry.subjects) { return .failure(.notARecord) }
        let names: (title: String, artist: String?) = DiscoverNames.record(
            title: title, creators: entry.creators, id: entry.id)
        guard let artist: String = names.artist else { return .failure(.noArtist) }
        return .success(DiscoverSummary(
            id: entry.id, title: names.title, artist: artist, label: label(entry.collections), year: year(entry.date),
            license: license))
    }

    /// The characters the site allows: the ID goes into addresses and folder names.
    public static func isValidID(_ id: String) -> Bool {
        guard let first: Character = id.first, first.isASCII, first.isLetter || first.isNumber,
              id.count <= maximumIDLength else { return false }
        return id.allSatisfy { (character: Character) -> Bool in
            character.isASCII && (character.isLetter || character.isNumber || "._-".contains(character))
        }
    }

    static func isNotARecord(title: String, subjects: [String]) -> Bool {
        // Some items keep every subject in one string.
        let folded: [String] = subjects.flatMap { (subject: String) -> [String] in
            subject.split(whereSeparator: { (character: Character) -> Bool in character == "," || character == ";" })
                .map { (piece: Substring) -> String in NameFold.fold(String(piece)) }
        }
        if folded.contains(where: { (subject: String) -> Bool in notRecordSubjects.contains(subject) }) { return true }
        let titleWords: [String] = NameFold.tokens(title)
        for text: String in folded + [titleWords.joined(separator: " ")] {
            let padded: String = " " + text + " "
            if notRecordPhrases.contains(where: { (phrase: String) -> Bool in padded.contains(" " + phrase + " ") }) {
                return true
            }
        }
        // "Episode 5", "Transmission No. 212": a series, not "Episodes" or "Transmission".
        for (index, word): (Int, String) in titleWords.enumerated()
        where ["episode", "transmission", "emission", "emissao", "puntata"].contains(word) {
            var next: ArraySlice<String> = titleWords[(index + 1)...]
            if let first: String = next.first, first == "no" || first == "n" { next = next.dropFirst() }
            if let number: String = next.first, Int(number) != nil { return true }
        }
        return false
    }

    /// The label's own collection. "fav-…" are the lists of people who use the site: never read.
    static func label(_ collections: [String]) -> String? {
        let general: Set<String> = ["netlabels", "audio", "opensource_audio", "community", "audio_music", "music"]
        return collections.first { (name: String) -> Bool in
            !general.contains(name.lowercased()) && !name.lowercased().hasPrefix("fav-")
        }
    }

    static func year(_ date: String?) -> Int? {
        guard let year: Int = Int((date ?? "").prefix(4)), (1900...2100).contains(year) else { return nil }
        return year
    }

    // MARK: - A record with its tracks

    public static func record(
        of entry: DiscoverEntry, files: [DiscoverSourceFile]
    ) -> Result<DiscoverRecord, DiscoverRejection> {
        // The tracks tell the size better than the whole item does.
        var measured: DiscoverEntry = entry
        measured.totalBytes = nil
        let summary: DiscoverSummary
        switch self.summary(of: measured) {
        case .success(let value): summary = value
        case .failure(let reason): return .failure(reason)
        }
        let chosen: [DiscoverSourceFile] = onePerTrack(files)
        guard !chosen.isEmpty else { return .failure(.noMP3) }
        guard chosen.count <= maximumTracks else { return .failure(.tooLarge) }

        var tracks: [DiscoverTrack] = []
        var unnamed: Int = 0
        let ordered: [DiscoverSourceFile] = withoutNumbersInTitles(inOrder(chosen))
        for file: DiscoverSourceFile in ordered {
            let bytes: Int64 = file.bytes ?? 0
            let seconds: Double? = self.seconds(file.length)
            guard bytes > 0, bytes <= maximumTrackBytes, (seconds ?? 0) <= maximumTrackSeconds else {
                return .failure(bytes > 0 ? .tooLarge : .noMP3)
            }
            let artist: String = named(file.artist) ?? summary.artist
            // The site adds "_vbr" to the names of its copies: the author's file has the real one.
            let title: String? = named(file.title)
                ?? DiscoverNames.trackTitle(fileName: file.madeFrom ?? file.name, artist: artist)
            if title == nil { unnamed += 1 }
            tracks.append(DiscoverTrack(
                fileName: file.name, title: title ?? "\(summary.title) \(tracks.count + 1)", artist: artist,
                number: tracks.count + 1, seconds: seconds, bytes: bytes))
        }
        guard unnamed * 2 <= tracks.count else { return .failure(.untitledTracks) }
        let record: DiscoverRecord = DiscoverRecord(summary: summary, tracks: tracks, coverFileName: cover(files))
        guard record.totalBytes <= maximumRecordBytes else { return .failure(.tooLarge) }
        return .success(record)
    }

    /// "01 - Alba", "02 - Sera" in the tags of tracks 1 and 2: the number goes when most of the record is written so. One
    /// title alone ("7 Days", track 7) keeps it.
    private static func withoutNumbersInTitles(_ files: [DiscoverSourceFile]) -> [DiscoverSourceFile] {
        var result: [DiscoverSourceFile] = files
        var changed: Int = 0
        for (index, file): (Int, DiscoverSourceFile) in files.enumerated() {
            guard let title: String = named(file.title), let number: Int = trackNumber(title),
                  number == trackNumber(file.track) || number == index + 1 else { continue }
            let rest: String = DiscoverNames.withoutLeadingNumber(title)
            guard rest != title else { continue }
            result[index].title = rest
            changed += 1
        }
        return changed >= 2 && changed * 2 > files.count ? result : files
    }

    private static func named(_ text: String?) -> String? {
        let cleaned: String = DiscoverNames.clean(text ?? "")
        return cleaned.isEmpty ? nil : cleaned
    }

    /// "264.71", "04:29" or "1:02:03" in seconds.
    static func seconds(_ length: String?) -> Double? {
        let parts: [Substring] = (length ?? "").split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total: Double = 0
        for part: Substring in parts {
            guard let value: Double = Double(part), value.isFinite, value >= 0 else { return nil }
            total = total * 60 + value
        }
        return total > 0 ? total : nil
    }

    // MARK: - One file per track

    /// The author's MP3s, and the ones the site made from the lossless files of the tracks that have none. When the same
    /// track is there twice (two bit rates), the bigger file.
    static func onePerTrack(_ files: [DiscoverSourceFile]) -> [DiscoverSourceFile] {
        let playable: [DiscoverSourceFile] = withDataOfTheirSource(files).filter(isGoodMP3)
        let mp3Names: Set<String> = Set(files.filter { (file: DiscoverSourceFile) -> Bool in
            file.isOriginal && isMP3Name(file.name)
        }.map { (file: DiscoverSourceFile) -> String in file.name })
        let originals: [DiscoverSourceFile] = withoutDoubles(playable.filter { (file: DiscoverSourceFile) -> Bool in
            file.isOriginal
        })
        let made: [DiscoverSourceFile] = withoutDoubles(playable.filter { (file: DiscoverSourceFile) -> Bool in
            guard !file.isOriginal, let source: String = file.madeFrom else { return false }
            return !mp3Names.contains(source)
        })
        let missing: [DiscoverSourceFile] = made.filter { (file: DiscoverSourceFile) -> Bool in
            !originals.contains { (other: DiscoverSourceFile) -> Bool in isSameTrack(file, other) }
        }
        // One file that holds the whole record (a continuous mix) beside the record: the tracks.
        if originals.count == 1, isWhole(originals[0], of: made) { return made }
        if missing.count == 1, isWhole(missing[0], of: originals) { return originals }
        return originals + missing
    }

    /// The site's copies often lack the tags, and the length of the "_vbr" ones is a guess: the author's file knows better.
    private static func withDataOfTheirSource(_ files: [DiscoverSourceFile]) -> [DiscoverSourceFile] {
        var sources: [String: DiscoverSourceFile] = [:]
        for file: DiscoverSourceFile in files where file.isOriginal { sources[file.name] = file }
        return files.map { (file: DiscoverSourceFile) -> DiscoverSourceFile in
            guard !file.isOriginal, let source: DiscoverSourceFile = sources[file.madeFrom ?? ""] else { return file }
            var filled: DiscoverSourceFile = file
            if seconds(source.length) != nil { filled.length = source.length }
            filled.title = named(file.title) ?? source.title
            filled.artist = named(file.artist) ?? source.artist
            filled.track = named(file.track) ?? source.track
            return filled
        }
    }

    /// As long as all the others together, within 15%.
    private static func isWhole(_ file: DiscoverSourceFile, of others: [DiscoverSourceFile]) -> Bool {
        let lengths: [Double] = others.compactMap { (other: DiscoverSourceFile) -> Double? in seconds(other.length) }
        guard others.count >= 2, lengths.count == others.count, let length: Double = seconds(file.length) else {
            return false
        }
        let total: Double = lengths.reduce(0, +)
        return abs(length - total) <= total * 0.15
    }

    private static func isMP3Name(_ name: String) -> Bool {
        return name.lowercased().hasSuffix(".mp3")
    }

    /// "VBR MP3", "MP3" or a constant rate from 128 up; "64Kbps MP3" is the site's preview.
    private static func isGoodMP3(_ file: DiscoverSourceFile) -> Bool {
        guard isMP3Name(file.name) else { return false }
        let format: String = file.format.lowercased()
        guard format.hasSuffix("mp3") else { return false }
        guard let range: Range<String.Index> = format.range(of: "kbps") else {
            return format == "mp3" || format == "vbr mp3"
        }
        guard let rate: Int = Int(format[..<range.lowerBound].filter { (character: Character) -> Bool in
            character.isASCII && character.isNumber
        }) else { return false }
        return rate >= 128
    }

    private static func withoutDoubles(_ files: [DiscoverSourceFile]) -> [DiscoverSourceFile] {
        var kept: [DiscoverSourceFile] = []
        for file: DiscoverSourceFile in files {
            if let index: Int = kept.firstIndex(where: { (other: DiscoverSourceFile) -> Bool in isSameTrack(file, other) }) {
                if (file.bytes ?? 0) > (kept[index].bytes ?? 0) { kept[index] = file }
            } else {
                kept.append(file)
            }
        }
        return kept
    }

    /// Same length, and the same title or, when a tag is missing, the same file name.
    private static func isSameTrack(_ a: DiscoverSourceFile, _ b: DiscoverSourceFile) -> Bool {
        if !a.isOriginal, !b.isOriginal, let source: String = a.madeFrom, source == b.madeFrom { return true }
        if let one: Int = trackNumber(a.track), let other: Int = trackNumber(b.track), one != other { return false }
        guard let one: Double = seconds(a.length), let other: Double = seconds(b.length), abs(one - other) <= 2 else {
            return false
        }
        let first: String = NameFold.fold(a.title ?? "")
        let second: String = NameFold.fold(b.title ?? "")
        if !first.isEmpty, !second.isEmpty { return first == second }
        let place: (folder: String, base: String) = split(a.madeFrom ?? a.name)
        let otherPlace: (folder: String, base: String) = split(b.madeFrom ?? b.name)
        // "01" in two folders may be the first track of two discs.
        return place.base == otherPlace.base
            && (place.folder == otherPlace.folder || DiscoverNames.hasLetter(place.base))
    }

    /// "CD1/01 Alba.mp3" is "CD1" and "01 alba".
    private static func split(_ path: String) -> (folder: String, base: String) {
        let parts: [Substring] = path.split(separator: "/")
        var base: Substring = parts.last ?? ""
        if let dot: Substring.Index = base.lastIndex(of: ".") { base = base[..<dot] }
        return (parts.dropLast().joined(separator: "/"), base.lowercased())
    }

    // MARK: - Order

    /// "1", "01" or "1/4".
    static func trackNumber(_ text: String?) -> Int? {
        let trimmed: Substring = (text ?? "").drop { (character: Character) -> Bool in character.isWhitespace }
        let digits: Substring = trimmed.prefix { (character: Character) -> Bool in character.isASCII && character.isNumber }
        guard digits.count <= 4, let number: Int = Int(digits), number > 0 else { return nil }
        return number
    }

    /// Folder by folder ("CD1", "CD2"). Inside a folder the track numbers, when every file has its own; else the names.
    static func inOrder(_ files: [DiscoverSourceFile]) -> [DiscoverSourceFile] {
        let folders: [String: [DiscoverSourceFile]] = Dictionary(grouping: files) { (file: DiscoverSourceFile) -> String in
            file.name.split(separator: "/").dropLast().joined(separator: "/")
        }
        var result: [DiscoverSourceFile] = []
        for folder: String in folders.keys.sorted(by: comesBefore) {
            let inside: [DiscoverSourceFile] = folders[folder] ?? []
            let numbers: [Int] = inside.compactMap { (file: DiscoverSourceFile) -> Int? in trackNumber(file.track) }
            if numbers.count == inside.count, Set(numbers).count == numbers.count {
                result += inside.sorted { (a: DiscoverSourceFile, b: DiscoverSourceFile) -> Bool in
                    (trackNumber(a.track) ?? 0) < (trackNumber(b.track) ?? 0)
                }
            } else {
                result += inside.sorted { (a: DiscoverSourceFile, b: DiscoverSourceFile) -> Bool in
                    comesBefore(a.name, b.name)
                }
            }
        }
        return result
    }

    /// "2 b" before "10 a".
    private static func comesBefore(_ a: String, _ b: String) -> Bool {
        let order: ComparisonResult = a.compare(b, options: [.caseInsensitive, .numeric])
        return order == .orderedSame ? a < b : order == .orderedAscending
    }

    // MARK: - Cover

    /// The author's picture that looks most like the front, by the words of its name. The site's own tile is the last
    /// resort.
    static func cover(_ files: [DiscoverSourceFile]) -> String? {
        typealias Picture = (name: String, rank: Int)
        let pictures: [Picture] = files.compactMap { (file: DiscoverSourceFile) -> Picture? in
            let name: String = file.name.lowercased()
            guard file.isOriginal, [".jpg", ".jpeg", ".png"].contains(where: { (suffix: String) -> Bool in
                name.hasSuffix(suffix)
            }), let bytes: Int64 = file.bytes, coverBytes.contains(bytes) else { return nil }
            return (file.name, coverRank(file.name, bytes: bytes))
        }
        return pictures.min { (a: Picture, b: Picture) -> Bool in
            a.rank == b.rank ? comesBefore(a.name, b.name) : a.rank < b.rank
        }?.name
    }

    private static let smallPictures: Set<String> = [
        "thumb", "thumbnail", "icon", "logo", "banner", "spectrogram", "avatar",
    ]
    private static let frontWords: Set<String> = ["front", "frontcover", "coverfront", "cdfront"]
    private static let backWords: Set<String> = [
        "back", "backcover", "coverback", "cdback", "rear", "inlay", "inside", "tray", "booklet", "poster", "flyer",
    ]
    private static let coverWords: Set<String> = ["cover", "folder", "artwork", "albumart", "copertina", "portada", "capa"]
    /// A picture without a telling name and smaller than this is more often a badge than a cover.
    private static let badgeBytes: Int64 = 40_000

    /// Whole words: "feedback_front" is a front.
    private static func coverRank(_ path: String, bytes: Int64) -> Int {
        var name: Substring = path.split(separator: "/").last ?? ""
        if name.hasPrefix("__ia_thumb") { return 5 }
        if let dot: Substring.Index = name.lastIndex(of: ".") { name = name[..<dot] }
        let words: Set<String> = Set(DiscoverNames.pieces(String(name)))
        if !words.isDisjoint(with: smallPictures) { return 4 }
        if !words.isDisjoint(with: frontWords) { return 0 }
        if !words.isDisjoint(with: backWords) { return 4 }
        if !words.isDisjoint(with: coverWords) { return 1 }
        return bytes < badgeBytes ? 3 : 2
    }
}

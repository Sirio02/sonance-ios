// Pure rules of the import pipeline (ADR 0030, slice 4.2): what a path is, how a partial dedup key is written, and
// which tracks of a batch form a compilation. No Foundation: the file system and the hashing are Apple-side.

/// Where a batch of files came from (ADR 0030 #1). `rawValue` is the text stored in `import_batch.source_kind`.
public enum ImportSourceKind: String, Sendable, Equatable, CaseIterable {
    /// A folder picked by the user, scanned recursively.
    case folder
    /// Files picked one by one.
    case files
    /// A file opened from another app ("Apri con", Share).
    case openedURL = "opened"
    /// `Documents/` filled by iTunes File Sharing or Files.
    case documentsInbox = "inbox"
    /// A record of "Scopri" the user keeps, downloaded whole (ADR 0053).
    case discover
}

/// What a relative path is for the import.
public enum ImportCandidateKind: Sendable, Equatable {
    /// An audio file the engine decodes; the associated value is the lowercased extension.
    case audio(String)
    /// Not a file the user meant: hidden, AppleDouble, system junk, the app's own folders, covers and playlists.
    /// Never shown anywhere.
    case skip
    /// Looks like a file the user meant but is not a supported audio format: goes to the Inbox ("formato non
    /// supportato").
    case unsupported
}

public enum ImportCandidate {
    /// Extensions the engine decodes (ADR 0030 #2). ALAC lives in `m4a`, so it has no extension of its own.
    public static let audioExtensions: Set<String> = ["m4a", "mp3", "flac", "wav", "aif", "aiff", "caf"]

    /// Side files of an album folder that are never audio and never an Inbox entry: covers, playlists, rip logs.
    /// `txt` is deliberately not here: a text file the user dropped is reported as unsupported. `tsv` is the
    /// real-name corpus the user may leave in `Documents/` for the Diagnostics measurement (slice 4.5): it is skipped
    /// silently and never deleted.
    public static let companionExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp", "heic", "bmp", "tif", "tiff",
        "m3u", "m3u8", "pls", "cue", "log", "nfo", "sfv", "md5", "ini", "db", "url", "lnk", "tsv",
    ]

    /// Names (any path component, lowercased) that are file-system or sharing junk.
    public static let ignoredNames: Set<String> = [
        "thumbs.db", "desktop.ini", "__macosx", "$recycle.bin", "system volume information", "@eadir",
    ]

    /// The app's own top-level folders inside `Documents` (ADR 0030 #2).
    public static let documentsSystemFolders: [String] = ["Logs", "Diagnostics", "Inbox"]

    /// Top-level folders of `Documents` whose name merely starts with one of these (case-insensitively) are the
    /// app's own too: a backup copied there by cable ("Sonance backup 2026-12-11 14.30") is never imported as new
    /// tracks (ADR 0033 #5).
    public static let documentsSystemFolderPrefixes: [String] = [BackupNaming.folderPrefix]

    /// True when a top-level folder `name` is excluded: equal to one of `folders` or starting with one of `prefixes`,
    /// ignoring case.
    public static func isExcludedTopLevelFolder(_ name: String, folders: [String], prefixes: [String]) -> Bool {
        let key: String = name.lowercased()
        for excluded: String in folders where excluded.lowercased() == key {
            return true
        }
        for prefix: String in prefixes where !prefix.isEmpty && key.hasPrefix(prefix.lowercased()) {
            return true
        }
        return false
    }

    /// Classifies a path relative to the scanned root, "/" separated. Case-insensitive extensions.
    /// - Any component starting with "." (hidden, `._*` AppleDouble, `.DS_Store`, `..`) or named like system
    ///   junk gives `.skip`.
    /// - A first component equal (case-insensitively) to one of `excludedTopLevelFolders`, or starting with one of
    ///   `excludedTopLevelFolderPrefixes`, gives `.skip`, but only when it really is a folder (the path has a
    ///   second component).
    /// Never traps, whatever the input.
    public static func classify(
        relativePath: String,
        excludedTopLevelFolders: [String] = [],
        excludedTopLevelFolderPrefixes: [String] = []
    ) -> ImportCandidateKind {
        let parts: [Substring] = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        guard let last: Substring = parts.last else { return .skip }
        for part: Substring in parts {
            if part.hasPrefix(".") { return .skip }
            if ignoredNames.contains(part.lowercased()) { return .skip }
        }
        // A backup folder ("Sonance backup ...") at any depth, in any source: its audio is already in the library or
        // in the backup, never new music (ADR 0033 #5). Only folders count, not the file name itself.
        for folder: Substring in parts.dropLast() where BackupNaming.isBackupFolderName(String(folder)) {
            return .skip
        }
        if parts.count >= 2, let first: Substring = parts.first {
            if isExcludedTopLevelFolder(
                String(first), folders: excludedTopLevelFolders, prefixes: excludedTopLevelFolderPrefixes)
            {
                return .skip
            }
        }
        guard let ext: String = fileExtension(of: String(last)) else { return .unsupported }
        if audioExtensions.contains(ext) { return .audio(ext) }
        if companionExtensions.contains(ext) { return .skip }
        return .unsupported
    }

    /// Lowercased text after the last ".", nil when the name has none (or is only a leading dot, or ends with ".").
    public static func fileExtension(of fileName: String) -> String? {
        guard let dot: String.Index = fileName.lastIndex(of: ".") else { return nil }
        if dot == fileName.startIndex { return nil }
        let after: String.Index = fileName.index(after: dot)
        if after == fileName.endIndex { return nil }
        return fileName[after...].lowercased()
    }
}

/// Helpers over "/" separated relative paths.
public enum ImportPath {
    /// The last component ("" for an empty path).
    public static func fileName(of relativePath: String) -> String {
        let parts: [Substring] = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        return parts.last.map { (part: Substring) -> String in String(part) } ?? ""
    }

    /// Everything before the last component, "" for a file at the top level.
    public static func folder(of relativePath: String) -> String {
        let parts: [Substring] = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        if parts.count < 2 { return "" }
        return parts.dropLast().joined(separator: "/")
    }

    /// True when the components of an absolute path contain "Documents" directly followed by "Inbox" (any case) and
    /// something below it: the folder iOS copies files into when an app is opened with a document that is not
    /// opened in place. Such a copy is the app's to delete after the import.
    public static func isInSystemInbox(pathComponents: [String]) -> Bool {
        if pathComponents.count < 3 { return false }
        for index in 0..<(pathComponents.count - 2) {
            if pathComponents[index].lowercased() == "documents" && pathComponents[index + 1].lowercased() == "inbox" {
                return true
            }
        }
        return false
    }
}

/// Lowercase hexadecimal text of bytes.
public enum Hex {
    private static let digits: [Character] = Array("0123456789abcdef")

    public static func encode(_ bytes: [UInt8]) -> String {
        var text: String = ""
        text.reserveCapacity(bytes.count * 2)
        for byte: UInt8 in bytes {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0x0F)])
        }
        return text
    }

    /// True for a non-empty string of `0-9a-f` only.
    public static func isLowercaseHex(_ text: String) -> Bool {
        if text.isEmpty { return false }
        for scalar: Unicode.Scalar in text.unicodeScalars {
            let value: UInt32 = scalar.value
            let isDigit: Bool = value >= 0x30 && value <= 0x39
            let isLetter: Bool = value >= 0x61 && value <= 0x66
            if !isDigit && !isLetter { return false }
        }
        return true
    }
}

/// The cheap first-pass dedup key (ADR 0030 #4, SPEC 9.1): file size plus the SHA-256 of the first and last MiB.
/// The hashing itself is Apple-side; this type fixes what is hashed and how the key is written in the database.
public struct PartialKey: Sendable, Equatable, Hashable {
    /// Bytes read from each end of the file.
    public static let sampleBytes: Int64 = 1_048_576
    /// Characters of a SHA-256 digest in hex.
    public static let digestHexLength: Int = 64

    public let size: Int64
    /// Lowercase hex, 64 characters.
    public let digestHex: String

    /// Nil for a negative size or a digest that is not 64 lowercase hex characters.
    public init?(size: Int64, digestHex: String) {
        if size < 0 { return nil }
        if digestHex.utf8.count != PartialKey.digestHexLength || !Hex.isLowercaseHex(digestHex) { return nil }
        self.size = size
        self.digestHex = digestHex
    }

    /// The database text: "<size>:<digest>".
    public var canonical: String { return "\(size):\(digestHex)" }

    /// Parses `canonical`. Nil for anything that is not exactly that form (no sign, no leading zeros).
    public init?(canonical: String) {
        guard let colon: String.Index = canonical.firstIndex(of: ":") else { return nil }
        let sizeText: String = String(canonical[canonical.startIndex..<colon])
        let digestText: String = String(canonical[canonical.index(after: colon)...])
        guard let parsed: Int64 = Int64(sizeText), String(parsed) == sizeText else { return nil }
        self.init(size: parsed, digestHex: digestText)
    }

    /// The byte ranges that are hashed, in order: the first and the last `sampleBytes`, or the whole file once when
    /// it is not longer than two samples. Empty for an empty file.
    public static func sampleRanges(forSize size: Int64) -> [Range<Int64>] {
        if size <= 0 { return [] }
        if size <= 2 * sampleBytes { return [0..<size] }
        return [0..<sampleBytes, (size - sampleBytes)..<size]
    }
}

/// One track of a batch, as the compilation rule sees it.
public struct CompilationCandidate: Sendable, Equatable {
    /// Caller's identifier (a track id).
    public var id: Int64
    /// The folder the file came from; "" when unknown (picked files, top level): such a track is never grouped.
    public var folderKey: String
    /// `SearchKey` of the album title; "" for a track without an album.
    public var albumTitleKey: String
    /// True when the file carries an album-artist tag.
    public var albumArtistTagPresent: Bool
    /// `SearchKey` of the first primary artist; "" when none.
    public var primaryArtistKey: String

    public init(
        id: Int64,
        folderKey: String,
        albumTitleKey: String,
        albumArtistTagPresent: Bool,
        primaryArtistKey: String
    ) {
        self.id = id
        self.folderKey = folderKey
        self.albumTitleKey = albumTitleKey
        self.albumArtistTagPresent = albumArtistTagPresent
        self.primaryArtistKey = primaryArtistKey
    }
}

/// Tracks that form one compilation.
public struct CompilationGroup: Sendable, Equatable {
    public let folderKey: String
    public let albumTitleKey: String
    /// In the order of the input.
    public let trackIDs: [Int64]
}

/// The compilation rule (ADR 0030 #6): same folder, same album title, no album-artist tag and at least two distinct
/// primary artists. The album artist of such a group is "Various Artists".
public enum CompilationRule {
    public static let albumArtistName: String = "Various Artists"
    public static let minimumDistinctArtists: Int = 2

    private struct GroupKey: Hashable {
        let folderKey: String
        let albumTitleKey: String
    }

    private struct Accumulator {
        var ids: [Int64] = []
        var artists: Set<String> = []
    }

    /// The compilations among `tracks`, sorted by folder then title (deterministic).
    public static func groups(in tracks: [CompilationCandidate]) -> [CompilationGroup] {
        var byKey: [GroupKey: Accumulator] = [:]
        for track: CompilationCandidate in tracks {
            if track.folderKey.isEmpty || track.albumTitleKey.isEmpty || track.albumArtistTagPresent { continue }
            let key: GroupKey = GroupKey(folderKey: track.folderKey, albumTitleKey: track.albumTitleKey)
            var entry: Accumulator = byKey[key] ?? Accumulator()
            entry.ids.append(track.id)
            if !track.primaryArtistKey.isEmpty { entry.artists.insert(track.primaryArtistKey) }
            byKey[key] = entry
        }
        var result: [CompilationGroup] = []
        for (key, entry) in byKey where entry.artists.count >= minimumDistinctArtists {
            result.append(CompilationGroup(folderKey: key.folderKey, albumTitleKey: key.albumTitleKey, trackIDs: entry.ids))
        }
        result.sort { (left: CompilationGroup, right: CompilationGroup) -> Bool in
            if left.folderKey != right.folderKey { return left.folderKey < right.folderKey }
            return left.albumTitleKey < right.albumTitleKey
        }
        return result
    }

    /// Ids of every track that belongs to a compilation.
    public static func compilationTrackIDs(in tracks: [CompilationCandidate]) -> Set<Int64> {
        var ids: Set<Int64> = []
        for group: CompilationGroup in groups(in: tracks) {
            for id: Int64 in group.trackIDs { ids.insert(id) }
        }
        return ids
    }
}

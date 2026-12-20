/// Plain texts about an audio file, the same in every language except the decimal separator: the track's info sheet and
/// the name a shared file travels with (slice 5.5).
public enum TrackFileText {
    /// "AAC", "ALAC", "MP3"... from the stored codec (the four-character format id, lowercase), else from the file
    /// extension. Nil when both are empty.
    public static func format(codec: String?, fileExtension: String) -> String? {
        let name: String = codec ?? ""
        switch name {
        case "": return fileExtension.isEmpty ? nil : fileExtension.uppercased()
        case "aac", "aacp", "aach", "aacl", "aace": return "AAC"
        case "lpcm": return fileExtension.isEmpty ? "PCM" : "PCM (\(fileExtension.uppercased()))"
        default: return name.uppercased()
        }
    }

    /// 44100 -> "44,1 kHz", 48000 -> "48 kHz", 22050 -> "22,05 kHz". Nil for a rate that cannot be one.
    public static func sampleRate(_ hertz: Int, decimalSeparator: String) -> String? {
        guard hertz > 0 else { return nil }
        let whole: Int = hertz / 1000
        var rest: String = String(hertz % 1000)
        rest = String(repeating: "0", count: 3 - rest.count) + rest
        while rest.hasSuffix("0") { rest.removeLast() }
        return rest.isEmpty ? "\(whole) kHz" : "\(whole)\(decimalSeparator)\(rest) kHz"
    }

    /// Longest name in UTF-8 bytes: file systems stop at 255, and the other end may add a suffix.
    static let nameLimit: Int = 200

    /// "Artist - Title" without the characters a file name cannot hold, cut on a whole character. Never empty and never
    /// hidden (no leading dot).
    public static func sharedName(artist: String?, title: String) -> String {
        let parts: [String] = [artist ?? "", title].map(clean).filter { (part: String) -> Bool in !part.isEmpty }
        var result: String = ""
        for character: Character in parts.joined(separator: " - ") {
            if result.utf8.count + String(character).utf8.count > nameLimit { break }
            result.append(character)
        }
        while result.hasSuffix(" ") { result.removeLast() }
        return result.isEmpty ? "Sonance" : result
    }

    private static func clean(_ text: String) -> String {
        var result: String = ""
        for scalar: Unicode.Scalar in text.unicodeScalars {
            let isControl: Bool = scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
            if isControl { continue }
            result.unicodeScalars.append("/\\:*?\"<>|".unicodeScalars.contains(scalar) ? "_" : scalar)
        }
        while let first: Character = result.first, first == "." || first == " " { result.removeFirst() }
        while result.hasSuffix(" ") { result.removeLast() }
        return result
    }
}

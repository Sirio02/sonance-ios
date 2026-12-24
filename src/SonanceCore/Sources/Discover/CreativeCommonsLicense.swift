/// The Creative Commons licence of a record, read from its `licenseurl` (slice 8.0, ADR 0051). Only an address on
/// creativecommons.org that allows copying for non-commercial use counts: anything else is no licence at all.
public struct CreativeCommonsLicense: Sendable, Equatable, Codable {
    /// As in the address: "by-nc-nd", "sampling+", "zero", "mark", "publicdomain".
    public let code: String
    /// "3.0"; nil only for the old public domain dedication, which has none.
    public let version: String?
    /// "de", "us"; nil for the international text.
    public let jurisdiction: String?

    private static let conditions: Set<String> = ["by", "nc", "nd", "sa"]
    /// Both let anyone copy and play the whole work without profit; plain "sampling" does not.
    private static let samplingCodes: Set<String> = ["sampling+", "nc-sampling+"]

    public init?(url: String) {
        var text: String = url.lowercased().filter { (character: Character) -> Bool in !character.isWhitespace }
        for scheme: String in ["https://", "http://"] where text.hasPrefix(scheme) {
            text.removeFirst(scheme.count)
            break
        }
        if text.hasPrefix("www.") { text.removeFirst(4) }
        if let end: String.Index = text.firstIndex(where: { (character: Character) -> Bool in
            character == "?" || character == "#"
        }) {
            text = String(text[..<end])
        }
        let parts: [String] = text.split(separator: "/").map { (part: Substring) -> String in String(part) }
        guard parts.count >= 3, parts[0] == "creativecommons.org" else { return nil }
        let code: String = parts[2]
        let version: String? = parts.count > 3 && CreativeCommonsLicense.isVersion(parts[3]) ? parts[3] : nil
        switch parts[1] {
        case "publicdomain":
            guard code == "zero" || code == "mark", version != nil else { return nil }
        case "licenses":
            if code != "publicdomain" {
                guard let version: String = version, CreativeCommonsLicense.isKnown(code, version: version) else {
                    return nil
                }
            }
        default:
            return nil
        }
        self.code = code
        self.version = version
        var place: String? = nil
        if version != nil, parts.count > 4, parts[4].count <= 8, parts[4] != "deed", parts[4] != "legalcode",
           parts[4].allSatisfy({ (character: Character) -> Bool in character.isASCII && character.isLetter }) {
            place = parts[4]
        }
        self.jurisdiction = place
    }

    /// The address of the licence text, always https.
    public var url: String {
        var path: String = "https://creativecommons.org/"
        path += code == "zero" || code == "mark" ? "publicdomain/" : "licenses/"
        path += code + "/"
        if let version: String = version { path += version + "/" }
        if let jurisdiction: String = jurisdiction { path += jurisdiction + "/" }
        return path
    }

    /// "CC BY-NC-ND 3.0 DE", "CC0 1.0", "Public Domain Mark 1.0": proper names, the same in every language.
    public var name: String {
        switch code {
        case "zero": return "CC0 " + (version ?? "")
        case "mark": return "Public Domain Mark " + (version ?? "")
        case "publicdomain": return "Public Domain"
        default:
            var pieces: [String] = ["CC", displayCode]
            if let version: String = version { pieces.append(version) }
            if let jurisdiction: String = jurisdiction { pieces.append(jurisdiction.uppercased()) }
            return pieces.joined(separator: " ")
        }
    }

    /// Version 1.0 wrote "by-nd-nc": shown in today's order.
    private var displayCode: String {
        if CreativeCommonsLicense.samplingCodes.contains(code) {
            return code == "sampling+" ? "Sampling+" : "NC-Sampling+"
        }
        let parts: [Substring] = code.split(separator: "-")
        let ordered: [String] = ["by", "nc", "nd", "sa"].filter { (each: String) -> Bool in
            parts.contains { (part: Substring) -> Bool in part == each }
        }
        return ordered.joined(separator: "-").uppercased()
    }

    private static func isKnown(_ code: String, version: String) -> Bool {
        if samplingCodes.contains(code) { return true }
        let parts: [Substring] = code.split(separator: "-", omittingEmptySubsequences: false)
        let set: Set<String> = Set(parts.map { (part: Substring) -> String in String(part) })
        guard set.count == parts.count, set.isSubset(of: conditions) else { return false }
        // "No derivatives" and "share alike" exclude each other; only version 1.0 could leave the author out.
        if set.contains("nd") && set.contains("sa") { return false }
        return set.contains("by") || version == "1.0"
    }

    private static func isVersion(_ text: String) -> Bool {
        let parts: [Substring] = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { (part: Substring) -> Bool in
            part.count == 1 && part.allSatisfy { (character: Character) -> Bool in character.isASCII && character.isNumber }
        }
    }
}

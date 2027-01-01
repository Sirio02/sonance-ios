/// The HTML entities people leave in the titles of the catalogue ("Mu&ntilde;oz", "&#233;"): slice 8.0.
enum HTMLEntities {
    /// U+00A0 to U+00FF, in order.
    static let latin: [String] = """
        nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro
        para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil
        Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave
        Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml
        igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute
        thorn yuml
        """.split(whereSeparator: { (character: Character) -> Bool in character.isWhitespace })
        .map { (name: Substring) -> String in String(name) }

    private static let named: [String: Character] = {
        var table: [String: Character] = [
            "amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "ndash": "\u{2013}", "mdash": "\u{2014}",
            "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}", "hellip": "\u{2026}",
            "bull": "\u{2022}",
        ]
        for (index, name): (Int, String) in latin.enumerated() {
            if let scalar: Unicode.Scalar = Unicode.Scalar(UInt32(0xA0 + index)) { table[name] = Character(scalar) }
        }
        return table
    }()
    private static let longestName: Int = 8

    /// One pass; an "&" that starts no entity stays.
    static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result: String = ""
        var rest: Substring = text[...]
        while let start: Substring.Index = rest.firstIndex(of: "&") {
            result += rest[..<start]
            let after: Substring = rest[rest.index(after: start)...]
            let name: Substring = after.prefix(longestName).prefix { (character: Character) -> Bool in character != ";" }
            let tail: Substring = after.dropFirst(name.count)
            if tail.first == ";", let character: Character = self.character(name) {
                result.append(character)
                rest = tail.dropFirst()
            } else {
                result.append("&")
                rest = after
            }
        }
        return result + rest
    }

    private static func character(_ name: Substring) -> Character? {
        guard name.first == "#" else { return named[String(name)] }
        let digits: Substring = name.dropFirst()
        let isHex: Bool = digits.first == "x" || digits.first == "X"
        guard let value: UInt32 = isHex ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits),
              let scalar: Unicode.Scalar = Unicode.Scalar(value) else { return nil }
        return value < 32 ? " " : Character(scalar)
    }
}

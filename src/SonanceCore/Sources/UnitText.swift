// Numbers and their units never part (docs/DESIGN.md "Typography"). Pure, no Foundation.

public enum UnitText {
    /// U+00A0: a space where a line cannot break.
    public static let space: Character = "\u{00A0}"

    /// The text with every space that touches a digit made unbreakable: "34 brani diversi" breaks only after "brani",
    /// "1 h 36 min" and "Disco dell'anno 2026" never leave a number alone.
    public static func glued(_ text: String) -> String {
        let characters: [Character] = Array(text)
        var result: String = ""
        for index in characters.indices {
            let character: Character = characters[index]
            guard character == " " else {
                result.append(character)
                continue
            }
            let before: Bool = index > 0 && characters[index - 1].isWholeNumber
            let after: Bool = index + 1 < characters.count && characters[index + 1].isWholeNumber
            result.append(before || after ? space : character)
        }
        return result
    }
}

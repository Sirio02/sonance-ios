// Where the player's disc takes its pressing from (slice 5.1, SPEC 7.2, ADR 0037). Pure: the app decides with this
// and only then decodes the cover and renders the texture off the main thread.

/// The single colours of "Impostazioni → Giradischi → Pressing → Colore fisso": the two warm brand tokens and five
/// companions in the same contemporary-living-room range (ADR 0024). Each is a seed harmonized like a cover
/// (`PaletteExtractor.palette(seed:)`), so the disc stays dark and readable and the label ring reaches AA.
/// Raw values are persisted: never change them.
public enum PressingTint: String, CaseIterable, Sendable {
    case terracotta
    case amber
    case bordeaux
    case sage
    case petrol
    case night
    case plum

    public var seed: OKLCH {
        switch self {
        case .terracotta: BrandColor.terracotta
        case .amber: BrandColor.amber
        case .bordeaux: OKLCH(l: 0.45, c: 0.12, degrees: 15)
        case .sage: OKLCH(l: 0.60, c: 0.08, degrees: 145)
        case .petrol: OKLCH(l: 0.50, c: 0.08, degrees: 210)
        case .night: OKLCH(l: 0.40, c: 0.10, degrees: 260)
        case .plum: OKLCH(l: 0.45, c: 0.10, degrees: 320)
        }
    }

    /// The pressing of this colour.
    public var palette: PressingPalette { PaletteExtractor().palette(seed: seed) }
}

/// The user's choice (persisted as `rawValue`): the cover's colour (default), classic black, or one fixed colour.
public enum PressingMode: Equatable, Sendable {
    case cover
    case classicBlack
    case fixed(PressingTint)

    public static let `default`: PressingMode = .cover

    public var rawValue: String {
        switch self {
        case .cover: "cover"
        case .classicBlack: "classicBlack"
        case .fixed(let tint): "fixed." + tint.rawValue
        }
    }

    /// Nil for an unknown value (the caller falls back to `default`).
    public init?(rawValue: String) {
        switch rawValue {
        case "cover": self = .cover
        case "classicBlack": self = .classicBlack
        default:
            let prefix = "fixed."
            guard rawValue.hasPrefix(prefix),
                  let tint = PressingTint(rawValue: String(rawValue.dropFirst(prefix.count)))
            else { return nil }
            self = .fixed(tint)
        }
    }
}

/// What the disc shows, for the Diagnostics line (no titles, no file names).
public enum PressingSource: String, Sendable {
    /// The album cover's palette.
    case cover
    /// A cover whose colour is too weak (or not computed yet): classic black vinyl, the cover still on the label.
    case coverLowChroma
    /// No cover: classic black vinyl, the brand mark at the centre of the label, the track's title around it.
    case noCover
    /// Empty queue: the brand disc ("Sonance · Lascialo girare.").
    case brand
    /// The user chose classic black.
    case classicBlack
    /// The user chose a fixed colour.
    case fixed
    /// A laboratory fixture (Strumenti di misura → Taratura).
    case lab
}

/// The track the disc is for, as far as the pressing is concerned.
public struct PressingTrackInput: Equatable, Sendable {
    /// The album has a stored cover file.
    public var hasCover: Bool
    /// The album's palette (nil: no album, or not computed yet).
    public var palette: PressingPalette?

    public init(hasCover: Bool, palette: PressingPalette?) {
        self.hasCover = hasCover
        self.palette = palette
    }
}

/// The decision: vinyl palette, whether the cover goes on the label, whether the label is the brand one.
public struct PressingDecision: Equatable, Sendable {
    public var source: PressingSource
    /// Vinyl colour, label ring colours (`DiscLabelColors.make`) and Aura.
    public var palette: PressingPalette
    /// The cover is drawn at the centre of the label (else the brand mark).
    public var showsCover: Bool
    /// The label text is the brand one (wordmark and motto) instead of the track's title and artist.
    public var brandLabel: Bool

    public init(source: PressingSource, palette: PressingPalette, showsCover: Bool, brandLabel: Bool) {
        self.source = source
        self.palette = palette
        self.showsCover = showsCover
        self.brandLabel = brandLabel
    }
}

public enum PressingResolver {
    /// - `track == nil` (empty queue): the brand disc; its vinyl is classic black, or the fixed colour if chosen.
    /// - `.cover`: the album palette when it is a coloured pressing; otherwise classic black (SPEC 7.2), with the
    ///   cover on the label when there is one.
    /// - `.classicBlack` / `.fixed`: that vinyl; the cover stays on the label.
    public static func resolve(mode: PressingMode, track: PressingTrackInput?) -> PressingDecision {
        guard let track else {
            if case .fixed(let tint) = mode {
                return PressingDecision(source: .brand, palette: tint.palette, showsCover: false, brandLabel: true)
            }
            return PressingDecision(source: .brand, palette: .classicBlack(), showsCover: false, brandLabel: true)
        }
        switch mode {
        case .classicBlack:
            return PressingDecision(
                source: .classicBlack, palette: .classicBlack(), showsCover: track.hasCover, brandLabel: false)
        case .fixed(let tint):
            return PressingDecision(source: .fixed, palette: tint.palette, showsCover: track.hasCover, brandLabel: false)
        case .cover:
            if let palette = track.palette, palette.kind == .pressing {
                return PressingDecision(
                    source: track.hasCover ? .cover : .noCover, palette: palette, showsCover: track.hasCover,
                    brandLabel: false)
            }
            return PressingDecision(
                source: track.hasCover ? .coverLowChroma : .noCover,
                palette: track.palette ?? .classicBlack(), showsCover: track.hasCover, brandLabel: false)
        }
    }
}

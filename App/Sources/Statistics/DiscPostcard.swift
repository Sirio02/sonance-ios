import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SonanceCore
import UIKit
import UniformTypeIdentifiers

/// What a postcard shows: a disc, a title and a line under it. The user's own line of text is given to `render`.
struct DiscPostcardContent: Sendable, Equatable, Identifiable {
    enum Subject: Sendable, Equatable {
        /// The disc of a track, in the pressing the player draws it with.
        case track(DiscTrack, PressingMode)
        case year(YearRecord)
    }

    let subject: Subject
    let title: String
    /// May be empty.
    let subtitle: String

    var id: String {
        switch subject {
        case .track(let track, _): "track-\(track.trackID)"
        case .year(let record): "year-\(record.year)"
        }
    }

    /// `mode`: the pressing chosen in the settings (`DiscModel.mode`), so the picture is the disc the user knows.
    static func track(_ track: DiscTrack, mode: PressingMode) -> DiscPostcardContent {
        DiscPostcardContent(subject: .track(track, mode), title: track.title, subtitle: track.artist ?? "")
    }

    static func year(_ record: YearRecord) -> DiscPostcardContent {
        DiscPostcardContent(
            subject: .year(record), title: YearRecordText.title(record),
            subtitle: YearRecordText.listens(record) + " · " + YearRecordText.time(record))
    }
}

/// Paper and ink of a postcard: light paper with a breath of the cover's hue, dark text. The disc is always dark
/// (`PaletteExtractor` caps it), so it stands out on every paper; it does not follow the app's theme, because the
/// picture is seen outside the app.
struct DiscPostcardColors: Sendable, Equatable {
    let paper: OKLCH
    /// Title and message: at least 7:1 on the paper.
    let text: OKLCH
    /// Second line and wordmark: at least 4.5:1.
    let secondary: OKLCH
    /// The thin rule over the message (decorative).
    let rule: OKLCH

    static let textContrast: Double = 7

    /// Cream and espresso: classic black vinyl, or a cover without colour.
    static let neutral = DiscPostcardColors(
        paper: BrandColor.cream, text: BrandColor.espresso, secondary: Themes.crema.textSecondary,
        rule: OKLCH(l: 0.80, c: 0.022, degrees: 75))

    static func make(for pressing: PressingPalette) -> DiscPostcardColors {
        guard pressing.kind == .pressing, let source: OKLCH = pressing.dominant ?? pressing.accents.first,
            source.c >= 0.02
        else { return neutral }
        let hue: Double = source.h
        let paper: OKLCH = ColorSpaces.gamutMapped(OKLCH(l: 0.93, c: min(source.c * 0.3, 0.022), h: hue))
        return DiscPostcardColors(
            paper: paper,
            text: darkened(
                OKLCH(l: 0.26, c: min(source.c * 0.6, 0.05), h: hue), on: paper, minimum: textContrast),
            secondary: darkened(
                OKLCH(l: 0.46, c: min(source.c * 0.7, 0.07), h: hue), on: paper, minimum: Contrast.textMinimum),
            rule: ColorSpaces.gamutMapped(OKLCH(l: 0.78, c: min(source.c * 0.6, 0.06), h: hue)))
    }

    private static func darkened(_ color: OKLCH, on paper: OKLCH, minimum: Double) -> OKLCH {
        var result: OKLCH = ColorSpaces.gamutMapped(color)
        var lightness: Double = color.l
        while Contrast.ratio(result, paper) < minimum, lightness > 0.05 {
            lightness -= 0.02
            result = ColorSpaces.gamutMapped(OKLCH(l: lightness, c: color.c, h: color.h))
        }
        return result
    }
}

/// The postcard without its words: paper, shadow, disc and highlight. The slow part, drawn once off the main actor.
struct DiscPostcardPlate: Sendable {
    let picture: StillImage
    let colors: DiscPostcardColors
}

/// Draws a postcard on the phone (ADR 0049 #5): 1080 x 1080 px, sRGB, opaque.
///
/// Core Graphics and not `ImageRenderer`: our disc already IS a Core Graphics drawing, so the postcard asks the same
/// code for it at the exact size (no copy to scale), off the main actor. `ImageRenderer` works on the main actor only,
/// takes scale, colour scheme and text size from an environment, and would still need the same bitmap inside a view.
enum DiscPostcard {
    static let side = 1_080
    /// Longest line of text, characters.
    static let messageLimit = 80

    /// The disc, top-left coordinates: it enters from the top edge, the label whole.
    static let discFrame = CGRect(x: 140, y: -100, width: 800, height: 800)
    /// Where the words go: below the disc and its shadow, never over them.
    static let textArea = CGRect(x: 72, y: 748, width: 936, height: 282)

    // MARK: Plate

    /// Off the main actor. Nil only when a bitmap cannot be created.
    @concurrent
    static func preparePlate(_ content: DiscPostcardContent) async -> DiscPostcardPlate? {
        plate(content)
    }

    /// Several full-size vinyl renders: call it off the main actor (`preparePlate`).
    static func plate(_ content: DiscPostcardContent) -> DiscPostcardPlate? {
        let pixels: Int = Int(discFrame.width)
        let texture: CGImage?
        let palette: PressingPalette
        switch content.subject {
        case .track(let track, let mode):
            let rendered: RenderedArtwork = DiscArtwork.render(
                DiscModel.request(mode: mode, track: withPalette(track), side: String(localized: "Lato A · 33⅓")),
                skin: StandardDiscSkin(), pixels: pixels)
            texture = rendered.image
            palette = rendered.palette
        case .year(let record):
            texture = StillDisc.yearTexture(record, pixels: pixels)
            palette = record.arcs.first.map { (arc: YearRecordArc) -> PressingPalette in record.palette(of: arc) }
                ?? PressingPalette.classicBlack()
        }
        guard let texture, let cg: CGContext = StillDisc.context(width: side, height: side, opaque: true)
        else { return nil }
        let colors: DiscPostcardColors = DiscPostcardColors.make(for: palette)
        let whole: CGFloat = CGFloat(side)
        cg.setFillColor(.token(colors.paper))
        cg.fill(CGRect(x: 0, y: 0, width: whole, height: whole))

        // The context is y-up.
        let frame: CGRect = CGRect(
            x: discFrame.minX, y: whole - discFrame.maxY, width: discFrame.width, height: discFrame.height)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: CGColor.token(colors.text, alpha: 0.45))
        cg.setFillColor(CGColor(gray: 0.05, alpha: 1))
        cg.fillEllipse(in: frame.insetBy(dx: 3, dy: 3))
        cg.restoreGState()
        cg.draw(texture, in: frame)
        StillDisc.drawHighlight(
            in: cg, center: CGPoint(x: frame.midX, y: frame.midY), radius: frame.width / 2 - 1)
        guard let image: CGImage = cg.makeImage() else { return nil }
        return DiscPostcardPlate(picture: StillImage(image: image), colors: colors)
    }

    /// An album can have a cover and no stored palette yet: read from the cover, as the player does.
    private static func withPalette(_ track: DiscTrack) -> DiscTrack {
        guard track.palette == nil, let file: String = track.coverFile,
            let palette: PressingPalette = CoverImage.palette(file: file)
        else { return track }
        return DiscTrack(
            trackID: track.trackID, albumID: track.albumID, title: track.title, artist: track.artist,
            coverFile: file, palette: palette)
    }

    // MARK: Picture

    /// The finished picture, scale 1. With a `plate` only the words are drawn (cheap: at every key press); without one
    /// the disc is drawn now, on the main actor.
    @MainActor
    static func render(
        _ content: DiscPostcardContent, message: String = "", plate prepared: DiscPostcardPlate? = nil
    ) -> UIImage? {
        guard let base: DiscPostcardPlate = prepared ?? Self.plate(content) else { return nil }
        let layout: DiscPostcardLayout = DiscPostcardLayout(content: content, message: message, colors: base.colors)
        let size: CGSize = CGSize(width: side, height: side)
        let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { (context: UIGraphicsImageRendererContext) in
            UIImage(cgImage: base.picture.image).draw(in: CGRect(origin: .zero, size: size))
            if let rule: CGRect = layout.rule {
                context.cgContext.setFillColor(CGColor.token(base.colors.rule))
                context.cgContext.fill(rule)
            }
            for block: DiscPostcardLayout.Block in layout.blocks { block.draw() }
        }
    }

    // MARK: Text

    /// What the text field keeps: one line, at most `messageLimit` characters.
    static func limited(_ text: String) -> String {
        let line: [Character] = text.map { (c: Character) -> Character in c.isNewline ? " " : c }
        return String(line.prefix(messageLimit))
    }

    /// What is drawn: `limited`, without spaces around.
    static func cleaned(_ text: String) -> String {
        limited(text.trimmingCharacters(in: .whitespacesAndNewlines)).trimmingCharacters(in: .whitespaces)
    }

    /// The image's description (ADR 0049 #5): the user's line, or what the disc is when there is none.
    static func description(_ content: DiscPostcardContent, message: String) -> String {
        let line: String = cleaned(message)
        if !line.isEmpty { return line }
        return [content.title, content.subtitle]
            .filter { (part: String) -> Bool in !part.isEmpty }
            .joined(separator: ", ")
    }

    // MARK: File

    /// JPEG file for the share sheet, the description in its metadata (IPTC caption and TIFF description, the fields
    /// photo apps read). It goes through `SharedTrackFile`, which gives it a readable name and cleans up.
    @concurrent
    static func file(
        _ picture: StillImage, description: String, name: String, root: URL = SharedTrackFile.root
    ) async throws -> SharedTrackFile {
        let draft: URL = URL.temporaryDirectory.appending(
            path: "\(UUID().uuidString).jpg", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: draft) }
        guard let destination: CGImageDestination = CGImageDestinationCreateWithURL(
            draft as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        let caption: [CFString: Any] = [kCGImagePropertyIPTCCaptionAbstract: description]
        let tiff: [CFString: Any] = [kCGImagePropertyTIFFImageDescription: description]
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.93,
            kCGImagePropertyIPTCDictionary: caption,
            kCGImagePropertyTIFFDictionary: tiff,
        ]
        CGImageDestinationAddImage(destination, picture.image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return try await SharedTrackFile.prepare(draft, name: name, root: root)
    }
}

/// Where the words of a postcard go and how large they are: the largest size at which everything fits `textArea`.
/// Top-left coordinates, pixels.
@MainActor
struct DiscPostcardLayout {
    struct Block {
        let text: NSAttributedString
        let frame: CGRect
        let fontSize: CGFloat
        /// Even the smallest size was too long: it ends with an ellipsis.
        let isTruncated: Bool

        @MainActor
        func draw() {
            text.draw(with: frame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
    }

    let title: Block
    let subtitle: Block
    let wordmark: Block
    let message: Block?
    let rule: CGRect?

    var blocks: [Block] {
        var all: [Block] = [title, subtitle, wordmark]
        if let message { all.append(message) }
        return all
    }

    private struct Step {
        let size: CGFloat
        let lines: Int
    }

    private struct Fitted {
        let text: NSAttributedString
        let font: UIFont
        let height: CGFloat
        let isTruncated: Bool
    }

    private static let titleSteps: [Step] = [
        Step(size: 84, lines: 1), Step(size: 72, lines: 1), Step(size: 64, lines: 1), Step(size: 64, lines: 2),
        Step(size: 56, lines: 2), Step(size: 48, lines: 3), Step(size: 42, lines: 3), Step(size: 34, lines: 3),
    ]
    private static let subtitleSteps: [Step] = [
        Step(size: 34, lines: 1), Step(size: 30, lines: 1), Step(size: 27, lines: 1),
    ]
    private static let messageSteps: [Step] = [
        Step(size: 36, lines: 1), Step(size: 34, lines: 2), Step(size: 30, lines: 2), Step(size: 26, lines: 3),
    ]
    private static let titleGap: CGFloat = 4
    private static let messageGap: CGFloat = 26
    private static let messageHeight: CGFloat = 100
    private static let wordmarkGap: CGFloat = 32

    init(content: DiscPostcardContent, message rawMessage: String, colors: DiscPostcardColors) {
        let area: CGRect = DiscPostcard.textArea
        let ink: UIColor = UIColor(colors.text)
        let quiet: UIColor = UIColor(colors.secondary)

        let markFont: UIFont = Self.brandFont(size: 32, weight: 500)
        let markText: NSAttributedString = Self.attributed("Sonance", font: markFont, color: quiet)
        let markWidth: CGFloat = markText.size().width.rounded(.up) + 2
        let markHeight: CGFloat = Self.lineHeight(markFont)

        let second: Fitted = Self.fit(
            Self.oneLine(content.subtitle), steps: Self.subtitleSteps, width: area.width - markWidth - Self.wordmarkGap,
            maximumHeight: area.height, color: quiet,
            makeFont: { (size: CGFloat) -> UIFont in Self.roundedFont(size: size) })
        let rowHeight: CGFloat = max(second.height, markHeight)

        let line: String = DiscPostcard.cleaned(rawMessage)
        let note: Fitted? = line.isEmpty
            ? nil
            : Self.fit(
                line, steps: Self.messageSteps, width: area.width, maximumHeight: Self.messageHeight, color: ink,
                makeFont: { (size: CGFloat) -> UIFont in Self.brandFont(size: size, weight: 450) })
        let noteHeight: CGFloat = note.map { (fitted: Fitted) -> CGFloat in fitted.height + Self.messageGap } ?? 0

        let first: Fitted = Self.fit(
            Self.oneLine(content.title), steps: Self.titleSteps, width: area.width,
            maximumHeight: area.height - Self.titleGap - rowHeight - noteHeight, color: ink,
            makeFont: { (size: CGFloat) -> UIFont in Self.brandFont(size: size, weight: 550) })

        // The block is centred in its area.
        let total: CGFloat = first.height + Self.titleGap + rowHeight + noteHeight
        var y: CGFloat = (area.minY + max(0, area.height - total) / 2).rounded()
        title = Self.block(first, x: area.minX, y: y, width: area.width)
        y += first.height + Self.titleGap
        // Second line and wordmark share a baseline.
        let baseline: CGFloat = y + max(second.font.ascender, markFont.ascender)
        subtitle = Self.block(
            second, x: area.minX, y: baseline - second.font.ascender, width: area.width - markWidth - Self.wordmarkGap)
        wordmark = Block(
            text: markText,
            frame: CGRect(
                x: area.maxX - markWidth, y: baseline - markFont.ascender, width: markWidth, height: markHeight + 1),
            fontSize: markFont.pointSize, isTruncated: false)
        y += rowHeight
        if let note {
            rule = CGRect(x: area.minX, y: (y + Self.messageGap / 2).rounded(), width: area.width, height: 2)
            message = Self.block(note, x: area.minX, y: y + Self.messageGap, width: area.width)
        } else {
            rule = nil
            message = nil
        }
    }

    private static func block(_ fitted: Fitted, x: CGFloat, y: CGFloat, width: CGFloat) -> Block {
        // One pixel more than the lines need: a height rounded down would drop the last one.
        Block(
            text: fitted.text, frame: CGRect(x: x, y: y, width: width, height: fitted.height + 1),
            fontSize: fitted.font.pointSize, isTruncated: fitted.isTruncated)
    }

    /// The first step whose lines fit without breaking a word; else the first that fits at all (a very long word, or
    /// writing without spaces); else the last step, cut with an ellipsis after the lines that have room.
    private static func fit(
        _ text: String, steps: [Step], width: CGFloat, maximumHeight: CGFloat, color: UIColor,
        makeFont: @MainActor (CGFloat) -> UIFont
    ) -> Fitted {
        var withBrokenWord: Fitted?
        var cut: Fitted?
        let words: [String] = text.split(whereSeparator: { (c: Character) -> Bool in c.isWhitespace })
            .map { (word: Substring) -> String in String(word) }
        for step: Step in steps {
            let font: UIFont = makeFont(step.size)
            let unit: CGFloat = lineHeight(font)
            let string: NSAttributedString = attributed(text, font: font, color: color)
            let bounds: CGRect = string.boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
                context: nil)
            let needed: CGFloat = bounds.height.rounded(.up)
            let lines: CGFloat = max(1, min(CGFloat(step.lines), (maximumHeight / unit).rounded(.down)))
            cut = Fitted(text: string, font: font, height: lines * unit, isTruncated: true)
            guard needed <= CGFloat(step.lines) * unit + 1, needed <= maximumHeight else { continue }
            let fitted: Fitted = Fitted(text: string, font: font, height: max(needed, unit), isTruncated: false)
            let wordsFit: Bool = words.allSatisfy { (word: String) -> Bool in
                attributed(word, font: font, color: color).size().width <= width
            }
            if wordsFit { return fitted }
            if withBrokenWord == nil { withBrokenWord = fitted }
        }
        if let fallback: Fitted = withBrokenWord ?? cut { return fallback }
        let font: UIFont = makeFont(27)  // no steps: not used
        return Fitted(
            text: attributed(text, font: font, color: color), font: font, height: lineHeight(font), isTruncated: true)
    }

    private static func attributed(_ text: String, font: UIFont, color: UIColor) -> NSAttributedString {
        let paragraph: NSMutableParagraphStyle = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        // Every line as tall as the font's own: an emoji or another script does not move the block.
        paragraph.minimumLineHeight = lineHeight(font)
        paragraph.maximumLineHeight = lineHeight(font)
        return NSAttributedString(
            string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }

    private static func lineHeight(_ font: UIFont) -> CGFloat { font.lineHeight.rounded(.up) }

    private static func oneLine(_ text: String) -> String {
        String(text.map { (c: Character) -> Character in c.isNewline ? " " : c })
            .trimmingCharacters(in: .whitespaces)
    }

    private static func roundedFont(size: CGFloat) -> UIFont {
        let base: UIFont = UIFont.systemFont(ofSize: size, weight: .semibold)
        guard let rounded: UIFontDescriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: rounded, size: size)
    }

    /// Fraunces with the optical size of the text as it is SEEN: the picture is about 360 pt wide in a chat, a third of
    /// its pixels.
    private static func brandFont(size: CGFloat, weight: Double) -> UIFont {
        let descriptor: UIFontDescriptor = UIFontDescriptor(fontAttributes: [
            .family: BrandFont.family,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): BrandFont.variations(
                size: size, weight: weight, opticalSize: size / 3),
        ])
        let font: UIFont = UIFont(descriptor: descriptor, size: size)
        return font.familyName == BrandFont.family ? font : BrandFont.uiFont(size: size, weight: weight)
    }
}

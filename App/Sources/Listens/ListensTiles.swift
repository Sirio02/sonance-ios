import SonanceCore
import SonanceDiagnostics
import SwiftUI

/// The three doors at the end of Ascolti. Side by side up to the default text size; above it "Equalizzatore" is wider than
/// a third of the page, so they become three rows.
struct ListensTiles: View {
    private let diagnostics: DiagnosticsCenter = DiagnosticsCenter.shared
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isColumn: Bool = typeSize > DynamicTypeSize.large
        let layout: AnyLayout = isColumn
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let countdown: SigningCountdown = diagnostics.countdown(now: context.date)
            layout {
                ListensTile(
                    page: .sound, glyph: .sound, title: "Suono",
                    detail: String(localized: "Equalizzatore, dissolvenza"), detailColor: theme.textSecondary,
                    isRow: isColumn)
                    .accessibilityIdentifier("listens.sound")
                ListensTile(
                    page: .archive, glyph: .archive, title: "Archivio", detail: String(localized: "Backup, spazio"),
                    detailColor: theme.textSecondary, isRow: isColumn)
                    .accessibilityIdentifier("listens.archive")
                ListensTile(
                    page: .information, glyph: .info, title: "Informazioni", detail: SigningText.short(countdown),
                    detailColor: SigningText.color(countdown.level, normal: theme.textSecondary), isRow: isColumn)
                    .accessibilityIdentifier("listens.information")
            }
            // The three are as tall as the tallest.
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ListensTile: View {
    let page: ListensPage
    let glyph: Glyph
    let title: LocalizedStringKey
    let detail: String
    let detailColor: Color
    /// Icon beside the texts, over the whole width.
    let isRow: Bool
    @Environment(\.theme) private var theme
    /// With the title beside it, at every text size.
    @ScaledMetric(relativeTo: .subheadline) private var glyphSide: CGFloat = 24

    var body: some View {
        let layout: AnyLayout = isRow
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 14))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        NavigationLink(value: page) {
            layout {
                GlyphView(glyph, size: glyphSide)
                    .foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(isRow ? nil : 1)
                        .minimumScaleFactor(isRow ? 1 : 0.8)
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(detailColor)
                }
                .multilineTextAlignment(.leading)
                if isRow {
                    Spacer(minLength: 0)
                    GlyphView(.chevronForward, size: 16)
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(.vertical, 14)
            // "Informazioni" needs 90 of the 110 pt a tile has on the narrowest phone.
            .padding(.horizontal, isRow ? 16 : 10)
            .frame(maxWidth: .infinity, maxHeight: isRow ? nil : CGFloat.infinity, alignment: .topLeading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: CGFloat(Radius.tile), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The signature's countdown in few words, and its colours. The theme has no warning tokens, so the system orange and red
/// stay: orange in the last 3 days, red in the last 24 hours.
@MainActor
enum SigningText {
    /// "Firma: 5 giorni". Without a profile (the Simulator) the tile says what else the page holds.
    static func short(_ countdown: SigningCountdown) -> String {
        switch countdown.short {
        case .unknown: return String(localized: "Versione, fonti")
        case .days(let days): return String(localized: "Firma: \(days) giorni")
        case .hours(let hours):
            if hours < 1 { return String(localized: "Firma: meno di un'ora") }
            return String(localized: "Firma: \(hours) ore")
        case .expired: return String(localized: "Firma scaduta")
        }
    }

    static func color(_ level: SigningCountdown.Level, normal: Color) -> Color {
        switch level {
        case .ok, .unknown: return normal
        case .soon: return Color.orange
        case .urgent, .expired: return Color.red
        }
    }
}

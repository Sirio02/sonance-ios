import SonanceCore
import SwiftUI
import UIKit

/// The record of the year (ADR 0049 #4): one still disc in the colours of the year's albums and, under it, the numbers
/// as text. No gesture, no engine, no motion of its own. VoiceOver reads picture and numbers as one description; the
/// postcard button is a separate element.
struct YearRecordView: View {
    let record: YearRecord
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: StillImage?
    @State private var postcard: DiscPostcardContent?

    private static let discPoints: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 20) {
                disc
                numbers
                legend
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: YearRecordText.spoken(record)))
            .accessibilityIdentifier("year.record")

            Button {
                postcard = DiscPostcardContent.year(record)
            } label: {
                Label("Crea una cartolina", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(LibraryButtonStyle(prominent: false))
            .accessibilityIdentifier("year.record.postcard")
        }
        .task(id: record) {
            let drawn: StillImage? = await StillDisc.yearPicture(record)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : Animation.easeOut(duration: MotionToken.quick)) { picture = drawn }
        }
        .sheet(item: $postcard) { (content: DiscPostcardContent) in DiscPostcardSheet(content: content) }
    }

    private var disc: some View {
        ZStack {
            Circle().fill(theme.surface).padding(1)  // never a rim around the finished disc
            if let picture {
                Image(decorative: picture.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: Self.discPoints)
        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 5)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var numbers: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: YearRecordText.title(record))
                .brandFont(.sectionHeader)
                .foregroundStyle(theme.textPrimary)
            // Side by side when they fit, one under the other at the large text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 24) { totals }
                VStack(alignment: .leading, spacing: 4) { totals }
            }
            if let track: String = YearRecordText.clean(record.topTrack) {
                fact("Brano più ascoltato", value: track)
            }
            if let artist: String = YearRecordText.clean(record.topArtist) {
                fact("Artista più ascoltato", value: artist)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var totals: some View {
        Text(verbatim: YearRecordText.listens(record))
            .brandFont(.playerTitle)
            .foregroundStyle(theme.accent)
        Text(verbatim: YearRecordText.time(record))
            .brandFont(.playerTitle)
            .foregroundStyle(theme.accent)
    }

    private func fact(_ title: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
            Text(verbatim: value)
                .font(.headline)
                .foregroundStyle(theme.textPrimary)
        }
    }

    // MARK: Which colour is which album

    private struct LegendRow: Identifiable {
        let id: Int
        let title: String
        let color: SRGBColor
    }

    private var legendRows: [LegendRow] {
        record.arcs.compactMap { (arc: YearRecordArc) -> LegendRow? in
            guard let index: Int = arc.slice, let title: String = YearRecordText.clean(record.slices[index].title)
            else { return nil }
            return LegendRow(id: index, title: title, color: record.palette(of: arc).discColor)
        }
    }

    @ViewBuilder private var legend: some View {
        let rows: [LegendRow] = legendRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("I colori del disco")
                    .font(.footnote)
                    .foregroundStyle(theme.textSecondary)
                ForEach(rows) { (row: LegendRow) in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        YearRecordSwatch(color: row.color)
                        Text(verbatim: row.title)
                            .font(.subheadline)
                            .foregroundStyle(theme.textPrimary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A small disc in the colour of an arc. The outline keeps dark vinyl visible on the dark themes.
private struct YearRecordSwatch: View {
    let color: SRGBColor
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = 16

    var body: some View {
        Circle()
            .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: 1))
            .overlay(Circle().strokeBorder(theme.textSecondary, lineWidth: 1))
            .frame(width: side, height: side)
            .alignmentGuide(.firstTextBaseline) { (d: ViewDimensions) -> CGFloat in d[.bottom] - d.height * 0.12 }
    }
}

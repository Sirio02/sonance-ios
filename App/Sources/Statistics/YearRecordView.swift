import SonanceCore
import SwiftUI
import UIKit

/// The record of the year (ADR 0049 #4): one still disc in the colours of the year's albums and, under it, the numbers
/// as text. No gesture, no engine, no motion of its own. VoiceOver reads picture and numbers as one description.
struct YearRecordView: View {
    let record: YearRecord
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: StillImage?

    private static let discPoints: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            disc
            numbers
            legend
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: YearRecordText.spoken(record)))
        .accessibilityIdentifier("year.record")
        .task(id: record) {
            let drawn: StillImage? = await StillDisc.yearPicture(record)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : Animation.easeOut(duration: MotionToken.quick)) { picture = drawn }
        }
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
        let arc: YearRecordArc
    }

    private var legendRows: [LegendRow] {
        record.arcs.compactMap { (arc: YearRecordArc) -> LegendRow? in
            guard let index: Int = arc.slice, let title: String = YearRecordText.clean(record.slices[index].title)
            else { return nil }
            return LegendRow(id: index, title: title, color: record.palette(of: arc).discColor, arc: arc)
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
                        YearRecordSwatch(color: row.color, arc: row.arc)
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

/// A small disc with one arc, where the big one has it: black records are told apart by their place, not by a colour they
/// share. The outlines keep dark vinyl visible on the dark theme.
private struct YearRecordSwatch: View {
    let color: SRGBColor
    let arc: YearRecordArc
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = 20

    var body: some View {
        let wedge: YearRecordWedge = YearRecordWedge(start: arc.start, sweep: arc.sweep)
        ZStack {
            Circle().strokeBorder(theme.separator, lineWidth: 1)
            wedge.fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: 1))
            wedge.stroke(theme.textSecondary, lineWidth: 1)
        }
        .frame(width: side, height: side)
        .alignmentGuide(.firstTextBaseline) { (d: ViewDimensions) -> CGFloat in d[.bottom] - d.height * 0.18 }
    }
}

/// A slice of a disc, angles as in `YearRecordArc`; the whole disc for a full turn. Half a point inside its rectangle, for
/// the outline.
private struct YearRecordWedge: Shape {
    let start: Double
    let sweep: Double

    func path(in rect: CGRect) -> Path {
        let circle: CGRect = rect.insetBy(dx: 0.5, dy: 0.5)
        guard sweep < YearRecordLayout.fullTurn - 0.001 else { return Path(ellipseIn: circle) }
        let center: CGPoint = CGPoint(x: circle.midX, y: circle.midY)
        let first: Double = start - Double.pi / 2
        var path: Path = Path()
        path.move(to: center)
        // `clockwise: false` with y down turns clockwise on screen.
        path.addArc(
            center: center, radius: min(circle.width, circle.height) / 2, startAngle: Angle(radians: first),
            endAngle: Angle(radians: first + sweep), clockwise: false)
        path.closeSubpath()
        return path
    }
}

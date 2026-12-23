import Accessibility
import Charts
import SonanceCore
import SwiftUI

/// The time heard, one bar per day, month or year (ADR 0049). Above the bars, in words, the highest one or the one
/// under the finger: the numbers never depend on colour. VoiceOver reads one element with that text, and its chart
/// details give every bar and the audio graph.
struct ListeningChart: View {
    let bars: [StatisticsBar]
    let unit: ListeningRange.Unit
    @Environment(\.theme) private var theme
    @State private var selected: String? = nil

    init(bars: [StatisticsBar], unit: ListeningRange.Unit) {
        self.bars = bars
        self.unit = unit
    }

    private static let minute: Double = 60_000
    private static let hour: Double = 3_600_000

    private var peak: StatisticsBar? {
        return bars.max { (a: StatisticsBar, b: StatisticsBar) -> Bool in a.heardMs < b.heardMs }
    }

    /// Hours, or minutes while no bar reaches one.
    private var usesHours: Bool { return Double(peak?.heardMs ?? 0) >= ListeningChart.hour }

    private var title: String {
        switch unit {
        case .day: return String(localized: "Tempo di ascolto per giorno")
        case .month: return String(localized: "Tempo di ascolto per mese")
        case .year: return String(localized: "Tempo di ascolto per anno")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.textSecondary)
                .accessibilityHidden(true)
            Text(verbatim: caption)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(theme.textPrimary)
                .accessibilityHidden(true)
            chart
                .frame(height: 180)
                // The axis has room for a few larger letters, not for the largest ones; the texts above have no limit.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.top, 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityValue(Text(verbatim: spokenPeak))
                .accessibilityChartDescriptor(ListeningChartDescription(
                    title: title, summary: spokenPeak,
                    bars: bars.filter { (bar: StatisticsBar) -> Bool in !bar.isFuture }))
                .accessibilityIdentifier("statistics.chart")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Di più: mercoledì 23 dicembre · 1 h 12 min", or the bar under the finger.
    private var caption: String {
        if let bar: StatisticsBar = bars.first(where: { (bar: StatisticsBar) -> Bool in bar.id == selected }) {
            return bar.name + " · " + StatisticsView.time(ms: bar.heardMs)
        }
        guard let peak: StatisticsBar = peak else { return "" }
        let time: String = StatisticsView.time(ms: peak.heardMs)
        return String(localized: "Di più: \(peak.name) · \(time)")
    }

    private var spokenPeak: String {
        guard let peak: StatisticsBar = peak else { return "" }
        let time: String = StatisticsText.spokenTime(ms: peak.heardMs)
        return String(localized: "Di più: \(peak.name) · \(time)")
    }

    // MARK: The bars

    private func height(_ bar: StatisticsBar) -> Double {
        return Double(bar.heardMs) / (usesHours ? ListeningChart.hour : ListeningChart.minute)
    }

    private func color(_ bar: StatisticsBar) -> Color {
        return selected == nil || selected == bar.id ? theme.accent : theme.accent.opacity(0.4)
    }

    private var chart: some View {
        // A few bars would fill the whole width.
        let width: MarkDimension = bars.count < 4 ? MarkDimension.fixed(36) : MarkDimension.ratio(0.7)
        let places: [String] = bars.map { (bar: StatisticsBar) -> String in bar.id }
        return Chart(bars) { (bar: StatisticsBar) in
            BarMark(x: .value("Periodo", bar.id), y: .value("Tempo di ascolto", height(bar)), width: width)
                .foregroundStyle(color(bar))
                .cornerRadius(3)
        }
        .chartXScale(domain: places)
        .chartXSelection(value: $selected)
        .chartXAxis { placeAxis }
        .chartYAxis { timeAxis }
    }

    private var placeAxis: some AxisContent {
        let marked: [String] = bars.compactMap { (bar: StatisticsBar) -> String? in bar.axis == nil ? nil : bar.id }
        let all: [StatisticsBar] = bars
        let color: Color = theme.textSecondary
        return AxisMarks(values: marked) { (value: AxisValue) in
            AxisValueLabel(collisionResolution: .disabled) {
                if let place: String = value.as(String.self),
                    let text: String = all.first(where: { (bar: StatisticsBar) -> Bool in bar.id == place })?.axis
                {
                    Text(verbatim: text)
                        .font(.caption2)
                        .foregroundStyle(color)
                        .fixedSize()
                }
            }
        }
    }

    private var timeAxis: some AxisContent {
        let color: Color = theme.textSecondary
        let line: Color = theme.separator
        let symbol: String = usesHours ? "h" : "min"
        return AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { (value: AxisValue) in
            AxisGridLine()
                .foregroundStyle(line)
            AxisValueLabel {
                if let amount: Double = value.as(Double.self) {
                    Text(verbatim: amount.formatted(.number.precision(.fractionLength(0...1))) + " " + symbol)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(color)
                }
            }
        }
    }
}

/// The chart for VoiceOver's rotor: every bar with its name and its time.
private struct ListeningChartDescription: AXChartDescriptorRepresentable {
    let title: String
    let summary: String
    let bars: [StatisticsBar]

    func makeChartDescriptor() -> AXChartDescriptor {
        let names: [String] = bars.map { (bar: StatisticsBar) -> String in bar.name }
        let minutes: [Double] = bars.map { (bar: StatisticsBar) -> Double in Double(bar.heardMs) / 60_000 }
        let points: [AXDataPoint] = zip(names, minutes).map { (name: String, value: Double) -> AXDataPoint in
            AXDataPoint(x: name, y: value)
        }
        let xAxis: AXCategoricalDataAxisDescriptor = AXCategoricalDataAxisDescriptor(
            title: String(localized: "Periodo"), categoryOrder: names)
        let yAxis: AXNumericDataAxisDescriptor = AXNumericDataAxisDescriptor(
            title: String(localized: "Tempo di ascolto"), range: 0...max(minutes.max() ?? 0, 1), gridlinePositions: []
        ) { (value: Double) -> String in
            StatisticsText.spokenTime(ms: Int64((value * 60_000).rounded()))
        }
        let series: AXDataSeriesDescriptor = AXDataSeriesDescriptor(name: title, isContinuous: false, dataPoints: points)
        return AXChartDescriptor(
            title: title, summary: summary, xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: [series])
    }
}

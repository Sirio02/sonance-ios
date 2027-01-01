import SonanceCore
import SwiftUI

/// The periods of the statistics as a row of chips.
struct PeriodChips: View {
    let selection: ListeningPeriod
    /// Of each chip, before its period: "listens.period.week".
    let identifier: String
    let margin: CGFloat
    let choose: (ListeningPeriod) -> Void

    var body: some View {
        ChoiceChips<ListeningPeriod>(
            label: "Periodo",
            chips: ListeningPeriod.allCases.map { (period: ListeningPeriod) -> ChoiceChip<ListeningPeriod> in
                ChoiceChip<ListeningPeriod>(
                    value: period, name: PeriodChips.name(period), identifier: "\(identifier).\(period.rawValue)")
            },
            selection: selection, margin: margin, choose: choose)
    }

    private static func name(_ period: ListeningPeriod) -> LocalizedStringKey {
        switch period {
        case .week: return "7 giorni"
        case .month: return "Mese"
        case .year: return "Anno"
        case .always: return "Sempre"
        }
    }
}

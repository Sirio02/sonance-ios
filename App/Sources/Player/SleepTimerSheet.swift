import SonanceCore
import SwiftUI

/// The sleep timer (SPEC 7.3): stop after some minutes (with a fade) or at the end of the track. Shows the time left
/// and can be switched off. Choosing closes the sheet.
struct SleepTimerSheet: View {
    let player: PlayerModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if player.sleep.isActive {
                    Section {
                        status
                        Button("Disattiva", role: .destructive) {
                            player.sleep.cancel()
                            dismiss()
                        }
                        .accessibilityIdentifier("sleep.cancel")
                    }
                    .listRowBackground(theme.surface)
                }
                choices
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("Timer di spegnimento")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("sleep.sheet")
    }

    private var choices: some View {
        Section {
            ForEach(SleepTimer.minuteChoices, id: \.self) { (minutes: Int) in
                Button {
                    player.sleep.start(minutes: minutes)
                    dismiss()
                } label: {
                    rowLabel(Text("\(minutes) minuti"))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sleep.minutes.\(minutes)")
            }
            Button {
                player.sleep.startEndOfTrack()
                dismiss()
            } label: {
                rowLabel(Text("Fine del brano"))
            }
            .buttonStyle(.plain)
            .disabled(!player.hasQueue)
            .accessibilityIdentifier("sleep.endOfTrack")
        } footer: {
            Text("Negli ultimi 10 secondi il volume scende piano, poi la musica si ferma.")
                .secondaryText()
        }
        .listRowBackground(theme.surface)
    }

    private func rowLabel(_ text: Text) -> some View {
        text
            .foregroundStyle(theme.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var status: some View {
        if player.sleep.stopsAtTrackEnd {
            Text("La musica si ferma alla fine del brano.")
                .foregroundStyle(theme.textPrimary)
                .accessibilityIdentifier("sleep.status")
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                timeLeft((player.sleep.remaining ?? 0).rounded(.up))
            }
            .accessibilityIdentifier("sleep.status")
        }
    }

    private func timeLeft(_ seconds: Double) -> some View {
        HStack {
            Text("Si ferma tra")
                .foregroundStyle(theme.textPrimary)
            Spacer()
            Text(PlayerTime.text(seconds))
                .monospacedDigit()
                .foregroundStyle(theme.textSecondary)
                .accessibilityLabel(Text(PlayerTime.spoken(seconds)))
        }
        .accessibilityElement(children: .combine)
    }
}

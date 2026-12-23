import SwiftUI
import UIKit

/// How the restore applied at this launch went (ADR 0033): said once, wherever the user is.
enum RestoreNotice: Equatable {
    case applied(tracks: Int)
    case failed
}

/// The notice at the top of the app: it goes by itself after a while, or with a tap.
struct RestoreToast: View {
    private let coordinator: BackupCoordinator = BackupCoordinator.shared
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            if let notice: RestoreNotice = coordinator.launchNotice {
                Button {
                    coordinator.launchNotice = nil
                } label: {
                    Label {
                        Text(verbatim: Self.text(notice))
                            .multilineTextAlignment(.leading)
                    } icon: {
                        Image(systemName: notice == .failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(theme.accent)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(minHeight: 44)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.separator, lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Chiude l'avviso"))
                .accessibilityIdentifier("restore.notice")
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .task {
                    // After the splash, which covers it and speaks first.
                    try? await Task.sleep(for: .seconds(2.5))
                    if Task.isCancelled { return }
                    UIAccessibility.post(notification: .announcement, argument: Self.text(notice))
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { coordinator.launchNotice = nil }
                }
            }
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.25), value: coordinator.launchNotice)
        .onAppear {
            // Screenshots: the demo library has nothing to restore.
            if LibraryDemo.mode != nil, UserDefaults.standard.bool(forKey: "restore.demoNotice") {
                coordinator.launchNotice = .applied(tracks: 60)
            }
        }
    }

    static func text(_ notice: RestoreNotice) -> String {
        switch notice {
        case .applied(let tracks):
            return String(localized: "Ripristino completato") + " · " + BackupText.tracks(tracks)
        case .failed:
            return String(localized: "Ripristino non riuscito: i dettagli sono in Impostazioni → Backup e ripristino.")
        }
    }
}

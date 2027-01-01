import SonanceCore
import SwiftUI
import UIKit

/// How the restore applied at this launch went (ADR 0033): said once, wherever the user is.
enum RestoreNotice: Equatable {
    case applied(tracks: Int)
    case failed
}

/// The notice just above the tab bar, where it covers neither the page's title nor its buttons: it goes by itself after a
/// while, or with a tap.
struct RestoreToast: View {
    private let coordinator: BackupCoordinator = BackupCoordinator.shared
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let notice: RestoreNotice = coordinator.launchNotice {
                Button {
                    coordinator.launchNotice = nil
                } label: {
                    Label {
                        Text(verbatim: Self.text(notice))
                            .multilineTextAlignment(.leading)
                    } icon: {
                        TextGlyph(notice == .failed ? .warning : .done, size: 20, relativeTo: .subheadline, isFirm: true)
                            .foregroundStyle(theme.accent)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(minHeight: 44)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: CGFloat(Radius.card)))
                    .overlay(RoundedRectangle(cornerRadius: CGFloat(Radius.card)).strokeBorder(theme.separator, lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Chiude l'avviso"))
                .accessibilityIdentifier("restore.notice")
                .padding(.horizontal, CGFloat(PageMetrics.margin))
                // From the home indicator's area, which the bar enters a little: the room every page leaves above the bar.
                .padding(.bottom, CGFloat(TabBarMetrics.capsuleHeight + TabBarMetrics.minimumBottom))
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.offset(y: 12).combined(with: .opacity))
                .task {
                    // After the splash, which covers it and speaks first.
                    try? await Task.sleep(for: .seconds(MotionToken.SplashLine.total + 0.5))
                    if Task.isCancelled { return }
                    UIAccessibility.post(notification: .announcement, argument: Self.text(notice))
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { coordinator.launchNotice = nil }
                }
            }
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
            return String(localized: "Ripristino non riuscito: i dettagli sono in Ascolti → Archivio.")
        }
    }
}

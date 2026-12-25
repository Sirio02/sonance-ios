import Observation
import SonanceCore
import SwiftUI
import UIKit

/// The tracks waiting for a playlist, from any list: one sheet at the root of the app, as `TrackEditor`.
@MainActor
@Observable
final class PlaylistPicker {
    static let shared: PlaylistPicker = PlaylistPicker()

    struct Request: Identifiable, Sendable {
        let id: UUID = UUID()
        let trackIDs: [Int64]
    }

    var request: Request?

    func open(_ asked: [Int64]) {
        let trackIDs: [Int64] = asked.filter { (id: Int64) -> Bool in !GuestTrack.isGuest(id) }
        guard !trackIDs.isEmpty else { return }
        request = Request(trackIDs: trackIDs)
    }
}

/// Its own modifier: only this reads the picker, not the root.
struct PlaylistPickerPresenter: ViewModifier {
    @Bindable private var picker: PlaylistPicker = PlaylistPicker.shared

    func body(content: Content) -> some View {
        content.sheet(item: $picker.request) { (request: PlaylistPicker.Request) in
            AddToPlaylistSheet(trackIDs: request.trackIDs)
        }
    }
}

/// "Aggiungi a playlist": the user's playlists and a new one. Once added it says so and closes; when the tracks were
/// already there it stays, to choose another playlist.
struct AddToPlaylistSheet: View {
    let trackIDs: [Int64]
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [PlaylistTile] = []
    @State private var failed: Bool = false
    @State private var attempt: Int = 0
    @State private var naming: Bool = false
    @State private var busy: Bool = false
    @State private var outcome: String? = nil
    /// Added: the sheet is about to close.
    @State private var done: Bool = false

    var body: some View {
        NavigationStack {
            List {
                Button {
                    naming = true
                } label: {
                    Label("Nuova playlist", systemImage: "plus")
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(theme.surface)
                .accessibilityIdentifier("playlist.picker.new")
                if failed {
                    LibraryErrorView(retry: { attempt += 1 })
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.background)
                }
                ForEach(playlists) { (playlist: PlaylistTile) in
                    Button {
                        add(to: playlist)
                    } label: {
                        PlaylistRowView(playlist: playlist)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(theme.surface)
                    .listRowSeparatorTint(theme.separator)
                    .accessibilityIdentifier("playlist.picker.\(playlist.id)")
                }
            }
            .disabled(busy || done)
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .safeAreaInset(edge: .bottom) { message }
            .navigationTitle("Aggiungi a playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                        .disabled(done)
                        .accessibilityIdentifier("playlist.picker.cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: attempt) { await load() }
        .task(id: done) {
            guard done else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { dismiss() }
        }
        .sheet(isPresented: $naming) {
            PlaylistNameSheet(title: "Nuova playlist", initial: "") { (name: String) in
                guard let created: PlaylistTile = await PlaylistLibrary.shared.create(name: name, trackIDs: trackIDs)
                else { return false }
                finish(.added, name: created.name)
                return true
            }
        }
    }

    @ViewBuilder private var message: some View {
        if let outcome: String = outcome {
            Text(verbatim: outcome)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.separator, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .accessibilityIdentifier("playlist.picker.outcome")
        }
    }

    private func load() async {
        do {
            let read: [PlaylistTile] = try await LibraryData.playlists()
            if Task.isCancelled { return }
            playlists = read
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func add(to playlist: PlaylistTile) {
        guard !busy, !done else { return }
        busy = true
        Task {
            let result: PlaylistLibrary.AddOutcome = await PlaylistLibrary.shared.add(
                trackIDs: trackIDs, to: playlist.id)
            busy = false
            finish(result, name: playlist.name)
        }
    }

    private func finish(_ result: PlaylistLibrary.AddOutcome, name: String) {
        let single: Bool = trackIDs.count == 1
        let text: String
        switch result {
        case .added:
            text = single ? String(localized: "Aggiunto a «\(name)»") : String(localized: "Aggiunti a «\(name)»")
            done = true
        case .alreadyThere:
            text = single
                ? String(localized: "È già in questa playlist") : String(localized: "Sono già in questa playlist")
        case .failed: text = String(localized: "Salvataggio non riuscito. Riprova.")
        }
        outcome = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}

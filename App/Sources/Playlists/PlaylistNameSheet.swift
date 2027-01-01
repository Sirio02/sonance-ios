import SwiftUI

/// The name of a new, copied or renamed playlist.
struct PlaylistNameSheet: View {
    let title: LocalizedStringKey
    let initial: String
    /// False when it could not be saved: the sheet stays open.
    let onSave: @MainActor (String) async -> Bool
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var busy: Bool = false
    @State private var failed: Bool = false
    @FocusState private var focused: Bool

    init(title: LocalizedStringKey, initial: String, onSave: @escaping @MainActor (String) async -> Bool) {
        self.title = title
        self.initial = initial
        self.onSave = onSave
        _name = State(initialValue: initial)
    }

    private var canSave: Bool { return !busy && PlaylistName.clean(name) != nil }

    var body: some View {
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nome")
                        .font(.footnote)
                        .foregroundStyle(theme.textSecondary)
                        .accessibilityHidden(true)
                    TextField(
                        "Nome", text: $name,
                        prompt: Text("Per esempio Viaggio di notte").foregroundStyle(theme.textSecondary))
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .focused($focused)
                        .foregroundStyle(theme.textPrimary)
                        .frame(minHeight: 32)
                        .onSubmit { save() }
                        .accessibilityIdentifier("playlist.name.field")
                }
                .padding(.vertical, 2)
                .listRowBackground(theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                        .accessibilityIdentifier("playlist.name.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("playlist.name.save")
                }
            }
        }
        // Text typed is not lost by a swipe.
        .interactiveDismissDisabled(busy || name != initial)
        .presentationDetents([.medium, .large])
        .alert("Salvataggio non riuscito. Riprova.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
        .task { focused = true }
    }

    private func save() {
        guard canSave else { return }
        busy = true
        Task {
            let done: Bool = await onSave(name)
            busy = false
            if done { dismiss() } else { failed = true }
        }
    }
}

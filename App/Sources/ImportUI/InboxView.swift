import SwiftUI
import SonanceCore

extension InboxReason {
    /// Short Italian reason shown in the Inbox list (English in the string catalog).
    var title: LocalizedStringKey {
        switch self {
        case .lowConfidence: return "Poco sicuro"
        case .noMatch: return "Nessuna corrispondenza"
        case .conflict: return "Dati in conflitto"
        case .unreadable: return "Illeggibile"
        case .truncated: return "Troncato"
        case .empty: return "File vuoto"
        case .drm: return "Protetto (DRM)"
        case .unsupported: return "Formato non supportato"
        }
    }
}

/// The files that could not be imported. Removing one takes it off the list; the file itself is deleted only when it
/// came from the Documents folder (the importer decides).
struct InboxView: View {
    let model: ImportSectionModel
    @Environment(\.theme) private var theme
    @State private var entries: [InboxEntry] = []
    @State private var loaded: Bool = false

    var body: some View {
        List {
            Section {
                ForEach(entries) { (entry: InboxEntry) in
                    row(entry)
                        .listRowBackground(theme.background)
                        .listRowSeparatorTint(theme.separator)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                remove(entry)
                            } label: {
                                Label("Rimuovi", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                remove(entry)
                            } label: {
                                Label("Rimuovi", systemImage: "trash")
                            }
                        }
                }
                // A plain row, not a section footer: a plain-style footer is pinned on the system background.
                if !entries.isEmpty {
                    Text("Rimuovere un file lo toglie dall'Inbox. Il file viene eliminato solo se proviene dalla cartella Documenti di Sonance; gli altri restano dove sono.")
                        .font(.footnote)
                        .foregroundStyle(theme.textSecondary)
                        .listRowBackground(theme.background)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if loaded && entries.isEmpty {
                ContentUnavailableView("Inbox vuota", systemImage: "tray")
            }
        }
        .accessibilityIdentifier("import.inbox.list")
        .task {
            entries = await model.loadEntries()
            loaded = true
        }
    }

    private func row(_ entry: InboxEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.fileName)
                .font(.body)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(3)
                .truncationMode(.middle)
            HStack(spacing: 8) {
                Text(entry.reason.title)
                Text("·")
                    .accessibilityHidden(true)
                Text(entry.byteSize, format: .byteCount(style: .file))
            }
            .font(.subheadline)
            .foregroundStyle(theme.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func remove(_ entry: InboxEntry) {
        entries.removeAll { (other: InboxEntry) -> Bool in other.id == entry.id }
        Task {
            await model.dismiss(entry: entry)
        }
    }
}

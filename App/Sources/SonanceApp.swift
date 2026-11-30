import SwiftUI

/// Spike S0.1a: minimal app that proves install, launch and "share to Sonance" via document types.
@main
struct SonanceApp: App {
    @State private var received: [ReceivedFile] = []

    var body: some Scene {
        WindowGroup {
            HelloView(received: received)
                .onOpenURL { url in
                    received.insert(ReceivedFile.inspect(url), at: 0)
                }
        }
    }
}

/// What the spike needs to report about an incoming file, without keeping the file itself.
struct ReceivedFile: Identifiable, Sendable {
    let id = UUID()
    let fileExtension: String
    let byteCount: Int64?
    let readable: Bool
    let arrivedAt: Date

    static func inspect(_ url: URL) -> ReceivedFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
        let readable = FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false))
        return ReceivedFile(
            fileExtension: url.pathExtension.lowercased(),
            byteCount: size,
            readable: readable,
            arrivedAt: .now
        )
    }
}

struct HelloView: View {
    let received: [ReceivedFile]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Hello Sonance", systemImage: "opticaldisc")
                        .font(.title2.bold())
                    Text("Spike S0.1a")
                        .foregroundStyle(.secondary)
                }
                Section("File ricevuti") {
                    if received.isEmpty {
                        Text("Nessuno. Condividi un file audio verso Sonance.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(received) { file in
                        VStack(alignment: .leading) {
                            Text(".\(file.fileExtension.isEmpty ? "?" : file.fileExtension)")
                                .font(.headline)
                            Text(detail(for: file))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Sonance")
        }
    }

    private func detail(for file: ReceivedFile) -> String {
        let size = file.byteCount.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "?"
        let state = file.readable ? "leggibile" : "NON leggibile"
        return "\(size) · \(state) · \(file.arrivedAt.formatted(date: .omitted, time: .standard))"
    }
}

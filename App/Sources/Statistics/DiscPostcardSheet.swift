import SonanceCore
import SwiftUI
import UIKit

/// The postcard of a disc (ADR 0049 #5): preview, one line of the user's own, the system's share sheet. Nothing is sent
/// or kept by the app.
struct DiscPostcardSheet: View {
    let content: DiscPostcardContent
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var message: String = ""
    @State private var plate: DiscPostcardPlate?
    @State private var picture: UIImage?
    @State private var sharedFile: SharedTrackFile?
    @State private var isPreparing: Bool = false
    @State private var failed: Bool = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    preview
                    field
                    Button { share() } label: {
                        Label("Condividi", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(LibraryButtonStyle(prominent: true))
                    .disabled(picture == nil || isPreparing)
                    .accessibilityIdentifier("postcard.share")
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background)
            .navigationTitle("Cartolina")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                        .accessibilityIdentifier("postcard.close")
                }
            }
        }
        // Text typed is not lost by a swipe.
        .interactiveDismissDisabled(!message.isEmpty)
        .task(id: content) { await prepare() }
        .onChange(of: message) { (_: String, new: String) in
            let kept: String = DiscPostcard.limited(new)
            if kept == new { redraw() } else { message = kept }  // the second change draws
        }
        .sheet(item: $sharedFile) { (file: SharedTrackFile) in
            ShareSheet(file: file) { sharedFile = nil }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
        .alert("Non riesco a preparare la cartolina. Riprova.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private var preview: some View {
        ZStack {
            Rectangle().fill(theme.surface)
            if let picture {
                Image(uiImage: picture)
                    .resizable()
                    .interpolation(.high)
                    .transition(.opacity)
            } else {
                ProgressView()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxWidth: 440)
        .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Anteprima della cartolina"))
        .accessibilityValue(Text(verbatim: spokenPreview))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("postcard.preview")
    }

    /// All the words on the picture.
    private var spokenPreview: String {
        [content.title, content.subtitle, DiscPostcard.cleaned(message)]
            .filter { (part: String) -> Bool in !part.isEmpty }
            .joined(separator: ", ")
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Una riga di testo")
                    .accessibilityHidden(true)
                Spacer(minLength: 12)
                Text(verbatim: "\(message.count)/\(DiscPostcard.messageLimit)")
                    .monospacedDigit()
                    .accessibilityLabel(Text("\(message.count) caratteri su \(DiscPostcard.messageLimit)"))
            }
            .font(.footnote)
            .foregroundStyle(theme.textSecondary)
            TextField(
                "Una riga di testo", text: $message,
                prompt: Text("Per esempio Ascoltala stasera").foregroundStyle(theme.textSecondary))
                .textInputAutocapitalization(.sentences)
                .submitLabel(.done)
                .focused($focused)
                .foregroundStyle(theme.textPrimary)
                .frame(minHeight: 44)
                .onSubmit { focused = false }
                .accessibilityIdentifier("postcard.message")
        }
        .cardContainer()
    }

    private func prepare() async {
        let ready: DiscPostcardPlate? = await DiscPostcard.preparePlate(content)
        guard !Task.isCancelled else { return }
        guard let ready else {
            failed = true
            return
        }
        plate = ready
        withAnimation(reduceMotion ? nil : Animation.easeOut(duration: MotionToken.quick)) { redraw() }
    }

    /// Only the words are drawn again: the disc is in the plate.
    private func redraw() {
        guard let plate else { return }
        picture = DiscPostcard.render(content, message: message, plate: plate)
    }

    private func share() {
        guard !isPreparing, let image: CGImage = picture?.cgImage else { return }
        focused = false
        isPreparing = true
        let still: StillImage = StillImage(image: image)
        let description: String = DiscPostcard.description(content, message: message)
        let name: String = fileName
        Task {
            defer { isPreparing = false }
            do {
                sharedFile = try await DiscPostcard.file(still, description: description, name: name)
            } catch {
                DiagLog.log("postcard: file FAILED (\((error as NSError).code))")  // never the title
                failed = true
            }
        }
    }

    /// "Artist - Title", as for a shared track.
    private var fileName: String {
        switch content.subject {
        case .track(let track, _): return TrackFileText.sharedName(artist: track.artist, title: track.title)
        case .year: return TrackFileText.sharedName(artist: nil, title: content.title)
        }
    }
}

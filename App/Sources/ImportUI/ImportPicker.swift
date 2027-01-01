import SwiftUI
import UniformTypeIdentifiers

/// What the system picker is asked for.
enum ImportPickerKind {
    case folder
    case files
}

/// The state of the import picker. The kind stays when the picker closes: SwiftUI may dismiss it before the
/// completion runs.
struct ImportPickerRequest {
    var isShown: Bool = false
    private(set) var kind: ImportPickerKind = .files

    mutating func ask(_ kind: ImportPickerKind) {
        self.kind = kind
        isShown = true
    }
}

extension View {
    /// The import picker of Home's "Importa" menu.
    func importPicker(_ request: Binding<ImportPickerRequest>, model: ImportSectionModel) -> some View {
        let kind: ImportPickerKind = request.wrappedValue.kind
        return fileImporter(
            isPresented: request.isShown,
            allowedContentTypes: kind == .folder ? [UTType.folder] : [UTType.audio],
            allowsMultipleSelection: kind == .files
        ) { (result: Result<[URL], Error>) in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            model.importPicked(urls, askedFolder: request.wrappedValue.kind == .folder)
        }
    }
}

import Foundation
import SonanceCore

extension LibraryStore {
    // MARK: - Recognition audit (slice 4.5, SPEC 19 #5)

    /// What recognition did to every track that remembers its original file name, as plain values for
    /// `RecognitionPrecision.audit`: the base name of the file (`ImportTagText.baseName`), the recognition state and
    /// score, and the title, version and first credited artist now stored. Oldest track first. Tracks without a
    /// stored file name are left out; a state the decoder does not know counts as `.inbox`.
    ///
    /// The values are the user's real metadata: the caller computes counts and never logs or reports them.
    public func recognitionAudit() throws -> [RecognitionAuditEntry] {
        let sql: String = """
            SELECT t.source_name, t.rec_state, t.rec_score, t.title, t.version, t.confirmed_by,
                   (SELECT a.name FROM track_artist ta JOIN artist a ON a.id = ta.artist_id
                    WHERE ta.track_id = t.id ORDER BY ta.position LIMIT 1)
            FROM track t
            WHERE t.source_name IS NOT NULL
            ORDER BY t.id
            """
        return try query(sql) { (row: SQLiteStatement) -> RecognitionAuditEntry in
            var reader: RowReader = RowReader(statement: row)
            let fileName: String = reader.text()
            let state: String = reader.text()
            let score: Double? = reader.optionalReal()
            let title: String = reader.text()
            let version: String? = reader.optionalText()
            let confirmed: String? = reader.optionalText()
            let artist: String? = reader.optionalText()
            return RecognitionAuditEntry(
                baseName: ImportTagText.baseName(ofFileName: fileName),
                state: RecognitionKind(rawValue: state) ?? RecognitionKind.inbox,
                score: score, title: title, version: version, primaryArtist: artist,
                confirmation: confirmed.flatMap { (text: String) -> RecognitionConfirmation? in
                    RecognitionConfirmation(rawValue: text)
                })
        }
    }
}

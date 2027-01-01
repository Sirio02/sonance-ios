import Foundation
import SonanceCore

/// What the store of the token says.
enum MailboxVaultAnswer: Sendable, Equatable {
    case found(MailboxCredentials)
    case empty
    /// The Keychain did not answer (locked): nothing is known, and nothing is replaced.
    case unreadable
}

/// Where the token and the chat ID are kept. A protocol so that the demo and the tests leave the Keychain alone.
protocol MailboxVault: Sendable {
    func read() async -> MailboxVaultAnswer
    func write(_ credentials: MailboxCredentials) async -> Bool
    func clear() async -> Bool
}

/// The token and the chat in one item of the Keychain (`KeychainItem`), read and written off the main actor.
struct MailboxKeychain: MailboxVault {
    private static let item: KeychainItem = KeychainItem(service: "io.github.sirio02.sonance.mailbox", account: "link")

    @concurrent func read() async -> MailboxVaultAnswer {
        switch MailboxKeychain.item.read() {
        case .empty: return .empty
        case .unreadable: return .unreadable
        case .found(let data):
            guard let stored: MailboxCredentials = try? JSONDecoder().decode(MailboxCredentials.self, from: data),
                let checked: MailboxCredentials = MailboxCredentials(token: stored.token, chat: String(stored.chat))
            else { return .empty }
            return .found(checked)
        }
    }

    @concurrent func write(_ credentials: MailboxCredentials) async -> Bool {
        guard let data: Data = try? JSONEncoder().encode(credentials) else { return false }
        return MailboxKeychain.item.write(data)
    }

    @concurrent func clear() async -> Bool {
        return MailboxKeychain.item.clear()
    }
}

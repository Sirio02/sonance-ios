import Foundation
import SonanceCore

/// The words of "Aggiungi da link": what a request waits for, why one failed, what to do about it.
enum MailboxText {
    /// The bot works in three steps.
    static let stepCount: Int = 3

    /// One line that says where the request is.
    static func title(_ state: MailboxModel.State) -> String {
        switch state {
        case .waiting: return String(localized: "In attesa del computer di casa")
        case .computerOff: return String(localized: "Il computer di casa sembra spento")
        case .queued: return String(localized: "In coda, dopo le altre")
        case .working: return String(localized: "Il computer ci sta lavorando")
        case .arriving: return String(localized: "Il file sta arrivando")
        case .importing: return String(localized: "Entra nella libreria")
        case .importPaused: return String(localized: "In pausa")
        case .failed(let failure): return title(failure)
        }
    }

    /// What happens next, or what the user can do; nil when the title says it all.
    static func detail(_ state: MailboxModel.State) -> String? {
        switch state {
        case .computerOff:
            return String(localized: "La richiesta resta qui: verrà servita appena si accende.")
        case .importPaused:
            return String(localized: "Riprende quando torni in Sonance. Se l'iPhone è pieno, libera un po' di spazio.")
        case .failed(let failure):
            return detail(failure)
        case .waiting, .queued, .working, .arriving, .importing:
            return nil
        }
    }

    private static func title(_ failure: MailboxFailure) -> String {
        switch failure {
        case .unavailable: return String(localized: "Non disponibile")
        case .live: return String(localized: "È una diretta")
        case .tooLong: return String(localized: "Dura troppo")
        case .unsupported: return String(localized: "Formato non adatto")
        case .tooLarge: return String(localized: "È troppo grande")
        case .list: return String(localized: "È un elenco, non un brano")
        case .address: return String(localized: "Indirizzo non riconosciuto")
        case .version: return String(localized: "Il bot va aggiornato")
        case .space: return String(localized: "Computer di casa senza spazio")
        case .timeout: return String(localized: "Ci ha messo troppo")
        case .failed: return String(localized: "Non è riuscito")
        }
    }

    private static func detail(_ failure: MailboxFailure) -> String {
        switch failure {
        case .unavailable:
            return String(localized: "A questo indirizzo il brano non c'è più, o non è aperto a tutti.")
        case .live:
            return String(localized: "Puoi chiederla quando è finita.")
        case .tooLong:
            return String(localized: "Il bot consegna un brano alla volta, non registrazioni così lunghe.")
        case .unsupported:
            return String(localized: "Quello che c'è a questo indirizzo non si può importare.")
        case .tooLarge:
            // Never that the file is there: it is not always (`MailboxFailure.tooLarge`).
            return String(localized: "Da qui passano al massimo 20 MB. Puoi chiederlo al bot nella chat di Telegram.")
        case .list:
            return String(localized: "Aggiungi un brano alla volta, con il suo indirizzo.")
        case .address:
            return String(localized: "Controlla che porti a un solo brano.")
        case .version:
            return String(localized: "Sonance e il bot sul computer di casa non sono alla stessa versione.")
        case .space:
            return String(localized: "Libera un po' di spazio sul computer, poi riprova.")
        case .timeout:
            return String(localized: "Riprova tra un po'.")
        case .failed:
            return String(localized: "Riprova. Se succede ancora, dai un'occhiata al computer di casa.")
        }
    }

    /// Whether asking again for the same address can end differently.
    static func canRetry(_ state: MailboxModel.State) -> Bool {
        guard case .failed(let failure) = state else { return false }
        switch failure {
        case .live, .version, .space, .timeout, .failed: return true
        case .unavailable, .tooLong, .unsupported, .tooLarge, .list, .address: return false
        }
    }

    /// How many of the three strokes are drawn; nil for a request that has not started.
    static func steps(_ state: MailboxModel.State) -> Int? {
        switch state {
        case .working(let step): return step
        case .arriving, .importing: return stepCount
        case .waiting, .computerOff, .queued, .importPaused, .failed: return nil
        }
    }

    static func problem(_ outcome: MailboxModel.AddOutcome) -> String? {
        switch outcome {
        case .added: return nil
        case .invalidAddress:
            return String(localized: "Questo non è un indirizzo. Copialo intero, con https://.")
        case .tooMany:
            return String(localized: "Per ora non ci stanno altre richieste. Aspetta che una finisca, o toglila.")
        case .notLinked, .noNetwork:
            return String(localized: "Richiesta non partita: Telegram non risponde. Controlla la connessione e riprova.")
        }
    }

    static func title(_ arrival: MailboxModel.Arrival) -> String {
        return arrival.isInLibrary
            ? String(localized: "È in libreria") : String(localized: "È arrivato, ma non si può importare")
    }

    static func spoken(_ arrival: MailboxModel.Arrival) -> String {
        return title(arrival) + ". " + MailboxFileName.title(arrival.name)
    }
}

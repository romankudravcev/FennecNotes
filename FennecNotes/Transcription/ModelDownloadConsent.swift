import AppKit
import Foundation

/// The speech models come from Hugging Face (USA), which sees the Mac's IP address while they
/// download. Hugging Face is not certified under the EU-US Data Privacy Framework, so FennecNotes
/// asks once before the first download (Art. 6 (1) a and Art. 49 (1) a GDPR).
/// The answer can be changed in Einstellungen › Transkription.
actor ModelDownloadConsent {
    static let shared = ModelDownloadConsent()
    static let defaultsKey = "modelDownloadConsent"

    private var asking: Task<Bool, Never>?

    /// Returns when downloading is allowed; throws when the user declines.
    /// Call before anything that may download models from Hugging Face.
    func require() async throws {
        if UserDefaults.standard.bool(forKey: Self.defaultsKey) {
            // A download started from the welcome tour may still be running: wait for it
            // instead of fetching the same files a second time.
            await ModelPrefetch.shared.settle()
            return
        }
        // Live mic, meeting sound and diarisation can ask at the same moment: one dialog for all.
        let task = asking ?? Task { @MainActor in Self.ask() }
        asking = task
        let granted = await task.value
        asking = nil
        guard granted else {
            throw CoreAudioError.message(String(localized: "Ohne die Sprachmodelle ist keine Transkription möglich. Den Download kannst du bei der nächsten Aufnahme oder unter Einstellungen › Transkription erlauben."))
        }
        UserDefaults.standard.set(true, forKey: Self.defaultsKey)
    }

    /// What the user is told about the transfer to the USA, here and in the welcome tour.
    static let transferNotice = String(localized: """
        Hugging Face, Inc. sitzt in den USA und erhält beim Download deine IP-Adresse. Für die USA besteht \
        in diesem Fall kein Angemessenheitsbeschluss der EU: US-Behörden könnten auf die Daten zugreifen, \
        ohne dass dir dieselben Rechtsbehelfe wie in der EU zustehen.
        """)
    static let consentNotice = String(localized: "Mit „Herunterladen“ willigst du in diese Übermittlung ein. Du kannst die Einwilligung unter Einstellungen › Transkription widerrufen.")

    /// Stores the consent given by pressing „Herunterladen“ in the welcome tour.
    static func grant() {
        UserDefaults.standard.set(true, forKey: defaultsKey)
    }

    @MainActor private static func ask() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Sprachmodelle herunterladen?")
        alert.informativeText = String(localized: """
            Für Transkription und Sprechererkennung lädt FennecNotes einmalig Sprachmodelle (mehrere hundert MB) \
            von Hugging Face herunter. Inhalte aus der App werden dabei nicht gesendet.

            \(transferNotice)

            \(consentNotice) Mehr unter Hilfe › Datenschutzerklärung.
            """)
        alert.addButton(withTitle: String(localized: "Herunterladen"))
        alert.addButton(withTitle: String(localized: "Nicht jetzt"))
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}

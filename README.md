# FennecNotes

Lokale Meeting-Notizen für macOS: nimmt Teams-/Slack-Meetings oder das Mikrofon auf, transkribiert live, erkennt Sprecher, fasst zusammen und legt alles neben deine eigenen Markdown-Notizen. Alles läuft auf dem Mac. Synchronisiert wird über einen Ordner deiner Wahl.

## Voraussetzungen

- Mac mit Apple Silicon, **macOS 26**, **Xcode 26**
- **Apple Intelligence** eingeschaltet (für die Zusammenfassung)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Bauen

```bash
cd ~/coding/private/FennecNotes
xcodegen generate
open FennecNotes.xcodeproj
```

Schema **FennecNotes**, **⌘R**. Unter *Signing & Capabilities* dein Team eintragen, sonst fragt macOS nach jedem Build erneut nach Mikrofon und Systemton.

## Bedienung

- **Beim ersten Start:** eine kurze Einführung (wie es funktioniert, was auf dem Mac bleibt, Kurzbefehle). Darin lassen sich die Sprachmodelle nach dem Hinweis zur Übermittlung in die USA gleich laden, mit Fortschritt. Später wieder unter *Hilfe › Einführung zeigen*.
- **Links:** Ordner. Der Ordner-Knopf oben legt einen Ordner auf oberster Ebene an, Rechtsklick auf einen Ordner für Unterordner, Umbenennen, Papierkorb. Notizen und Ordner per Drag & Drop auf einen Ordner verschieben; auf „Notizen“ oder die freie Fläche darunter ziehen holt sie auf die oberste Ebene.
- **Mitte:** Meetings des Ordners, nach Tagen gruppiert, mit Suche.
- **Rechts:** Notizen (Markdown). Das Transkript liegt in einer Schublade am rechten Rand: Griff mit dem Mikro-Symbol in der Mitte anklicken oder herausziehen (⌥⌘T), ziehen ändert die Breite, nach rechts schieben schließt sie. Rechts neben dem Namen schaltest du zwischen Bearbeiten (Markdown) und Lesen (gerendert) um (⌘E); in Ruhe zeigt der Schalter nur das Icon des aktuellen Modus, beim Darüberfahren klappt er auf. Abschnitte mit dem Play-Knopf neben dem Namen abspielen, Sprecher per Klick auf den Chip benennen, Transkript-Zeilen in die Notizen ziehen (werden als Zitat mit Zeitstempel-Link eingefügt).
- **Aufnahme:** Knopf oben rechts oder automatisch, sobald Teams/Slack das Mikro nutzt (Countdown, dann Start). Neue Meetings landen im ausgewählten Ordner, mit der Vorlage, die diesem Ordner zugeordnet ist.
- **Einstellungen (⌘,):** Aufnahme, Speicherort & Sync, Darstellung (Themes, Farbverlauf mit Körnung), Vorlagen.
- **Eigene Themes** (*Darstellung › Neues Theme*, oder Stift auf einem eigenen Theme): Basis als Mini-Fenster wählen, Akzentfarbe, den Farbverlauf direkt auf einer Verlaufsfläche (Farbpunkte an den vier Ecken, darunter Vorschläge: Automatisch, Einfarbig, Ähnlich, Kontrast), Knöpfe, Aufnahme, Sprecherfarben und Hintergrund-Tönung. Ein Klick auf einen Farbpunkt öffnet das Farbfenster, Rechtsklick setzt ihn zurück; gestrichelt = automatisch (folgt Basis und Akzentfarbe). Rechts eine Live-Vorschau mit Verlauf und eine Lesbarkeits-Prüfung (Kontrast ≥ 4,5 : 1). „Neues Theme“ startet vom gerade aktiven Theme.
- **Fenster › Diagnose:** das alte Test-Fenster aus Phase 0 (Audio-Prozesse, Pegel, Log).
- **Sprache der Oberfläche:** Deutsch oder Englisch, nach der Systemsprache. Nur für FennecNotes umstellen: *Systemeinstellungen › Allgemein › Sprache & Region › Apps*. Die Sprache der Meetings (Transkript, Zusammenfassung) ist davon unabhängig. Das Diagnose-Fenster bleibt deutsch.

## Synchronisation

Die Bibliothek ist ein normaler Ordner. Unter *Einstellungen › Speicherort & Sync* wählst du, wo er liegt:

| Ort | Wie |
| --- | --- |
| Nur auf diesem Mac | `~/Library/Application Support/FennecNotes/Library` (Standard) |
| iCloud Drive | `iCloud Drive/FennecNotes`, wird automatisch erkannt |
| Google Drive | über die App „Google Drive for desktop“, wird automatisch erkannt |
| Self-hosted | jeder synchronisierte Ordner: Nextcloud/ownCloud-Client, Syncthing, Seafile, NAS. „Anderer Ordner …“ wählen |

Beim Wechsel kannst du vorhandene Meetings mitnehmen.

Aufbau der Bibliothek:

```
FennecNotes/
  _FennecNotes/            Vorlagen, eigene Themes, library.json
  Daily Standups/
    2026-12-02 09.30 Daily.fennec/
      meeting.json         Titel, Datum, Quelle, Sprache, Sprechernamen
      notes.md             deine Notizen (Markdown)
      transcript.json/.md  Transkript
      summary.json         Zusammenfassung
      audio/               nur wenn „Audio mitsynchronisieren“ an ist
  Kunden/
    Nordwerk/
      …
```

- **Gleichzeitige Änderungen:** Ändert ein anderes Gerät dieselben Notizen, während du tippst, wird dessen Version als `notes – Konflikt <Datum>.md` im Meeting-Ordner gesichert und du bekommst einen Hinweis. Ohne eigene Änderungen werden fremde Änderungen sofort übernommen.
- **Audio** bleibt standardmäßig nur auf dem Mac (`~/Library/Application Support/FennecNotes/Audio`). Die Aufbewahrung (direkt, 7 Tage, 30 Tage, für immer) gilt nur fürs Audio.
- **Stimmprofile** liegen in `_FennecNotes/voices.json` und werden mit der Bibliothek synchronisiert.

## Code

```
FennecNotes/
  App/            App, AppState; SpikeModel/SpikeView = Diagnose-Fenster
  Library/        Bibliothek auf Platte, Sync-Orte, Dateibeobachtung, Vorlagen, MeetingDocument
  Recording/      Erkennen → Aufnahme → Transkript → Zusammenfassung
  Audio/          Mikrofon, Process Tap, Meeting-Erkennung, Player
  Transcription/  Parakeet (FluidAudio), Live-Transkription, Sprechertrennung
  Summary/        Apple Foundation Models
  Theme/          Themes aus den Design-Tokens (Resources/tokens.json)
  Editor/         Markdown-Editor (CodeMirror 6 im WKWebView)
  Views/          Oberfläche
  Resources/      tokens.json, Editor/editor.html + editor.js (gebündelt),
                  Localizable.xcstrings + InfoPlist.xcstrings (Deutsch als Ausgangssprache, Englisch)
EditorSource/     Quellcode des Editors
Packages/FluidAudioKit/  FluidAudio 0.18.5 ohne Sprachausgabe (Trait „TTS“ aus, wegen GPL-Daten)
```

Editor neu bauen (nach Änderungen an `EditorSource/editor.js`):

```bash
cd EditorSource && npm install && npm run build
```

Neue Texte schreibst du deutsch in den Code (`Text("…")`, `String(localized: "…")`); Xcode trägt sie beim Bauen in `Localizable.xcstrings` ein, dort fehlt dann die englische Übersetzung. Texte des Editors setzt `MarkdownEditor.swift` als `window.fennecText`.

## Noch offen

- Schwebendes Overlay über anderen Apps (die Meeting-Erkennung erscheint vorerst im Fenster)
- Sprechernamen aus Teams/Slack und Kalender, Stimmprofile über Meetings hinweg
- Volltextsuche in Notizen und Transkripten
- Direkte Anbindung ohne Sync-Client (Google-Drive-API, WebDAV)

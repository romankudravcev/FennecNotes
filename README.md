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
- **Rechts:** Notizen (Markdown). Das Transkript liegt in einer Schublade am rechten Rand: Griff mit dem Mikro-Symbol in der Mitte anklicken oder herausziehen (⌥⌘T), ziehen ändert die Breite (mindestens 380 pt, damit nichts gequetscht wird; reicht der Platz nicht, schiebt sie sich über die Notizen), nach rechts schieben schließt sie. Oben stehen die Sprecher mit Avatar und Redeanteil. Ein Klick auf einen Sprecher (oder auf Avatar und Namen im Gespräch) öffnet „Benennen …“ und „Gleiche Person wie ▸“: Hat die Erkennung eine Person als zwei Sprecher gehört, führt das beide zusammen (alle Abschnitte gehen an den gewählten Sprecher, sein Name bleibt; eine Leiste bietet „Rückgängig“ an). Dasselbe passiert, wenn du einem Sprecher einen Namen gibst, den ein anderer in diesem Meeting schon hat. darunter das Gespräch in Redebeiträgen: Avatar, Name und Zeit einmal pro Beitrag, darunter die Abschnitte. Fährt man über einen Abschnitt, erscheint links der Play-Knopf; Rechtsklick spielt ab oder kopiert den Text. Beim Abspielen folgt die Liste der Stelle, bis man selbst scrollt; dann holt „Zur aktuellen Stelle“ sie zurück. Rechts neben dem Namen schaltest du zwischen Bearbeiten (Markdown) und Lesen (gerendert) um (⌘E); in Ruhe zeigt der Schalter nur das Icon des aktuellen Modus, beim Darüberfahren klappt er auf. Sprecher per Klick auf Chip oder Avatar benennen, Transkript-Zeilen in die Notizen ziehen (werden als Zitat mit Zeitstempel-Link eingefügt).
- **Fragen zu einem Meeting:** Unten rechts in jeder Notiz sitzt ein runder Knopf in der Akzentfarbe mit Funken. Beim Darüberfahren erscheint „Frag dieses Meeting ⌘J“; ein Klick (oder ⌘J) öffnet darüber ein Fenster mit Vorschlägen. Die Notiz bleibt daneben sichtbar und bearbeitbar; schließen mit dem Knopf (dann ein ×), dem × oben oder esc. Oben im Fenster: Verlauf (Uhr), neue Unterhaltung (Stift), größer/kleiner (größer: 620 pt breit und so hoch wie die Notiz). Während eine Antwort kommt, pulsieren die Funken; ein Punkt am Knopf zeigt, dass es eine Unterhaltung gibt. Unter dem Eingabefeld: wo gesucht wird (dieses Meeting, sein Ordner oder alle Meetings), das Modell als Symbol und Senden. Zeitstempel in der Antwort sind Links und spielen die Stelle ab (bei anderen Meetings wird es erst geöffnet). Modell und gelesene Menge stehen unter der Antwort, sobald die Maus darauf ist, zusammen mit „Kopieren“.
- **Verlauf:** Unterhaltungen werden gespeichert, je Meeting und für „Meetings fragen“, nur auf diesem Mac (`~/Library/Application Support/FennecNotes/Chats`), nicht in der synchronisierten Bibliothek. Der Stift legt die aktuelle Unterhaltung in den Verlauf (bis zu 50 je Meeting); die Uhr zeigt sie nach Tagen gruppiert, ein Klick holt eine zurück, der Papierkorb löscht sie.
- **Meetings fragen (⌘K):** für Fragen über alle Meetings, z. B. wenn du nicht mehr weißt, in welchem Meeting etwas gesagt wurde. Öffnet einen eigenen Tab „Fragen“ (ganz links in der Tab-Leiste; auch über „Meetings fragen“ oben in der Seitenleiste). Gesucht wird in allen Meetings oder in einem Ordner samt Unterordnern (Chip unter dem Eingabefeld). Unter jeder Antwort stehen die Meetings, aus denen sie stammt, als Chips mit Datum: Klick öffnet das Meeting in einem neuen Tab, ein Zeitstempel spielt die Stelle ab. Der Tab „Fragen“ bleibt dabei offen.
- Welches Modell antwortet, stellst du unter *Einstellungen › Assistent* ein (siehe unten).
- **Aufnahme:** Knopf oben rechts oder automatisch, sobald Teams/Slack das Mikro nutzt (Countdown, dann Start). Das schwebende Overlay ist immer da und klein: ohne Aufnahme ein runder Knopf mit dem Logo, der zum größten Teil hinter dem Bildschirmrand (bzw. in der Ecke) steckt und schräg um die Kante lugt, ab und zu zuckt ein Ohr; sobald die Maus in die Nähe kommt, richtet er sich auf und springt heraus (Klick startet mit der zuletzt gewählten Quelle), während der Aufnahme derselbe Kreis mit rotem Logo, dessen Balken sich bewegen. Nach der Aufnahme bleibt es derselbe Kreis, um dessen Rand ein Ring läuft, bis Transkript und Zusammenfassung fertig sind (dann ein Haken). Mit der Maus darüber geht es auf, bleibt aber gleich hoch, und zeigt „Aufnahme starten“, Zeit, Wellenform, Notiz, Aufklappen und Stopp bzw. den groben Schritt („Schreibe Transkript …“, „Fasse zusammen …“). Ziehen bewegt es flüssig mit der Maus; losgelassen springt es in die nächste Ecke oder an die Mitte eines Randes (oben, unten, links, rechts). Neue Meetings landen im ausgewählten Ordner, mit der Vorlage, die diesem Ordner zugeordnet ist.
- **Einstellungen (⌘, oder Zahnrad unten links):** sind ein Tab neben den Notiz-Tabs. Es gibt höchstens einen; ⌘, oder das Zahnrad öffnet ihn oder springt hin, und er merkt sich die zuletzt offene Seite. Schließen mit × oder ⌘W. Eine Notiz anklicken öffnet sie in ihrem Tab, die Einstellungen bleiben daneben offen. Oben im Tab liegen die sechs Seiten (Aufnahme, Transkription, Assistent, Vorlagen, Darstellung, Speicher & Sync; in schmalen Fenstern nur als Symbole) und rechts eine Suche (⌘F), die direkt zur passenden Einstellung springt und sie kurz markiert. Jede Seite hat links die Einstellungen und rechts eine Spalte mit Kontext, die in schmalen Fenstern darunter rutscht: *Aufnahme* mit Vorschau des Overlays, einem **Probelauf** (zeigt das Overlay 20 Sekunden, ohne aufzunehmen, um vor einer Bildschirmfreigabe zu testen, ob es privat bleibt) und der Karte **Zugriffe** (Mikrofon und Kalender, mit Knopf zum Erlauben bzw. in die Systemeinstellungen); *Transkription* mit eigenen Begriffen, gemerkten Stimmen und den Sprachmodellen; *Vorlagen* mit Ordnern als Chips, Bausteinen, die sich am Griff in eine neue Reihenfolge **ziehen** lassen, Vorschau der Notiz und automatischem Speichern; *Darstellung* mit Themes als Karten und Live-Vorschau; *Speicher & Sync* mit Größe der Bibliothek („412 Meetings · 3,1 GB“), was synchronisiert wird und was den Mac verlässt.
- **Eigene Themes** (*Darstellung › Neues Theme*, oder Stift auf einem eigenen Theme): Basis als Mini-Fenster wählen, Akzentfarbe, den Farbverlauf direkt auf einer Verlaufsfläche (Farbpunkte an den vier Ecken, darunter Vorschläge: Automatisch, Einfarbig, Ähnlich, Kontrast), Knöpfe, Aufnahme, Sprecherfarben und Hintergrund-Tönung. Ein Klick auf einen Farbpunkt öffnet das Farbfenster, Rechtsklick setzt ihn zurück; gestrichelt = automatisch (folgt Basis und Akzentfarbe). Rechts eine Live-Vorschau mit Verlauf und eine Lesbarkeits-Prüfung (Kontrast ≥ 4,5 : 1). „Neues Theme“ startet vom gerade aktiven Theme.
- **Fenster › Diagnose:** das alte Test-Fenster aus Phase 0 (Audio-Prozesse, Pegel, Log). Oben die Box **Audio-Test**: Testaufnahmen nach `Testing/AudioTestProtocol.md` (Szenario wählen, Ton der anderen aus Teams, Slack oder einer beliebigen App wie QuickTime), behält Rohspuren, Wiedergabe-Dateien, Transkript vor/nach Echo-Filter und Geräte-Infos unter `~/Library/Containers/…/Application Support/FennecNotes/AudioTests`.
- **Sprache der Oberfläche:** Deutsch oder Englisch, nach der Systemsprache. Nur für FennecNotes umstellen: *Systemeinstellungen › Allgemein › Sprache & Region › Apps*. Die Sprache der Meetings (Transkript, Zusammenfassung) ist davon unabhängig. Das Diagnose-Fenster bleibt deutsch.

## Fragen an die Meetings: Modelle

| Modell | Wo es läuft | Gut für |
| --- | --- | --- |
| Apple Intelligence (Standard) | auf dem Mac, nichts einzurichten | Fragen zu einem Meeting. Das Kontextfenster ist klein (~4.000 Tokens), pro Frage passen nur einige Ausschnitte hinein. |
| Ollama | auf dem Mac (oder einem Rechner im Netz) | Fragen über viele Meetings, ohne dass etwas den Mac verlässt. `ollama pull qwen3:8b` (ab 16 GB RAM) oder `gemma3:12b` (ab 24 GB). Kontext in den Einstellungen wählbar (8k–128k Tokens). |
| LM Studio & Co. | auf dem Mac | wie Ollama; jeder Server mit OpenAI-Schnittstelle (LM Studio, llama.cpp, Jan, mlx-lm). |
| Claude (Anthropic) | Cloud, eigener API-Schlüssel | die besten Antworten, auch über die ganze Bibliothek. Frage und Ausschnitte gehen an Anthropic (USA); vor dem ersten Senden fragt die App nach. Kosten über dein Anthropic-Konto. |

Die Seite *Einstellungen › Assistent* ist zweigeteilt: Links wählst du in einer Liste, wer antwortet (Apple Intelligence, Ollama, LM Studio & Co., Claude; darunter jeweils, wo es läuft und was es kostet). Rechts wird genau diese Wahl eingerichtet: Status mit „Prüfen“ (bei Claude nur auf Knopfdruck), drei Kacheln (wohin deine Daten gehen; wie viel Meeting das Modell auf einmal liest, z. B. „ganze Meetings bis ca. 4 Std.“ bei Claude, ca. 5 Min. bei Apple, das ist keine Wartezeit; was es kostet), dann der Zugang (Adresse bzw. API-Schlüssel; bei lokalen Modellen die Stufe Kompakt bis Maximal), das konkrete Modell und zuletzt eine Testfrage („Hallo!“, ohne Meeting-Inhalte) mit Antwortzeit. Beim Modell gibt es: installierte Ollama-/LM-Studio-Modelle (technische Details im Tooltip), Claude-Modelle mit gerundeten Kosten pro Frage, und bei Ollama Vorschläge passend zum Arbeitsspeicher des Macs mit Befehl zum Kopieren.

So funktioniert es: Passt alles ins Kontextfenster des Modells, liest es das ganze Meeting (bzw. alle Meetings). Sonst sucht FennecNotes per Stichwortsuche (BM25, Wortanfänge zählen mit) die passendsten Abschnitte aus Zusammenfassungen, Notizen und Transkript heraus. Unter jeder Antwort steht, wie viel davon gelesen wurde. Der Claude-Schlüssel liegt im Schlüsselbund.

## Synchronisation

Die Bibliothek ist ein normaler Ordner. Unter *Einstellungen › Speicher & Sync* wählst du, wo er liegt:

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
  Assistant/      Fragen an die Meetings: Modelle (Apple, Ollama, OpenAI-kompatibel, Claude), Suche, Chat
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
- Volltextsuche in Notizen und Transkripten (der Assistent sucht schon per Stichworten, die Meeting-Liste noch nicht)
- Assistent: Bedeutungssuche (Embeddings) zusätzlich zu Stichworten, Unterhaltungen speichern, Datumsangaben wie „letzte Woche“ als Filter
- Direkte Anbindung ohne Sync-Client (Google-Drive-API, WebDAV)

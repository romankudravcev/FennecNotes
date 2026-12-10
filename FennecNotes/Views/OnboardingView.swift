import SwiftUI

/// The welcome tour, shown once on first launch and again from Hilfe › Einführung zeigen:
/// what FennecNotes does, why nothing leaves the Mac, the one download it needs (with the notice
/// about the transfer to the USA, where the user can consent and start it) and how to begin.
struct OnboardingView: View {
    @ObservedObject var models: ModelSetup
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .welcome
    /// Direction of the last step, for the slide.
    @State private var forward = true

    enum Page: Int, CaseIterable {
        case welcome, how, privacy, models, start

        var eyebrow: String {
            switch self {
            case .welcome: return String(localized: "Willkommen")
            case .how: return String(localized: "So funktioniert’s")
            case .privacy: return String(localized: "Privatsphäre")
            case .models: return String(localized: "Sprachmodelle")
            case .start: return String(localized: "Los geht’s")
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                FrameBackground(theme: theme, grain: app.themes.frameGrain)
                hero
                    .id(page)
                    .transition(slide)
            }
            .frame(width: 300)
            .clipped()
            .environment(\.theme, theme.onFrame)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    content
                        .id(page)
                        .transition(slide)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                footer
            }
            .padding(.horizontal, 36)
            .padding(.top, 34)
            .padding(.bottom, 24)
            .background(theme.bgApp)
        }
        .frame(width: 800, height: 560)
        .onAppear { models.refresh() }
        .overlay(alignment: .topTrailing) {
            if page != .start {
                Button("Überspringen") { app.finishOnboarding() }
                    .buttonStyle(.plain)
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
                    .padding(.top, 14).padding(.trailing, 18)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    // MARK: Navigation

    /// New content slides in from the side it comes from; the old one just fades.
    private var slide: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .offset(x: forward ? 36 : -36).combined(with: .opacity),
                           removal: .opacity)
    }

    private func go(to next: Page) {
        forward = next.rawValue >= page.rawValue
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.88)) {
            page = next
        }
    }

    private func step(_ offset: Int) {
        guard let next = Page(rawValue: page.rawValue + offset) else { return }
        go(to: next)
    }

    // MARK: Hero (left)

    @ViewBuilder private var hero: some View {
        switch page {
        case .welcome: WelcomeHero()
        case .how: HowHero()
        case .privacy: PrivacyHero()
        case .models: ModelsHero(state: models.state)
        case .start: StartHero()
        }
    }

    // MARK: Content (right)

    @ViewBuilder private var content: some View {
        switch page {
        case .welcome: WelcomePage(jump: go)
        case .how: HowPage()
        case .privacy: PrivacyPage()
        case .models: ModelsPage(models: models)
        case .start: StartPage(modelsMissing: !models.isDownloading && models.state != .ready)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            PageDots(page: page, select: go)
            Spacer(minLength: 0)
            if page != .welcome {
                Button("Zurück") { step(-1) }
                    .buttonStyle(TourButtonStyle(prominent: false))
            }
            switch page {
            case .models where !models.isDownloading && models.state != .ready:
                Button("Später") { step(1) }
                    .buttonStyle(TourButtonStyle(prominent: false))
                // No default action here: consent is a deliberate click, not Return pressed
                // to get through the tour.
                Button(models.state == .missing ? LocalizedStringKey("Herunterladen") : LocalizedStringKey("Erneut versuchen")) {
                    models.consentAndDownload()
                }
                .buttonStyle(TourButtonStyle(prominent: true))
            case .start:
                Button("Loslegen") { app.finishOnboarding() }
                    .buttonStyle(TourButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            default:
                Button("Weiter") { step(1) }
                    .buttonStyle(TourButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, 16)
    }
}

// MARK: - Pages

/// Eyebrow, title and lead text at the top of every page.
private struct PageHeader: View {
    let eyebrow: String
    let title: LocalizedStringKey
    var lead: LocalizedStringKey?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow).groupLabel(theme.accentText)
            Text(title)
                .font(.display(27))
                .foregroundStyle(theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let lead {
                Text(lead)
                    .font(.inter(14))
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Icon, title and a line or two of text.
private struct FeatureRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.accentText)
                .frame(width: 34, height: 34)
                .background(theme.surfaceAccent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.inter(14, .semibold)).foregroundStyle(theme.text)
                Text(text)
                    .font(.inter(13))
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WelcomePage: View {
    let jump: (OnboardingView.Page) -> Void
    @Environment(\.theme) private var theme

    private let chapters: [(OnboardingView.Page, LocalizedStringKey)] = [
        (.how, "Wie FennecNotes deine Meetings mitschreibt"),
        (.privacy, "Warum alles auf deinem Mac bleibt"),
        (.models, "Ein einmaliger Download, und was dabei passiert"),
        (.start, "Ein paar Einstellungen und Kurzbefehle"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            PageHeader(eyebrow: OnboardingView.Page.welcome.eyebrow,
                       title: "Schön, dass du da bist",
                       lead: "FennecNotes nimmt deine Meetings auf, schreibt live mit, erkennt, wer spricht, und fasst am Ende zusammen. Daneben schreibst du deine eigenen Notizen, so viel oder so wenig du willst.")
            VStack(alignment: .leading, spacing: 4) {
                Text("In einer Minute erklärt").groupLabel(theme.textMuted).padding(.bottom, 6)
                ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                    Button { jump(chapter.0) } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.mono(12, .medium))
                                .foregroundStyle(theme.accentText)
                                .frame(width: 24, height: 24)
                                .background(theme.surfaceAccent, in: Circle())
                            Text(chapter.1).font(.inter(14)).foregroundStyle(theme.text)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct HowPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            PageHeader(eyebrow: OnboardingView.Page.how.eyebrow,
                       title: "Aufnehmen, mitlesen, zusammenfassen")
            VStack(alignment: .leading, spacing: 18) {
                FeatureRow(symbol: "record.circle", title: "Aufnehmen",
                           text: "Sobald Teams oder Slack dein Mikrofon nutzt, startet die Aufnahme nach einem kurzen Countdown. Oder du startest selbst, mit dem Knopf oben rechts oder ⇧⌘R.")
                FeatureRow(symbol: "text.bubble", title: "Mitlesen",
                           text: "Das Transkript läuft live mit. Nach dem Meeting ordnet FennecNotes jede Zeile einer Person zu. Gibst du jemandem einmal einen Namen, wird die Stimme beim nächsten Mal wiedererkannt.")
                FeatureRow(symbol: "sparkles", title: "Zusammenfassen",
                           text: "Apple Intelligence fasst das Meeting zusammen: Überblick, Entscheidungen, Aufgaben und offene Fragen, direkt neben deinen Notizen in Markdown.")
            }
        }
    }
}

private struct PrivacyPage: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(eyebrow: OnboardingView.Page.privacy.eyebrow,
                       title: "Was im Meeting gesagt wird, bleibt auf deinem Mac")
            VStack(alignment: .leading, spacing: 11) {
                FeatureRow(symbol: "cpu", title: "Alles wird lokal berechnet",
                           text: "Transkription und Sprechererkennung laufen auf der Neural Engine, die Zusammenfassung macht Apple Intelligence auf dem Mac. Dafür wird nichts hochgeladen.")
                FeatureRow(symbol: "person.crop.circle.badge.xmark", title: "Kein Konto, kein Server, kein Tracking",
                           text: "Aufnahmen, Transkripte und Notizen gehen an niemanden, auch nicht an den Entwickler.")
                FeatureRow(symbol: "folder", title: "Deine Dateien, dein Ordner",
                           text: "Normale Dateien in einem Ordner. Ob er nur hier liegt oder über iCloud, Google Drive oder Nextcloud synchronisiert wird, entscheidest du.")
                FeatureRow(symbol: "waveform", title: "Der Ton bleibt hier",
                           text: "Aufnahmen werden nicht mitsynchronisiert und nach 7 Tagen gelöscht. Beides lässt sich in den Einstellungen ändern.")
            }
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle").foregroundStyle(theme.accentText)
                Text("Die einzige Internetverbindung der App ist der einmalige Download der Sprachmodelle. Dazu gleich mehr.")
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ModelsPage: View {
    @ObservedObject var models: ModelSetup
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(eyebrow: OnboardingView.Page.models.eyebrow,
                       title: "Einmal laden, dann ohne Internet",
                       lead: "Für Transkription und Sprechererkennung braucht FennecNotes Sprachmodelle, zusammen mehrere hundert MB. Sie werden einmalig von Hugging Face geladen. Inhalte aus der App werden dabei nicht gesendet.")
            switch models.state {
            case .missing:
                TransferNotice()
            case let .failed(message):
                Label("Der Download hat nicht geklappt: \(message)", systemImage: "exclamationmark.triangle.fill")
                    .font(.inter(13))
                    .foregroundStyle(theme.record)
                    .fixedSize(horizontal: false, vertical: true)
                TransferNotice()
            case let .downloading(fraction, step):
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(step).font(.inter(13, .medium)).foregroundStyle(theme.text)
                        Spacer()
                        Text("\(Int((fraction * 100).rounded()))\u{202F}%").font(.mono(12)).foregroundStyle(theme.textMuted)
                    }
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(theme.accent)
                        .animation(.easeOut(duration: 0.3), value: fraction)
                    Text("Du kannst schon weiterklicken, der Download läuft im Hintergrund weiter.")
                        .font(.inter(12))
                        .foregroundStyle(theme.textMuted)
                }
                .padding(16)
                .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            case .ready:
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.accentText)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Die Sprachmodelle sind bereit").font(.inter(14, .semibold)).foregroundStyle(theme.text)
                        Text("Transkription und Sprechererkennung funktionieren ab jetzt ohne Internet.")
                            .font(.inter(13)).foregroundStyle(theme.textSecondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surfaceAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

/// The notice the consent rests on (Art. 49 (1) a GDPR): same wording as the dialog before a download.
private struct TransferNotice: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Hinweis zur Übermittlung in die USA", systemImage: "globe.europe.africa")
                .font(.inter(13, .semibold))
                .foregroundStyle(theme.text)
            Text(ModelDownloadConsent.transferNotice)
                .font(.inter(12))
                .foregroundStyle(theme.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(ModelDownloadConsent.consentNotice)
                .font(.inter(12))
                .foregroundStyle(theme.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Link("Datenschutzerklärung", destination: LegalLinks.privacy)
                .font(.inter(12, .medium))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.border)
        }
    }
}

private struct StartPage: View {
    /// No download yet: say when it will happen.
    let modelsMissing: Bool
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(eyebrow: OnboardingView.Page.start.eyebrow,
                       title: "Bereit für dein erstes Meeting")
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Teams-Meetings automatisch aufnehmen", isOn: $recording.autoRecordTeams)
                Toggle("Slack-Huddles automatisch aufnehmen", isOn: $recording.autoRecordSlack)
                Text("Mit Countdown, den du jederzeit abbrechen kannst. Änderbar unter Einstellungen › Aufnahme.")
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.inter(13))
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                KeyHint(keys: "⇧⌘R", label: "Aufnahme starten")
                KeyHint(keys: "⌘.", label: "Aufnahme stoppen")
                KeyHint(keys: "⌘N", label: "Neue Notiz")
                KeyHint(keys: "⌘K", label: "Meetings fragen")
                KeyHint(keys: "⌘,", label: "Einstellungen")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Beim ersten Aufnehmen fragt macOS, ob FennecNotes dein Mikrofon und den Ton von Teams oder Slack verwenden darf.")
                if modelsMissing {
                    Text("Die Sprachmodelle werden dann vor der ersten Transkription geladen, nach einer kurzen Rückfrage.")
                }
            }
            .font(.inter(12))
            .foregroundStyle(theme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct KeyHint: View {
    let keys: String
    let label: LocalizedStringKey
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            Text(keys)
                .font(.mono(12, .medium))
                .foregroundStyle(theme.text)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.borderStrong)
                }
                .frame(width: 52, alignment: .trailing)
            Text(label).font(.inter(13)).foregroundStyle(theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Footer pieces

private struct PageDots: View {
    let page: OnboardingView.Page
    let select: (OnboardingView.Page) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingView.Page.allCases, id: \.self) { item in
                Button { select(item) } label: {
                    Capsule()
                        .fill(item == page ? theme.accent : theme.borderStrong)
                        .frame(width: item == page ? 20 : 7, height: 7)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.eyebrow)
                .accessibilityLabel("Schritt \(item.rawValue + 1): \(item.eyebrow)")
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: page)
    }
}

private struct TourButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .font(.inter(13, .semibold))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .foregroundStyle(prominent ? theme.onAccent : theme.text)
            .background(prominent ? theme.accent : theme.bgSubtle, in: shape)
            .overlay { if !prominent { shape.strokeBorder(theme.border) } }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Heroes (left, on the gradient)

/// The logo on an accent tile above a waveform that moves like someone talking.
private struct WelcomeHero: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 30) {
            FennecMark()
                .frame(width: 64, height: 64)
                .foregroundStyle(theme.onAccent)
                .frame(width: 116, height: 116)
                .background(theme.accent, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .shadow(color: .black.opacity(theme.isDark ? 0.35 : 0.15), radius: 22, y: 12)
            WaveBars(count: 15)
                .frame(height: 44)
                .foregroundStyle(theme.text.opacity(0.75))
        }
    }
}

/// Capsules that rise and fall in a wave; still with Reduce Motion.
private struct WaveBars: View {
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0.6 : context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 4) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule().frame(width: 4, height: height(i, t))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func height(_ i: Int, _ t: Double) -> CGFloat {
        let envelope = sin(.pi * (Double(i) + 0.5) / Double(count))
        let wave = 0.5 + 0.5 * sin(t * 2.6 + Double(i) * 0.62) * cos(t * 1.1 + Double(i) * 0.25)
        return 6 + 38 * envelope * wave
    }
}

/// The three steps as cards on a line; the highlight walks down them.
private struct HowHero: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let steps: [(String, LocalizedStringKey)] = [("waveform", "Aufnehmen"), ("text.bubble", "Mitlesen"), ("sparkles", "Zusammenfassen")]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.6)) { context in
            let active = reduceMotion ? -1 : Int(context.date.timeIntervalSinceReferenceDate / 1.6) % steps.count
            VStack(spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 {
                        Rectangle().fill(theme.borderStrong).frame(width: 2, height: 22)
                    }
                    HStack(spacing: 12) {
                        Image(systemName: step.0)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(index == active ? theme.onAccent : theme.accentText)
                            .frame(width: 36, height: 36)
                            .background(index == active ? theme.accent : theme.surfaceAccent, in: Circle())
                        Text(step.1).font(.inter(14, .semibold)).foregroundStyle(theme.text)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(width: 210)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(theme.border)
                    }
                    .scaleEffect(index == active ? 1.04 : 1)
                    .shadow(color: .black.opacity(index == active ? 0.14 : 0), radius: 12, y: 6)
                }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: active)
        }
    }
}

/// A shield on frosted glass, and what stays behind it.
private struct PrivacyHero: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 26) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 58, weight: .medium))
                .foregroundStyle(theme.accentText)
                .symbolEffect(.breathe, options: .repeating, isActive: !reduceMotion)
                .frame(width: 140, height: 140)
                .background(theme.surface, in: Circle())
                .overlay { Circle().strokeBorder(theme.border) }
                .shadow(color: .black.opacity(theme.isDark ? 0.3 : 0.1), radius: 20, y: 10)
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach([String(localized: "Audio"), String(localized: "Transkript"), String(localized: "Notizen")], id: \.self) { item in
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                            Text(item).font(.inter(12, .medium))
                        }
                        .foregroundStyle(theme.text)
                        .padding(.horizontal, 9).frame(height: 24)
                        .background(theme.surface, in: Capsule())
                    }
                }
                Text("bleiben auf diesem Mac").font(.inter(12)).foregroundStyle(theme.textMuted)
            }
        }
    }
}

/// A ring that fills while the models download.
private struct ModelsHero: View {
    let state: ModelSetup.State
    @Environment(\.theme) private var theme

    private var fraction: Double {
        switch state {
        case let .downloading(fraction, _): return fraction
        case .ready: return 1
        default: return 0
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle().fill(theme.surface)
                Circle().stroke(theme.borderStrong, lineWidth: 8).padding(4)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(4)
                    .animation(.easeOut(duration: 0.35), value: fraction)
                center
            }
            .frame(width: 150, height: 150)
            .shadow(color: .black.opacity(theme.isDark ? 0.3 : 0.1), radius: 20, y: 10)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "globe.americas.fill").font(.system(size: 11))
                    Text("huggingface.co · USA").font(.inter(12, .medium))
                }
                .foregroundStyle(theme.text)
                .padding(.horizontal, 10).frame(height: 26)
                .background(theme.surface, in: Capsule())
                Text("einmalig · mehrere hundert MB").font(.inter(12)).foregroundStyle(theme.textMuted)
            }
        }
    }

    @ViewBuilder private var center: some View {
        switch state {
        case .missing:
            Image(systemName: "arrow.down")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(theme.accentText)
        case .downloading:
            Text("\(Int((fraction * 100).rounded()))\u{202F}%")
                .font(.mono(24, .medium))
                .foregroundStyle(theme.text)
                .contentTransition(.numericText())
                .animation(.snappy, value: Int(fraction * 100))
        case .ready:
            Image(systemName: "checkmark")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(theme.accentText)
                .transition(.scale.combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(theme.record)
        }
    }
}

/// The record button with rings going out from it, and its shortcut.
private struct StartHero: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 30) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                ZStack {
                    if !reduceMotion {
                        ForEach(0..<2, id: \.self) { ring in
                            let phase = (t / 2.2 + Double(ring) / 2).truncatingRemainder(dividingBy: 1)
                            Circle()
                                .stroke(theme.record, lineWidth: 2)
                                .frame(width: 88, height: 88)
                                .scaleEffect(1 + phase * 0.7)
                                .opacity(0.55 * (1 - phase))
                        }
                    }
                    Circle()
                        .fill(theme.record)
                        .frame(width: 88, height: 88)
                        .shadow(color: theme.record.opacity(0.45), radius: 18, y: 8)
                    Circle()
                        .fill(theme.color("on-record"))
                        .frame(width: 30, height: 30)
                }
                .frame(width: 160, height: 160)
            }
            HStack(spacing: 6) {
                ForEach(["⇧", "⌘", "R"], id: \.self) { key in
                    Text(key)
                        .font(.inter(15, .semibold))
                        .foregroundStyle(theme.text)
                        .frame(width: 34, height: 34)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.borderStrong)
                        }
                        .shadow(color: .black.opacity(0.08), radius: 0, y: 2)
                }
            }
        }
    }
}

import SwiftUI

/// Content of the floating overlay. Always dark (hud-* tokens) so it reads over any app.
/// One card that morphs between states: idle → countdown → pill → expanded → (small square) processing → done.
/// Idle, recording, processing and done are a small circle (32 pt) that opens up to the side on hover.
/// The panel covers the whole screen; the card docks at a corner or the middle of the top or bottom
/// edge, follows the mouse while dragged and springs to the nearest dock when let go.
struct OverlayView: View {
    @ObservedObject var controller: OverlayController
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var spring: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.82)
    }

    /// Coming out of the edge: a little overshoot, like peeking out.
    private var tuckSpring: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.66)
    }

    private var hoverSpring: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    var body: some View {
        let state = controller.state
        let anchor = controller.activeAnchor
        ZStack(alignment: anchor.alignment) {
            Color.clear
            if state != .hidden {
                dockedCard(state, anchor: anchor)
                    .rotationEffect(.degrees(controller.isTucked && !reduceMotion ? anchor.peekTilt : 0))
                    .offset(controller.tuckOffset)
                    .offset(controller.dragOffset)
                    .transition(cardTransition(anchor))
            }
        }
        .padding(OverlayController.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: "overlay")
        .animation(spring, value: state.layoutKey)
        .animation(spring, value: anchor)
        .animation(hoverSpring, value: controller.hovering)
        .animation(tuckSpring, value: controller.isTucked)
        .foregroundStyle(hud("hud-text"))
    }

    /// The card. All small states (idle, recording, processing, done) open up in place on hover.
    private func dockedCard(_ state: OverlayState, anchor: OverlayAnchor) -> some View {
        card(state)
    }

    private func cardTransition(_ anchor: OverlayAnchor) -> AnyTransition {
        if reduceMotion { return .opacity }
        if anchor.isSide {
            // Middle of the left or right edge: slides in from that edge.
            let from: CGFloat = anchor.isLeading ? -28 : 28
            let unit: UnitPoint = anchor.isLeading ? .leading : .trailing
            return .asymmetric(
                insertion: .offset(x: from).combined(with: .scale(scale: 0.88, anchor: unit)).combined(with: .opacity),
                removal: .offset(x: from * 0.65).combined(with: .scale(scale: 0.94, anchor: unit)).combined(with: .opacity))
        }
        let from: CGFloat = anchor.isTop ? -28 : 28
        let unit: UnitPoint = anchor.isTop ? .top : .bottom
        return .asymmetric(
            insertion: .offset(y: from).combined(with: .scale(scale: 0.88, anchor: unit)).combined(with: .opacity),
            removal: .offset(y: from * 0.65).combined(with: .scale(scale: 0.94, anchor: unit)).combined(with: .opacity))
    }

    private func hud(_ token: String) -> Color { theme.color(token) }

    /// The shared card. Its size and corner radius animate as the content changes.
    private func card(_ state: OverlayState) -> some View {
        let isPill: Bool = { if case .pill = state { return true }; return false }()
        // The small states are 32 pt high, open or not: a circle that grows into a capsule.
        let radius: CGFloat = controller.isMini || state == .idle || isPill ? 16 : 18
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack(alignment: .topLeading) {
            content(state)
                .id(controller.isMini ? "mini" : state.layoutKey)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
        }
        .fixedSize()
        .background(shape.fill(hud("hud-bg")))
        .overlay(shape.strokeBorder(hud("hud-border")))
        .clipShape(shape)
        .contentShape(shape)
        // Dragging anywhere on the card is handled by OverlayPanel (buttons and the text field still work).
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("overlay")) } action: { controller.cardFrame = $0 }
    }

    @ViewBuilder
    private func content(_ state: OverlayState) -> some View {
        let open = controller.hovering
        // Docked on the right, the small states open to the left, so what is under the mouse stays put.
        let mirrored = controller.activeAnchor.isTrailing
        switch state {
        case .idle:
            IdleContent(open: open, mirrored: mirrored, tucked: controller.isTucked) { controller.startRecording() }
        case let .countdown(app, seconds):
            CountdownContent(app: app, seconds: seconds, total: max(recording.countdownSeconds, 1))
        case let .rehearsal(seconds):
            RehearsalContent(seconds: seconds) { controller.endRehearsal() }
        case let .pill(since):
            PillContent(controller: controller, since: since, open: open, mirrored: mirrored)
        case let .expanded(since):
            ExpandedContent(controller: controller, since: since, feed: recording.feed)
        case let .processing(text):
            MiniStatus(progress: MiniStatus.progress(from: text), done: false, label: recording.stage.label,
                       open: open, mirrored: mirrored) {
                if let meeting = recording.meeting { controller.openMeeting(meeting) }
            }
        case let .finished(meeting):
            MiniStatus(progress: 1, done: true, label: String(localized: "Fertig · klicken zum Öffnen"),
                       open: open, mirrored: mirrored) { controller.openMeeting(meeting) }
        case .hidden:
            EmptyView()
        }
    }
}

/// After recording: the same small circle, with a ring running round its edge while the work goes on.
/// The ring fills while the transcript is made (when the steps can be counted), spins while it can't,
/// and closes into a check mark when everything is done. Under the mouse it opens to a short step
/// ("Schreibe Transkript …"); the details are in the window. Click opens the meeting.
private struct MiniStatus: View {
    /// 0…1 when known, nil while waiting on something without steps (summary, loading).
    let progress: Double?
    let done: Bool
    let label: String
    let open: Bool
    let mirrored: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if open && mirrored { text }
                circle
                if open && !mirrored { text }
            }
            .padding(.leading, open && mirrored ? 12 : 0)
            .padding(.trailing, open && !mirrored ? 12 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.35), value: done)
        .help(done ? LocalizedStringKey("Meeting öffnen") : "Wird ausgewertet – klicken zum Öffnen")
    }

    private var circle: some View {
        ZStack {
            Circle().stroke(theme.color("hud-surface"), lineWidth: 2)
            ring
            if done {
                DrawnCheckmark(color: theme.color("hud-accent-text"), inset: 9, lineWidth: 2.5)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                AnimatedFennecMark(active: true)
                    .frame(width: 14, height: 14)
                    .foregroundStyle(theme.color("hud-text"))
                    .transition(.opacity)
            }
        }
        // The ring sits right inside the card's edge.
        .padding(2)
        .frame(width: 32, height: 32)
    }

    private var text: some View {
        Text(label)
            .font(.inter(13, .medium))
            .lineLimit(1)
            .fixedSize()
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.25), value: label)
            .transition(reduceMotion ? .opacity
                : .opacity.combined(with: .scale(scale: 0.92, anchor: mirrored ? .trailing : .leading)))
    }

    @ViewBuilder
    private var ring: some View {
        let accent = theme.color("hud-accent-text")
        if done || progress != nil {
            Circle()
                .trim(from: 0, to: done ? 1 : max(0.04, progress ?? 0))
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.5), value: progress)
                .animation(.smooth(duration: 0.5), value: done)
        } else {
            // A short arc going round, at the display's full frame rate.
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.radians(reduceMotion ? 0 : t * 4.2))
            }
        }
    }

    /// Reads "Transkribiere Mikrofon: 3/20" style steps (in the app's language) into overall progress:
    /// the only step that ends in ": n/m". The mic track is the first half of transcribing, the meeting sound the second.
    static func progress(from step: String) -> Double? {
        guard let slash = step.lastIndex(of: "/"),
              let colon = step.lastIndex(of: ":"), colon < slash,
              let done = Double(step[step.index(after: colon)..<slash].trimmingCharacters(in: .whitespaces)),
              let total = Double(step[step.index(after: slash)...].trimmingCharacters(in: .whitespaces)),
              total > 0 else { return nil }
        let part = min(1, done / total)
        return step.contains(String(localized: "Mikrofon")) ? 0.05 + 0.45 * part : 0.5 + 0.45 * part
    }
}

// MARK: - States

private struct CountdownContent: View {
    let app: MeetingApp
    let seconds: Int
    let total: Int
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AnimatedFennecMark(active: true)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(theme.onAccent)
                    .padding(7)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(app.displayName)-Meeting erkannt").font(.inter(14, .semibold))
                    Text("Aufnahme startet automatisch").font(.inter(12)).foregroundStyle(theme.color("hud-muted"))
                }
                Spacer(minLength: 12)
                CountdownRing(seconds: seconds, total: total)
            }
            HStack(spacing: 8) {
                Button("Nicht aufnehmen") { recording.cancelCountdown() }
                    .buttonStyle(HUDButtonStyle(kind: .secondary))
                Button("Jetzt starten") { recording.recordNow() }
                    .buttonStyle(HUDButtonStyle(kind: .accent))
            }
        }
        .padding(16)
        .frame(width: 340)
    }
}

/// "Probelauf" from the settings: looks like the countdown card, records nothing.
private struct RehearsalContent: View {
    let seconds: Int
    let close: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AnimatedFennecMark(active: true)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(theme.onAccent)
                    .padding(7)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Probelauf").font(.inter(14, .semibold))
                    Text("Starte jetzt eine Bildschirmfreigabe: Sehen die anderen dieses Fenster?")
                        .font(.inter(12))
                        .foregroundStyle(theme.color("hud-muted"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                CountdownRing(seconds: seconds, total: OverlayController.rehearsalSeconds)
            }
            HStack(spacing: 8) {
                Text("Es wird nichts aufgenommen.")
                    .font(.inter(12))
                    .foregroundStyle(theme.color("hud-muted"))
                Spacer(minLength: 8)
                Button("Beenden", action: close)
                    .buttonStyle(HUDButtonStyle(kind: .secondary))
            }
        }
        .padding(16)
        .frame(width: 340)
    }
}

/// A ring that drains over the countdown, with the number rolling down inside.
private struct CountdownRing: View {
    let seconds: Int
    let total: Int
    @Environment(\.theme) private var theme
    @State private var progress: CGFloat = 1

    var body: some View {
        ZStack {
            Circle().stroke(theme.color("hud-surface"), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(theme.color("hud-accent-text"), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(seconds)")
                .font(.display(20, .bold))
                .foregroundStyle(theme.color("hud-accent-text"))
                .contentTransition(.numericText(countsDown: true))
                .monospacedDigit()
                .animation(.snappy, value: seconds)
        }
        .frame(width: 44, height: 44)
        .onAppear { drain(to: seconds) }
        .onChange(of: seconds) { _, new in drain(to: new) }
    }

    /// Each second the ring slides linearly to where it will be one second later: a smooth drain.
    private func drain(to remaining: Int) {
        progress = CGFloat(remaining) / CGFloat(total)
        withAnimation(.linear(duration: 1)) {
            progress = CGFloat(max(remaining - 1, 0)) / CGFloat(total)
        }
    }
}

/// Nothing is recorded: a small round button with the logo. Under the mouse it opens to
/// "Aufnahme starten"; a click starts recording with the source last picked in the window.
/// Tucked behind the screen edge, the logo moves forward in the circle (so the ears still show)
/// and now and then an ear twitches.
private struct IdleContent: View {
    let open: Bool
    let mirrored: Bool
    let tucked: Bool
    let start: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Counts the ear twitches; each new value plays one, alternating left and right ear.
    @State private var twitches = 0

    var body: some View {
        Button(action: start) {
            HStack(spacing: 8) {
                if open && mirrored { label }
                mark
                    .frame(width: 16, height: 16)
                    .foregroundStyle(open ? theme.color("hud-text") : theme.color("hud-muted"))
                    .scaleEffect(tucked ? 1.12 : 1)
                    .offset(y: tucked ? -4 : 0)
                if open && !mirrored { label }
            }
            .padding(.horizontal, open ? 11 : 0)
            .frame(minWidth: 32, minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Aufnahme starten")
        // Only while tucked, and only as a short animation every few seconds: nothing runs in between.
        .task(id: tucked) {
            guard tucked, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4.2))
                if Task.isCancelled { break }
                twitches += 1
            }
        }
    }

    private var mark: some View {
        KeyframeAnimator(initialValue: 0.0, trigger: twitches) { angle in
            AnimatedFennecMark(active: false,
                               leftEar: twitches % 2 == 1 ? angle : 0,
                               rightEar: twitches % 2 == 0 ? angle : 0)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(14, duration: 0.11)
                CubicKeyframe(-4, duration: 0.11)
                CubicKeyframe(9, duration: 0.11)
                CubicKeyframe(0, duration: 0.2)
            }
        }
    }

    private var label: some View {
        HStack(spacing: 7) {
            if mirrored { text; dot } else { dot; text }
        }
        .fixedSize()
        .transition(reduceMotion ? .opacity
            : .opacity.combined(with: .scale(scale: 0.92, anchor: mirrored ? .trailing : .leading)))
    }

    private var dot: some View { Circle().fill(theme.record).frame(width: 8, height: 8) }
    private var text: some View { Text("Aufnahme starten").font(.inter(13, .medium)) }
}

/// While recording: the same small circle as idle, but the logo is red and its bars bounce, so it
/// reads as "recording" at a glance. Under the mouse the time, the waveform and the buttons
/// (note, open up, stop) slide out on the side facing the screen; the logo stays under the mouse.
private struct PillContent: View {
    @ObservedObject var controller: OverlayController
    let since: Date
    let open: Bool
    let mirrored: Bool
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            if open && mirrored { controls }
            AnimatedFennecMark(active: true)
                .frame(width: 16, height: 16)
                .foregroundStyle(theme.record)
                .accessibilityLabel("Aufnahme läuft")
            if open && !mirrored { controls }
        }
        .padding(.leading, open ? (mirrored ? 4 : 8) : 0)
        .padding(.trailing, open ? (mirrored ? 8 : 4) : 0)
        .frame(minWidth: 32, minHeight: 32)
        .help("Aufnahme läuft")
    }

    private var timer: some View {
        Text(since, style: .timer)
            .font(.mono(13, .medium))
            .monospacedDigit()
            .frame(minWidth: 40, alignment: mirrored ? .trailing : .leading)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if mirrored { buttons; waveform; timer } else { timer; waveform; buttons }
        }
        .fixedSize()
        .transition(reduceMotion ? .opacity
            : .opacity.combined(with: .scale(scale: 0.92, anchor: mirrored ? .trailing : .leading)))
    }

    private var waveform: some View {
        Waveform(levels: recording.levels, color: theme.color("hud-accent-text"), idle: theme.color("hud-dim"))
            .frame(width: 40, height: 16)
    }

    /// Small buttons, so the open card keeps the height of the closed circle.
    /// Stop sits on the outer end, away from where the mouse came in.
    @ViewBuilder
    private var buttons: some View {
        let note = Button { controller.expanded = true } label: { Image(systemName: "square.and.pencil") }
            .buttonStyle(HUDIconStyle(size: 24)).help("Notiz hinzufügen")
        let expand = Button { controller.expanded = true } label: { Image(systemName: "chevron.down") }
            .buttonStyle(HUDIconStyle(size: 24)).help("Aufklappen")
        let stop = Button { recording.stop() } label: {
            RoundedRectangle(cornerRadius: 2).fill(theme.color("on-record")).frame(width: 8, height: 8)
        }
        .buttonStyle(HUDIconStyle(fill: theme.record, size: 24)).help("Aufnahme stoppen")
        if mirrored { stop; expand; note } else { note; expand; stop }
    }
}

private struct ExpandedContent: View {
    @ObservedObject var controller: OverlayController
    let since: Date
    /// Live lines; observed here only, so the rest of the overlay doesn't redraw with them.
    @ObservedObject var feed: LiveFeed
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func hud(_ token: String) -> Color { theme.color(token) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                PulsingDot(color: theme.record)
                Text(recording.meeting?.info.title ?? String(localized: "Aufnahme")).font(.inter(14, .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Waveform(levels: recording.levels, color: hud("hud-accent-text"), idle: hud("hud-dim"))
                    .frame(width: 34, height: 18)
                Text(since, style: .timer).font(.mono(13)).foregroundStyle(hud("hud-muted")).monospacedDigit()
                Button { controller.expanded = false } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(HUDIconStyle()).help("Zuklappen")
                Button("Stopp") { recording.stop() }
                    .buttonStyle(HUDButtonStyle(kind: .record))
                    .fixedSize()
            }
            .padding(12)
            Rectangle().fill(hud("hud-surface")).frame(height: 1)

            VStack(alignment: .leading, spacing: 8) {
                let lines = Array(feed.liveLines.suffix(3))
                if lines.isEmpty && feed.liveMic.volatile.isEmpty && feed.liveSystem.volatile.isEmpty {
                    HStack(spacing: 8) {
                        TypingDots(color: hud("hud-muted"))
                        Text("Warte auf Sprache …").foregroundStyle(hud("hud-muted"))
                    }
                    .transition(.opacity)
                }
                ForEach(lines) { line in
                    lineView(line.source, OverlayView.tail(line.text, max: 140), dim: false, speaker: line.speaker)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
                if !feed.liveSystem.volatile.isEmpty {
                    lineView(.system, OverlayView.tail(feed.liveSystem.volatile, max: 120), dim: true)
                        .transition(.opacity)
                }
                if !feed.liveMic.volatile.isEmpty {
                    lineView(.mic, OverlayView.tail(feed.liveMic.volatile, max: 120), dim: true)
                        .transition(.opacity)
                }
            }
            .font(.inter(13))
            .padding(12)
            .frame(width: 400, height: 150, alignment: .bottomLeading)
            .clipped()
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: feed.liveLines.last?.id)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: feed.liveLines.map(\.speaker))

            QuickNoteField(controller: controller)
                .padding(.horizontal, 12).padding(.bottom, 12)

            Rectangle().fill(hud("hud-surface")).frame(height: 1)
            HStack {
                Text(sourceLabel).font(.inter(12)).foregroundStyle(hud("hud-muted"))
                Spacer()
                Button("Hauptfenster öffnen") { if let m = recording.meeting { controller.openMeeting(m) } }
                    .buttonStyle(.plain).font(.inter(12, .medium)).foregroundStyle(hud("hud-accent-text"))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .frame(width: 400)
    }

    private var sourceLabel: String {
        switch recording.meeting?.info.source {
        case "teams": return "Microsoft Teams"
        case "slack": return "Slack Huddle"
        default: return String(localized: "Mikrofon")
        }
    }

    private func lineView(_ source: TrackSource, _ text: String, dim: Bool, speaker: LiveSpeaker? = nil) -> some View {
        // A recognised voice shows its name; a rough match gets a question mark.
        let label = source == .mic ? LanguageRegistry.fallback.meLabel
            : speaker.map { $0.sure ? $0.name : $0.name + "?" } ?? "Meeting"
        let color = source == .mic ? hud("hud-speaker-me") : hud("hud-speaker-2")
        return (Text(label + "  ").font(.inter(13, .semibold)).foregroundColor(color)
                + Text(text).foregroundColor(dim ? hud("hud-dim") : hud("hud-text")))
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProcessingContent: View {
    let title: String
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AnimatedFennecMark(active: true)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(theme.onAccent)
                    .padding(7)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.inter(14, .semibold)).lineLimit(1)
                    Text(text)
                        .font(.inter(12)).foregroundStyle(theme.color("hud-muted")).lineLimit(1)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.25), value: text)
                }
            }
            IndeterminateBar(color: theme.color("hud-accent-text"), track: theme.color("hud-surface"))
                .frame(height: 3)
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }
}

private struct FinishedContent: View {
    @ObservedObject var controller: OverlayController
    let meeting: MeetingRef
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                DrawnCheckmark(color: theme.onAccent)
                    .frame(width: 36, height: 36)
                    .background(theme.accent, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(meeting.info.title) gespeichert").font(.inter(14, .semibold)).lineLimit(1)
                    Text("Transkript und Zusammenfassung sind fertig.").font(.inter(12)).foregroundStyle(theme.color("hud-muted"))
                }
            }
            HStack(spacing: 8) {
                Button("Öffnen") { controller.openMeeting(meeting) }.buttonStyle(HUDButtonStyle(kind: .accent))
                Button("Später") { controller.dismissFinished() }.buttonStyle(HUDButtonStyle(kind: .secondary))
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }
}

// MARK: - Animated pieces

/// The logo with its three bars bouncing like an equalizer. Ears stay still.
struct AnimatedFennecMark: View {
    var active: Bool
    /// Extra tilt of each ear outwards, in degrees (ear twitch).
    var leftEar: Double = 0
    var rightEar: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !active || reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let animate = active && !reduceMotion
            Canvas { context, size in
                let s = min(size.width, size.height) / 64
                func pill(_ x: Double, _ y: Double, _ w: Double, _ h: Double, angle: Double = 0) {
                    var path = Path(roundedRect: CGRect(x: x * s, y: y * s, width: w * s, height: h * s), cornerRadius: w * s / 2)
                    if angle != 0 {
                        let cx = (x + w / 2) * s, cy = (y + h / 2) * s
                        path = path.applying(CGAffineTransform(translationX: -cx, y: -cy)
                            .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
                            .concatenating(CGAffineTransform(translationX: cx, y: cy)))
                    }
                    context.fill(path, with: .foreground)
                }
                pill(13, 5, 11, 30, angle: -16 - leftEar)
                pill(40, 5, 11, 30, angle: 16 + rightEar)
                // Bars bounce around their centre line (y = 50); at rest they match the static logo.
                let bars: [(x: Double, base: Double, phase: Double)] = [(18, 12, 0), (28.5, 22, 1.7), (39, 12, 3.1)]
                for bar in bars {
                    let factor = animate ? 0.55 + 0.6 * abs(sin(t * 4.2 + bar.phase)) : 1
                    let h = max(6, bar.base * factor)
                    pill(bar.x, 50 - h / 2, 7, h)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("FennecNotes")
    }
}

/// Recording dot with a soft ring pulsing outwards.
private struct PulsingDot: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .stroke(color, lineWidth: 2)
                    .scaleEffect(pulse ? 2.4 : 1)
                    .opacity(pulse ? 0 : 0.7)
            }
            Circle().fill(color)
        }
        .frame(width: 10, height: 10)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

/// Live waveform: bars follow the current loudness with a gentle travelling wave.
private struct Waveform: View {
    @ObservedObject var levels: LiveLevels
    let color: Color
    let idle: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let count = 7

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let loud = CGFloat(min(1, max(levels.mic, levels.system) * 7))
            GeometryReader { geo in
                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<count, id: \.self) { i in
                        let wave = reduceMotion ? 0.6 : 0.45 + 0.55 * abs(sin(t * 7 + Double(i) * 0.9))
                        Capsule()
                            .fill(loud > 0.08 ? color : idle)
                            .frame(width: 3, height: max(3, geo.size.height * (0.18 + 0.82 * loud * CGFloat(wave))))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .animation(.easeOut(duration: 0.12), value: max(levels.mic, levels.system))
    }
}

/// Three dots bouncing in turn ("waiting for speech").
private struct TypingDots: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(color).frame(width: 4, height: 4)
                        .offset(y: reduceMotion ? 0 : -3 * max(0, sin(t * 6 - Double(i) * 0.8)))
                }
            }
        }
        .frame(height: 10)
    }
}

/// A short bar sliding back and forth while processing.
private struct IndeterminateBar: View {
    let color: Color
    let track: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let width = geo.size.width * 0.32
                let x = (geo.size.width - width) * (0.5 + 0.5 * sin(t * 2.2))
                ZStack(alignment: .leading) {
                    Capsule().fill(track)
                    Capsule().fill(color).frame(width: width).offset(x: reduceMotion ? 0 : x)
                }
            }
        }
    }
}

/// A check mark that draws itself.
private struct DrawnCheckmark: View {
    let color: Color
    var inset: CGFloat = 10
    var lineWidth: CGFloat = 3
    @State private var progress: CGFloat = 0

    var body: some View {
        CheckShape()
            .trim(from: 0, to: progress)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .padding(inset)
            .onAppear {
                withAnimation(.easeOut(duration: 0.45).delay(0.15)) { progress = 1 }
            }
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.1))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
        return p
    }
}

// MARK: - Controls

private struct QuickNoteField: View {
    @ObservedObject var controller: OverlayController
    @Environment(\.theme) private var theme
    @State private var text = ""
    @State private var saved: String?
    @State private var savedPulse = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(saved.map { String(localized: "Gespeichert: \($0)") } ?? String(localized: "Schnelle Notiz, wird mit Zeitstempel eingefügt"))
                .font(.inter(12))
                .foregroundStyle(saved == nil ? theme.color("hud-muted") : theme.color("hud-accent-text"))
                .lineLimit(1)
                .contentTransition(.opacity)
            HStack(spacing: 6) {
                TextField("z. B. Release-Termin prüfen", text: $text)
                    .textFieldStyle(.plain)
                    .font(.inter(13))
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(theme.color("hud-field"), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(focused ? theme.color("hud-accent-text").opacity(0.7) : theme.color("hud-border"), lineWidth: focused ? 1.5 : 1))
                    .focused($focused)
                    .onSubmit(save)
                    .animation(.easeOut(duration: 0.15), value: focused)
                Button("Sichern", action: save)
                    .buttonStyle(HUDButtonStyle(kind: .secondary))
                    .frame(width: 92)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .scaleEffect(savedPulse ? 1.02 : 1)
        }
        .onAppear { focused = true }
    }

    private func save() {
        let note = text.trimmingCharacters(in: .whitespaces)
        guard !note.isEmpty else { return }
        controller.addQuickNote(note)
        text = ""
        withAnimation(.easeOut(duration: 0.2)) { saved = note }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) { savedPulse = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { savedPulse = false }
        }
    }
}

/// Buttons in the overlay: lift slightly on hover, press in on click.
struct HUDButtonStyle: ButtonStyle {
    enum Kind { case accent, secondary, record }
    var kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        HUDButtonBody(kind: kind, configuration: configuration)
    }
}

private struct HUDButtonBody: View {
    let kind: HUDButtonStyle.Kind
    let configuration: ButtonStyleConfiguration
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let radius: CGFloat = kind == .record ? 15 : 9
        configuration.label
            .font(.inter(13, kind == .secondary ? .regular : .semibold))
            .padding(.horizontal, 12)
            .frame(maxWidth: kind == .record ? nil : .infinity)
            .frame(height: 30)
            .foregroundStyle(kind == .accent ? theme.onAccent : kind == .record ? theme.color("on-record") : theme.color("hud-text"))
            .background(background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(kind == .secondary ? theme.color("hud-border-strong") : .clear))
            .brightness(hovering && isEnabled ? 0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.96 : (hovering && isEnabled ? 1.02 : 1))
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }

    private var background: Color {
        switch kind {
        case .accent: return theme.accent
        case .record: return theme.record
        case .secondary: return hovering ? theme.color("hud-surface") : .clear
        }
    }
}

private struct HUDIconStyle: ButtonStyle {
    var fill: Color?
    var size: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        HUDIconBody(fill: fill, size: size, configuration: configuration)
    }
}

private struct HUDIconBody: View {
    let fill: Color?
    let size: CGFloat
    let configuration: ButtonStyleConfiguration
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: size < 30 ? 10.5 : 12, weight: .semibold))
            .foregroundStyle(theme.color("hud-text"))
            .frame(width: size, height: size)
            .background(fill ?? (hovering ? theme.color("hud-border") : theme.color("hud-surface")), in: Circle())
            .scaleEffect(configuration.isPressed ? 0.9 : (hovering ? 1.08 : 1))
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }
}

extension OverlayView {
    /// The end of a long text, cut at a word boundary ("… beachten Sie meine Testnachricht").
    static func tail(_ text: String, max: Int) -> String {
        guard text.count > max else { return text }
        let cut = text.suffix(max)
        if let space = cut.firstIndex(of: " ") { return "… " + cut[cut.index(after: space)...] }
        return "… " + cut
    }
}

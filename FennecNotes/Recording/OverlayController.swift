import AppKit
import Combine
import SwiftUI

/// A floating panel that never takes focus and stays above every app, every Space and full-screen apps.
/// It covers the whole usable area of one screen and is transparent, so SwiftUI can move and morph the
/// card anywhere on it (dragging, snapping, sliding to a corner are all plain SwiftUI animations).
/// Clicks outside the visible card fall through to the apps below.
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovableByWindowBackground = false   // dragging is handled by the card itself
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        ignoresMouseEvents = true
        // Ask macOS to leave the overlay out of screen sharing and recordings.
        sharingType = .none
    }

    // Lets the quick-note field receive typing without activating the whole app.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // MARK: Dragging
    //
    // The card is dragged here rather than with a SwiftUI gesture: most of the card is buttons, and a
    // button holds on to the mouse until it is let go, so the card only jumped after the drag.
    // A press is held back until the mouse either moves (then it drags the card and the press never
    // reaches the buttons) or is let go without moving (then press and release go through as a click).

    /// Translation since the press in SwiftUI's orientation (y grows downwards); `ended` on release.
    var onDrag: ((CGSize, _ ended: Bool) -> Void)?
    /// A press is being held back or the card is being dragged.
    private(set) var isTracking = false
    private var pressed: NSEvent?
    private var pressLocation: NSPoint = .zero
    private var dragging = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where !isTextInput(at: event.locationInWindow):
            pressed = event
            pressLocation = NSEvent.mouseLocation
            dragging = false
            isTracking = true
        case .leftMouseDragged where isTracking:
            let translation = translationSincePress()
            if !dragging, hypot(translation.width, translation.height) >= 3 { dragging = true }
            if dragging { onDrag?(translation, false) }
        case .leftMouseUp where isTracking:
            if dragging {
                onDrag?(translationSincePress(), true)
            } else if let pressed {
                super.sendEvent(pressed)
                super.sendEvent(event)
            }
            pressed = nil
            dragging = false
            isTracking = false
        default:
            super.sendEvent(event)
        }
    }

    private func translationSincePress() -> CGSize {
        let now = NSEvent.mouseLocation
        return CGSize(width: now.x - pressLocation.x, height: pressLocation.y - now.y)
    }

    /// Text fields keep their own mouse handling (placing the cursor, selecting by dragging).
    private func isTextInput(at point: NSPoint) -> Bool {
        var view = contentView?.hitTest(point)
        while let current = view {
            if current is NSText || current is NSTextField { return true }
            view = current.superview
        }
        return false
    }
}

/// Where the card docks: the four corners and the middle of each edge.
enum OverlayAnchor: String, CaseIterable {
    case topLeading, top, topTrailing, leading, trailing, bottomLeading, bottom, bottomTrailing

    var alignment: Alignment {
        switch self {
        case .topLeading: return .topLeading
        case .top: return .top
        case .topTrailing: return .topTrailing
        case .leading: return .leading
        case .trailing: return .trailing
        case .bottomLeading: return .bottomLeading
        case .bottom: return .bottom
        case .bottomTrailing: return .bottomTrailing
        }
    }

    var isTop: Bool { [.topLeading, .top, .topTrailing].contains(self) }
    var isBottom: Bool { [.bottomLeading, .bottom, .bottomTrailing].contains(self) }
    /// Middle of the left or right edge.
    var isSide: Bool { self == .leading || self == .trailing }
    var isLeading: Bool { [.topLeading, .leading, .bottomLeading].contains(self) }
    var isTrailing: Bool { [.topTrailing, .trailing, .bottomTrailing].contains(self) }

    /// While tucked away the head is tilted so its ears lean towards the screen, like peeking
    /// round the edge (degrees, clockwise). At the top edge it hangs down, almost upside down.
    var peekTilt: Double {
        switch self {
        case .trailing: return -55
        case .leading: return 55
        case .topTrailing: return -123
        case .topLeading: return 123
        case .top: return 170
        case .bottomTrailing: return -32
        case .bottomLeading: return 32
        case .bottom: return -11
        }
    }

    /// Centre of a card of `card` size docked here, in a canvas of `canvas` size (top-left origin).
    func cardCenter(canvas: CGSize, card: CGSize, margin: CGFloat) -> CGPoint {
        let x: CGFloat = isLeading ? margin + card.width / 2
            : isTrailing ? canvas.width - margin - card.width / 2
            : canvas.width / 2
        let y: CGFloat = isTop ? margin + card.height / 2
            : isBottom ? canvas.height - margin - card.height / 2
            : canvas.height / 2
        return CGPoint(x: x, y: y)
    }
}

/// What the overlay currently shows. Drives the animated transitions.
enum OverlayState: Equatable {
    case hidden
    /// Nothing going on: a small button to start a recording, always at hand.
    case idle
    case countdown(MeetingApp, Int)
    /// "Probelauf" from the settings: the countdown card without a meeting, to try screen sharing.
    case rehearsal(Int)
    case pill(Date)
    case expanded(Date)
    case processing(String)
    case finished(MeetingRef)

    /// Changes only when the card's layout changes (not every countdown second).
    var layoutKey: String {
        switch self {
        case .hidden: return "hidden"
        case .idle: return "idle"
        case .countdown, .rehearsal: return "countdown"
        case .pill: return "pill"
        case .expanded: return "expanded"
        case .processing: return "processing"
        case .finished: return "finished"
        }
    }
}

/// Shows the overlay while it is turned on: a small start button when idle, then countdown,
/// recording, processing and done. Small by default; it opens up while the mouse is over it.
@MainActor
final class OverlayController: ObservableObject {
    @Published var expanded = false
    @Published var finished: MeetingRef?
    /// Seconds left of a rehearsal ("Probelauf" in the settings); nil when none runs.
    @Published private(set) var rehearsal: Int?
    /// Length of a rehearsal: long enough to start a screen share and look.
    static let rehearsalSeconds = 20
    private var rehearsalTimer: Timer?
    /// The card's frame inside the panel (top-left origin), reported by the view. Used for click-through.
    var cardFrame: CGRect = .zero
    /// Where the recording card docks (moved by dragging; magnetic to corners and top/bottom middle).
    @Published private(set) var anchor = OverlayAnchor(rawValue: UserDefaults.standard.string(forKey: "overlayAnchor") ?? "") ?? .topTrailing
    /// Where the small status square docks after recording; top right unless dragged elsewhere.
    @Published private(set) var miniAnchor = OverlayAnchor(rawValue: UserDefaults.standard.string(forKey: "overlayMiniAnchor") ?? "") ?? .topTrailing
    /// The mouse is over the card (or just left it): the small states open up to show more.
    @Published private(set) var hovering = false
    private var collapseWork: DispatchWorkItem?
    /// The mouse is close to where the card docks: a tucked-away idle card comes out.
    @Published private(set) var near = false
    /// How far the card is dragged away from its dock right now.
    @Published private(set) var dragOffset: CGSize = .zero
    /// Gap between the card and the screen edge.
    static let margin: CGFloat = 14
    /// Within this distance of a dock the card is pulled towards it while dragging.
    private static let magnetRadius: CGFloat = 110
    /// Size of the small circle (idle, recording, processing).
    static let circle: CGFloat = 32
    /// How much of the tucked-away circle stays on screen: at an edge, and in a corner (both ways).
    private static let peekEdge: CGFloat = 14
    private static let peekCorner: CGFloat = 18
    /// The mouse comes this close to the dock: out it comes. It goes back in only once the mouse is
    /// a bit further away, so it doesn't flicker at the boundary.
    private static let nearRadius: CGFloat = 60
    private static let farRadius: CGFloat = 90

    /// Idle and nothing near: the circle hides mostly behind the screen edge (or in the corner),
    /// with a bit left showing so you know where to go. Recording, countdown and processing stay out.
    var isTucked: Bool {
        state == .idle && !near && !hovering && dragOffset == .zero && panel?.isTracking != true
    }

    /// How far the tucked-away circle is pushed out of the screen, towards its dock's edge or corner.
    var tuckOffset: CGSize {
        guard isTucked else { return .zero }
        let anchor = activeAnchor
        let corner = (anchor.isLeading || anchor.isTrailing) && (anchor.isTop || anchor.isBottom)
        let shift = Self.margin + Self.circle - (corner ? Self.peekCorner : Self.peekEdge)
        return CGSize(width: anchor.isLeading ? -shift : anchor.isTrailing ? shift : 0,
                      height: anchor.isTop ? -shift : anchor.isBottom ? shift : 0)
    }

    /// After recording the overlay shrinks to a small square (processing, then done).
    var isMini: Bool {
        switch state {
        case .processing, .finished: return true
        default: return false
        }
    }

    var activeAnchor: OverlayAnchor { isMini ? miniAnchor : anchor }
    @Published var enabled = UserDefaults.standard.object(forKey: "overlayEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "overlayEnabled"); update() }
    }

    private let app: AppState
    private var panel: OverlayPanel?
    private var cancellables: Set<AnyCancellable> = []
    private var finishedTimer: Timer?
    private var hideWork: DispatchWorkItem?
    private var lastMeeting: MeetingRef?
    private var mouseMonitors: [Any] = []
    private var screenObserver: Any?

    init(app: AppState) {
        self.app = app
        app.recording.$phase
            .removeDuplicates()
            .sink { [weak self] phase in
                guard let self else { return }
                if case .recording = phase { self.lastMeeting = self.app.recording.meeting }
                // A real meeting replaces a rehearsal.
                if case .idle = phase {} else if self.rehearsal != nil { self.endRehearsal() }
                if case .idle = phase, let meeting = self.lastMeeting, self.panel?.isVisible == true {
                    self.lastMeeting = nil
                    self.showFinished(meeting)
                }
                DispatchQueue.main.async { self.update() }
            }
            .store(in: &cancellables)
    }

    var state: OverlayState {
        guard enabled else { return .hidden }
        if let finished { return .finished(finished) }
        if let rehearsal, case .idle = app.recording.phase { return .rehearsal(rehearsal) }
        switch app.recording.phase {
        case .idle: return .idle
        case let .countdown(app, seconds): return .countdown(app, seconds)
        case let .recording(_, since): return expanded ? .expanded(since) : .pill(since)
        case let .processing(text): return .processing(text)
        }
    }

    func update() {
        if state != .hidden { show() } else { hide() }
    }

    private func show() {
        hideWork?.cancel()
        if panel == nil {
            let panel = OverlayPanel()
            let root = ThemedRoot(app: app) { OverlayView(controller: self) }
            let host = NSHostingView(rootView: root)
            host.autoresizingMask = [.width, .height]
            panel.contentView = host
            panel.onDrag = { [weak self] translation, ended in
                guard let self else { return }
                if ended { self.dragEnded(translation: translation) } else { self.dragChanged(translation: translation) }
            }
            self.panel = panel
            startMouseTracking()
            // Screens added, removed or resized: cover the new usable area.
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let panel = self.panel, let frame = self.targetScreen?.visibleFrame else { return }
                    panel.setFrame(frame, display: true)
                }
            }
        }
        if let panel, let frame = targetScreen?.visibleFrame, panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        panel?.orderFrontRegardless()
        objectWillChange.send()
    }

    /// Lets the exit animation play before the panel goes away.
    private func hide() {
        expanded = false
        objectWillChange.send()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .hidden else { return }
            self.panel?.orderOut(nil)
            self.panel?.ignoresMouseEvents = true
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    // MARK: Dragging and docking

    /// The screen the overlay lives on: the one it was last dragged to, else the main screen.
    private var targetScreen: NSScreen? {
        let saved = UserDefaults.standard.string(forKey: "overlayScreen")
        return NSScreen.screens.first { $0.localizedName == saved } ?? NSScreen.main
    }

    private var canvasSize: CGSize { panel?.frame.size ?? .zero }

    /// The card follows the mouse; near a dock it is pulled in, like a magnet.
    func dragChanged(translation: CGSize) {
        let card = cardFrame.size
        let canvas = canvasSize
        guard card.width > 0, canvas.width > 0 else { dragOffset = translation; return }
        let base = activeAnchor.cardCenter(canvas: canvas, card: card, margin: Self.margin)
        let raw = CGPoint(x: base.x + translation.width, y: base.y + translation.height)
        var point = raw
        if let near = nearestDock(to: raw, card: card, canvas: canvas), near.distance < Self.magnetRadius {
            let pull = 0.55 * (1 - near.distance / Self.magnetRadius)
            point.x += (near.point.x - raw.x) * pull
            point.y += (near.point.y - raw.y) * pull
        }
        dragOffset = CGSize(width: point.x - base.x, height: point.y - base.y)
    }

    /// Lets go: the card springs to the nearest dock. Dropped on another screen, the overlay moves there.
    func dragEnded(translation: CGSize) {
        let card = cardFrame.size
        var canvas = canvasSize
        var raw = activeAnchor.cardCenter(canvas: canvas, card: card, margin: Self.margin)
        raw.x += translation.width
        raw.y += translation.height

        let mouse = NSEvent.mouseLocation
        if let panel, !panel.frame.contains(mouse),
           let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            UserDefaults.standard.set(screen.localizedName, forKey: "overlayScreen")
            panel.setFrame(screen.visibleFrame, display: true)
            canvas = screen.visibleFrame.size
            raw = CGPoint(x: mouse.x - screen.visibleFrame.minX, y: screen.visibleFrame.maxY - mouse.y)
        }

        let target = nearestDock(to: raw, card: card, canvas: canvas)?.anchor ?? activeAnchor
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
            if isMini {
                miniAnchor = target
                UserDefaults.standard.set(target.rawValue, forKey: "overlayMiniAnchor")
            } else {
                anchor = target
                UserDefaults.standard.set(target.rawValue, forKey: "overlayAnchor")
            }
            dragOffset = .zero
        }
    }

    private func nearestDock(to point: CGPoint, card: CGSize, canvas: CGSize) -> (anchor: OverlayAnchor, point: CGPoint, distance: CGFloat)? {
        OverlayAnchor.allCases
            .map { anchor -> (OverlayAnchor, CGPoint, CGFloat) in
                let p = anchor.cardCenter(canvas: canvas, card: card, margin: Self.margin)
                return (anchor, p, hypot(p.x - point.x, p.y - point.y))
            }
            .min { $0.2 < $1.2 }
            .map { (anchor: $0.0, point: $0.1, distance: $0.2) }
    }

    /// The panel only takes clicks while the mouse is over the card; elsewhere they reach the apps below.
    private func startMouseTracking() {
        let handler: (NSEvent?) -> Void = { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            // While pressed or dragged the panel keeps the mouse, even if the magnet pulls the card
            // a little away from it; otherwise the release would go to the app below.
            if panel.isTracking { return }
            let mouse = NSEvent.mouseLocation
            let local = NSPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
            let inside = self.cardFrame.insetBy(dx: -6, dy: -6).contains(local)
            if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
            self.setHovering(inside)
            self.updateNear(local)
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { handler($0) }) { mouseMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) { mouseMonitors.append(local) }
    }

    /// Opens at once; closes a moment after the mouse leaves, so a quick pass over the edge doesn't flicker.
    private func setHovering(_ inside: Bool) {
        if inside {
            collapseWork?.cancel()
            collapseWork = nil
            if !hovering { hovering = true }
        } else if hovering, collapseWork == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.collapseWork = nil
                self.hovering = false
            }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    /// Near means: within reach of where the card sits when it is out (not where it hides).
    private func updateNear(_ point: NSPoint) {
        let size = cardFrame.size == .zero ? CGSize(width: Self.circle, height: Self.circle) : cardFrame.size
        let center = activeAnchor.cardCenter(canvas: canvasSize, card: size, margin: Self.margin)
        let dock = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        let radius = near ? Self.farRadius : Self.nearRadius
        let isNear = dock.insetBy(dx: -radius, dy: -radius).contains(point)
        if isNear != near { near = isNear }
    }

    /// The start button of the idle overlay: same source as picked at the record button in the window.
    func startRecording() {
        app.recording.startWithSavedSource()
    }

    private func showFinished(_ meeting: MeetingRef) {
        finished = meeting
        expanded = false
        finishedTimer?.invalidate()
        finishedTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.dismissFinished() }
        }
        update()
    }

    // MARK: Rehearsal

    /// Shows the countdown card for a while, so the user can check whether their screen
    /// sharing app leaves it out. Nothing is recorded.
    func startRehearsal() {
        guard enabled, case .idle = app.recording.phase else { return }
        finished = nil
        rehearsal = Self.rehearsalSeconds
        rehearsalTimer?.invalidate()
        rehearsalTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickRehearsal() }
        }
        update()
    }

    private func tickRehearsal() {
        guard let left = rehearsal else { return }
        if left <= 1 { endRehearsal() } else { rehearsal = left - 1 }
    }

    func endRehearsal() {
        rehearsalTimer?.invalidate()
        rehearsalTimer = nil
        guard rehearsal != nil else { return }
        rehearsal = nil
        update()
    }

    func dismissFinished() {
        finished = nil
        update()
    }

    func openMeeting(_ meeting: MeetingRef) {
        app.selectedMeetingID = meeting.url
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true || $0.title == "FennecNotes" }?.makeKeyAndOrderFront(nil)
        dismissFinished()
    }

    func addQuickNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let meeting = app.recording.meeting else { return }
        let seconds: Double
        if case .recording(_, let since) = app.recording.phase { seconds = Date().timeIntervalSince(since) } else { seconds = 0 }
        app.document(for: meeting).appendQuickNote(trimmed, at: seconds)
    }
}

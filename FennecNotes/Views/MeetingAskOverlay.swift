import SwiftUI

/// The AI in a note: a round button in the notes' bottom right corner. A click (or ⌘J) opens a
/// small window above it with the questions about this meeting; the notes stay visible and
/// editable next to it. Closes with the button, the × or esc. The conversation is kept.
struct MeetingAskOverlay: View {
    @ObservedObject var document: MeetingDocument
    @ObservedObject var chat: AssistantChat
    @Binding var open: Bool
    /// Size of the notes area it sits in; the window never gets taller or wider than that allows.
    var available: CGSize
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.82)
    private static let inset: CGFloat = 18

    var body: some View {
        // Only as big as the button and the window: the rest of the notes keeps its clicks.
        VStack(alignment: .trailing, spacing: 12) {
            if open {
                card
                    .frame(width: max(260, min(400, available.width - 2 * Self.inset)),
                           height: max(220, min(chat.entries.isEmpty ? 430 : 600,
                                                available.height - AskBubble.size - 12 - 2 * Self.inset)))
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
            }
            AskBubble(chat: chat, open: open) { toggle() }
        }
        .padding(Self.inset)
        .animation(Self.spring, value: chat.entries.isEmpty)
    }

    private func toggle() {
        withAnimation(Self.spring) { open.toggle() }
    }

    private var card: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.accentText)
                Text("Fragen")
                    .font(.display(15))
                    .foregroundStyle(theme.text)
                Spacer(minLength: 4)
                ChatResetButton(chat: chat)
                Button { toggle() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Schließen (esc)")
            }
            .padding(.leading, 16).padding(.trailing, 10).padding(.top, 10).padding(.bottom, 4)

            AssistantPane(document: document, chat: chat, autofocus: true)
                .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 14)
        }
        .background(theme.bgApp, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(theme.border))
        .compositingGroup()
        .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.16), radius: 24, y: 10)
    }
}

/// The round AI button. Shows sparkles, or × while its window is open; a ring runs around it
/// while an answer is coming in, and a dot says there is a conversation behind it.
private struct AskBubble: View {
    @ObservedObject var chat: AssistantChat
    let open: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    static let size: CGFloat = 44

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(theme.accent)
                Image(systemName: open ? "xmark" : "sparkles")
                    .font(.system(size: open ? 14 : 17, weight: .semibold))
                    .foregroundStyle(theme.onAccent)
                    .contentTransition(.symbolEffect(.replace))
                if chat.isResponding && !open {
                    SpinningRing(color: theme.onAccent)
                        .padding(3)
                }
            }
            .frame(width: Self.size, height: Self.size)
            .overlay(alignment: .topTrailing) {
                if !open && !chat.entries.isEmpty && !chat.isResponding {
                    Circle()
                        .fill(theme.onAccent)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(theme.accent, lineWidth: 2))
                        .offset(x: 1, y: -1)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .scaleEffect(hovering ? 1.07 : 1)
            .shadow(color: .black.opacity(theme.isDark ? 0.35 : 0.18), radius: hovering ? 12 : 8, y: 4)
            .contentShape(Circle())
        }
        .buttonStyle(BubblePressStyle())
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .help(open ? Text("Schließen (esc)") : Text("Fragen zu diesem Meeting (⌘J)"))
        .accessibilityLabel(Text("Fragen zu diesem Meeting"))
    }
}

/// A short arc going round and round: an answer is on its way.
private struct SpinningRing: View {
    let color: Color
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}

private struct BubblePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

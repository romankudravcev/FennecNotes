import SwiftUI

/// The AI in a note: a glowing orb in the notes' bottom right corner. A click (or ⌘J) opens a
/// window above it with the questions about this meeting; the notes stay visible and editable
/// next to it. Closes with the orb, the × or esc. Conversations are kept, earlier ones are in the
/// history (clock button).
struct MeetingAskOverlay: View {
    @ObservedObject var document: MeetingDocument
    @ObservedObject var chat: AssistantChat
    @Binding var open: Bool
    /// Size of the notes area it sits in; the window never gets taller or wider than that allows.
    var available: CGSize
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The bigger window: wider and as tall as the notes allow.
    @AppStorage("askWindowLarge") private var large = false

    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.8)
    private static let inset: CGFloat = 20
    private static let gap: CGFloat = 14

    private var cardWidth: CGFloat {
        min(large ? 620 : 460, available.width - 2 * Self.inset)
    }

    private var cardHeight: CGFloat {
        let room = available.height - AskOrbButton.size - Self.gap - 2 * Self.inset
        let wanted: CGFloat = large ? .infinity : (chat.entries.isEmpty ? 520 : 660)
        return max(260, min(wanted, room))
    }

    var body: some View {
        // Only as big as the orb and the window: the rest of the notes keeps its clicks.
        VStack(alignment: .trailing, spacing: Self.gap) {
            if open && available.width > 300 {
                card
                    .frame(width: max(280, cardWidth), height: cardHeight)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.6, anchor: .bottomTrailing)
                                    .combined(with: .opacity)
                                    .combined(with: .offset(y: 12)))
            }
            AskOrbButton(chat: chat, open: open) { toggle() }
        }
        .padding(Self.inset)
        .animation(Self.spring, value: chat.entries.isEmpty)
        .animation(Self.spring, value: large)
    }

    private func toggle() {
        withAnimation(Self.spring) { open.toggle() }
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(spacing: 0) {
            header
            AssistantPane(document: document, chat: chat, autofocus: true)
                .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .background {
            ZStack(alignment: .top) {
                theme.bgApp
                AIGlow(height: 220)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)))
        .background {
            // Shadow and a faint colored halo from a shape behind the card, not from its text.
            shape.fill(theme.bgApp)
                .shadow(color: theme.aiColors[1].opacity(theme.isDark ? 0.18 : 0.22), radius: 40, y: 6)
                .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.16), radius: 30, y: 16)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            AIOrb(size: 30, active: chat.isResponding)
            VStack(alignment: .leading, spacing: 1) {
                Text("Fragen").font(.display(16)).foregroundStyle(theme.text)
                Text(document.info.title)
                    .font(.inter(11.5))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                ChatHistoryButton(chat: chat)
                ChatResetButton(chat: chat)
                ChatHeaderButton(symbol: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                 help: large ? "Kleiner" : "Größer") {
                    withAnimation(Self.spring) { large.toggle() }
                }
                ChatHeaderButton(symbol: "xmark", help: "Schließen (esc)") { toggle() }
                    .keyboardShortcut(.cancelAction)
            }
            .animation(.smooth(duration: 0.2), value: chat.entries.isEmpty)
            .animation(.smooth(duration: 0.2), value: chat.history.isEmpty)
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.top, 14).padding(.bottom, 6)
    }
}

/// The orb in the corner. On hover a label slides out next to it; while an answer comes in its
/// colors turn; a small dot says there is a conversation behind it.
private struct AskOrbButton: View {
    @ObservedObject var chat: AssistantChat
    let open: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    static let size: CGFloat = 52

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if hovering && !open {
                    HStack(spacing: 6) {
                        Text("Frag dieses Meeting").font(.inter(13, .semibold))
                        Text(verbatim: "⌘J").font(.inter(11.5)).foregroundStyle(theme.textMuted)
                    }
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.border))
                    .shadow(color: .black.opacity(theme.isDark ? 0.3 : 0.1), radius: 10, y: 4)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                AIOrb(size: Self.size, active: chat.isResponding && !open, symbol: open ? "xmark" : "sparkles")
                    .shadow(color: theme.aiColors[0].opacity(hovering ? 0.55 : 0.35), radius: hovering ? 18 : 12, y: 4)
                    .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.15), radius: 6, y: 3)
                    .overlay(alignment: .topTrailing) {
                        if !open && !chat.entries.isEmpty && !chat.isResponding {
                            Circle()
                                .fill(theme.onAccent)
                                .frame(width: 11, height: 11)
                                .overlay(Circle().strokeBorder(theme.accent, lineWidth: 2.5))
                                .offset(x: 1, y: 1)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .scaleEffect(hovering ? 1.06 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbPressStyle())
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hovering)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: open)
        .help(open ? Text("Schließen (esc)") : Text("Fragen zu diesem Meeting (⌘J)"))
        .accessibilityLabel(Text("Fragen zu diesem Meeting"))
    }
}

private struct OrbPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

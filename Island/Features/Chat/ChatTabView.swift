import SwiftUI

/// The Chat app: one conversation with a model, and a field to type into.
struct ChatTabView: View {
    let store: ChatStore
    /// Opens Settings on Chat's page, where the key goes.
    let openSettings: () -> Void
    @FocusState private var isTyping: Bool

    var body: some View {
        if !store.hasKey {
            StatusMessage(
                symbol: "key",
                title: "Add your API key",
                message: "Chat talks to Claude with your own Anthropic key, which stays in this Mac's Keychain.",
                primary: StatusAction(title: "Open Settings", identifier: "chat.settings", action: openSettings)
            )
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(DesignTokens.accent).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(store.model.name)
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.textSecondary)
                    Spacer(minLength: 8)
                    if !store.messages.isEmpty {
                        Button("New Chat", action: store.clear)
                            .buttonStyle(PillButtonStyle(kind: .quiet))
                            .accessibilityIdentifier("chat.new")
                    }
                }
                .frame(height: 24)
                .padding(.horizontal, DesignTokens.contentInset + 10)

                if store.messages.isEmpty {
                    Text("Ask anything. The answer comes from \(store.model.name), and the conversation is forgotten when you start a new one or quit.")
                        .font(.islandFootnote)
                        .foregroundStyle(DesignTokens.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(store.messages) { message in
                                Bubble(message: message, isWaiting: store.isReplying && message.id == store.messages.last?.id)
                            }
                        }
                        .padding(.horizontal, DesignTokens.contentInset)
                        .padding(.vertical, 4)
                    }
                    // The newest words stay in view as an answer grows.
                    .defaultScrollAnchor(.bottom)
                    .scrollIndicators(.never)
                }

                if let problem = store.problem {
                    Text(problem)
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.warning)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DesignTokens.contentInset + 10)
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("chat.problem")
                }

                HStack(spacing: 6) {
                    TextField("Message", text: Binding(get: { store.draft }, set: { store.draft = $0 }))
                        .textFieldStyle(.plain)
                        .font(.islandBody)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .focused($isTyping)
                        .onSubmit(store.send)
                        .accessibilityIdentifier("chat.field")
                    Button(action: store.isReplying ? store.stop : store.send) {
                        Image(systemName: store.isReplying ? "stop.fill" : "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DesignTokens.onAccent)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(DesignTokens.accent))
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(!store.isReplying && store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel(store.isReplying ? "Stop" : "Send")
                    .accessibilityIdentifier("chat.send")
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(height: 34)
                .background(Capsule().fill(DesignTokens.surface))
                .overlay(Capsule().strokeBorder(isTyping ? DesignTokens.accent : DesignTokens.hairline))
                .padding(.horizontal, DesignTokens.contentInset)
                .padding(.bottom, 10)
            }
            // Opened with a click, the island has the keyboard, and it goes straight to the field.
            .onAppear { isTyping = true }
        }
    }
}

/// One turn: the user's on the right in the accent colour, the model's on the left.
private struct Bubble: View {
    let message: ChatMessage
    let isWaiting: Bool

    var body: some View {
        let isUser = message.role == .user
        // Nothing has arrived yet: the bubble holds a mark that says an answer is on its way.
        Text(message.text.isEmpty && isWaiting ? "…" : message.text)
            .font(.islandBody)
            .lineSpacing(1.5)
            .foregroundStyle(isUser ? DesignTokens.onAccent : DesignTokens.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.bubbleRadius, style: .continuous)
                    .fill(isUser ? DesignTokens.accent : DesignTokens.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.bubbleRadius, style: .continuous)
                    .strokeBorder(isUser ? .clear : DesignTokens.hairline)
            )
            .frame(maxWidth: DesignTokens.bubbleWidth, alignment: isUser ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            .contextMenu { Button("Copy", action: copy) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(isUser ? "You" : "Answer"): \(message.text.isEmpty ? "on its way" : message.text)")
            .accessibilityAction(named: "Copy", copy)
            .accessibilityIdentifier(isUser ? "chat.question" : "chat.answer")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.text, forType: .string)
    }
}

/// Chat's mark in the header: a speech bubble, with a dot on it while an answer is being written.
struct ChatHeaderGlyph: View {
    let store: ChatStore
    let tint: Color

    var body: some View {
        Image(systemName: "bubble.left")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 16, height: 16)
            .overlay(alignment: .topTrailing) {
                if store.isReplying {
                    Circle()
                        .fill(DesignTokens.Chrome.textPrimary)
                        .frame(width: 5, height: 5)
                        .offset(x: 2, y: -1)
                        .accessibilityHidden(true)
                }
            }
    }
}

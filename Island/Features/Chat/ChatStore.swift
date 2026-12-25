import Foundation
import Observation

/// The Chat app's state: one conversation, kept only while Charm Notch runs, the model it is with, and whether
/// there is a key to ask with.
@MainActor
@Observable
final class ChatStore {
    private(set) var messages: [ChatMessage] = []
    private(set) var isReplying = false
    /// What went wrong with the last message, shown until the next one is sent.
    private(set) var problem: String?
    private(set) var hasKey: Bool
    private(set) var model: ChatModel
    /// What is typed and not yet sent. It lives here because the island rebuilds its content each time it opens.
    var draft = ""

    @ObservationIgnored private let provider: ChatProviding
    @ObservationIgnored private let secret: SecretStoring
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var replying: Task<Void, Never>?

    init(provider: ChatProviding, secret: SecretStoring, preferences: Preferences) {
        self.provider = provider
        self.secret = secret
        self.preferences = preferences
        hasKey = secret.read()?.isEmpty == false
        model = ChatModel.named(preferences.chatModel)
    }

    func setModel(_ model: ChatModel) {
        self.model = model
        preferences.chatModel = model.id
    }

    /// Saves the key in the Keychain, or removes it when `key` is empty.
    func setKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try secret.write(trimmed.isEmpty ? nil : trimmed)
        hasKey = !trimmed.isEmpty
        problem = nil
    }

    /// Sends what is typed. The answer is added to the conversation a piece at a time as it arrives.
    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isReplying else { return }
        guard let key = secret.read(), !key.isEmpty else {
            hasKey = false
            problem = ChatError.noKey.localizedDescription
            return
        }
        draft = ""
        problem = nil
        messages.append(ChatMessage(role: .user, text: text))
        let asked = messages
        let answer = ChatMessage(role: .assistant, text: "")
        messages.append(answer)
        isReplying = true
        replying = Task { [provider, model] in
            do {
                for try await piece in provider.reply(to: asked, model: model.id, key: key) {
                    guard !Task.isCancelled, let index = messages.firstIndex(where: { $0.id == answer.id }) else { break }
                    messages[index].text += piece
                }
            } catch {
                problem = error.localizedDescription
            }
            // An answer that never got a word in is not part of the conversation.
            messages.removeAll { $0.id == answer.id && $0.text.isEmpty }
            isReplying = false
        }
    }

    /// Stops an answer that is still being written. What has arrived stays.
    func stop() {
        replying?.cancel()
    }

    /// New chat: the conversation is forgotten.
    func clear() {
        replying?.cancel()
        messages = []
        problem = nil
    }

    /// Chat was switched off in Settings → Apps: nothing more is asked.
    func end() {
        replying?.cancel()
    }

    // MARK: Demos and screenshots

    func seed(_ messages: [ChatMessage]) {
        self.messages = messages
    }
}

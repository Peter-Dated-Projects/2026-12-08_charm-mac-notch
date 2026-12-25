import Foundation

/// One turn of a conversation.
struct ChatMessage: Equatable, Identifiable {
    enum Role: String, Equatable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var text: String

    init(id: UUID = UUID(), role: Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

/// A model the user can pick, by the identifier the API knows it by.
struct ChatModel: Equatable, Identifiable {
    let id: String
    let name: String

    static let all = [
        ChatModel(id: "claude-fable-5-2", name: "Claude Fable 5.2"),
        ChatModel(id: "claude-opus-5-5", name: "Claude Opus 5.5"),
        ChatModel(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"),
        ChatModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5"),
    ]

    static func named(_ id: String?) -> ChatModel {
        all.first { $0.id == id } ?? all[0]
    }
}

enum ChatError: LocalizedError, Equatable {
    case noKey
    /// The key was refused.
    case unauthorized
    case rateLimited
    case overloaded
    /// Anything else the service said went wrong, in its own words where it gave any.
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noKey: "Add your API key in Settings first."
        case .unauthorized: "Anthropic didn't accept the API key. Check it in Settings."
        case .rateLimited: "Too many requests for this key right now. Try again in a moment."
        case .overloaded: "Anthropic is busy right now. Try again in a moment."
        case .failed(let message): message
        }
    }
}

/// Something that answers a conversation. The live one is `AnthropicChat`; tests and demos use `FakeChat`.
protocol ChatProviding: Sendable {
    /// The answer to the conversation so far, a piece at a time as it is written.
    func reply(to messages: [ChatMessage], model: String, key: String) -> AsyncThrowingStream<String, Error>
}

/// Answers with the same sentence every time, a few words at a go, and talks to no one.
final class FakeChat: ChatProviding, @unchecked Sendable {
    static let answer = "Three things: send the contract back to Priya, book the venue for the offsite, and move Thursday's call to the afternoon."
    var failure: ChatError?
    /// Every conversation it was asked to answer.
    private(set) var asked: [[ChatMessage]] = []
    /// Between pieces. Tests leave it at nothing.
    var pause: Duration = .zero

    func reply(to messages: [ChatMessage], model: String, key: String) -> AsyncThrowingStream<String, Error> {
        asked.append(messages)
        let failure = failure, pause = pause
        return AsyncThrowingStream { continuation in
            let task = Task {
                if let failure { return continuation.finish(throwing: failure) }
                let words = Self.answer.split(separator: " ")
                for (index, word) in words.enumerated() {
                    if pause > .zero { try? await Task.sleep(for: pause) }
                    if Task.isCancelled { break }
                    continuation.yield((index == 0 ? "" : " ") + word)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

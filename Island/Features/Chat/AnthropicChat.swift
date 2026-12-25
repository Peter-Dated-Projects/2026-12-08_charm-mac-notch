import Foundation
import Security

/// Claude, through Anthropic's Messages API, with the user's own key. The conversation goes straight from this
/// Mac to api.anthropic.com and nowhere else.
struct AnthropicChat: ChatProviding {
    /// Sends a request and hands back the reply's status and its lines as they arrive.
    typealias Transport = @Sendable (URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>)

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2023-06-01"
    /// The notch is small: enough for a few paragraphs, and an answer never runs on for pages.
    static let longestAnswer = 1024
    static let instructions = "You are answering inside Charm Notch, a small panel at the top of a Mac's screen. Keep answers short: a few sentences unless asked for more. Write plain text, with no Markdown."

    var transport: Transport = AnthropicChat.send

    func reply(to messages: [ChatMessage], model: String, key: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (status, lines) = try await transport(Self.request(for: messages, model: model, key: key))
                    guard status == 200 else {
                        // An error comes as one JSON body, not as a stream.
                        var body = ""
                        for try await line in lines { body += line }
                        throw Self.error(status: status, body: body)
                    }
                    for try await line in lines {
                        if let text = try Self.text(in: line) { continuation.yield(text) }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: The request

    static func request(for messages: [ChatMessage], model: String, key: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "max_tokens": longestAnswer,
            "stream": true,
            "system": instructions,
            // An answer that failed or was stopped before a word arrived is left out: the API takes no empty turns.
            "messages": messages.filter { !$0.text.isEmpty }.map { ["role": $0.role.rawValue, "content": $0.text] },
        ] as [String: Any])
        return request
    }

    private static let send: Transport = { request in
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let lines = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, lines)
    }

    // MARK: The reply

    /// The words one line of the stream carries, if it carries any. The stream is server-sent events: the lines
    /// that matter start `data: ` and hold one JSON object each.
    static func text(in line: String) throws -> String? {
        guard line.hasPrefix("data:"),
              let object = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
        else { return nil }
        switch object["type"] as? String {
        case "content_block_delta":
            let delta = object["delta"] as? [String: Any]
            return delta?["type"] as? String == "text_delta" ? delta?["text"] as? String : nil
        case "error":
            throw error(named: (object["error"] as? [String: Any])?["type"] as? String, message: (object["error"] as? [String: Any])?["message"] as? String)
        default:
            return nil
        }
    }

    static func error(status: Int, body: String) -> ChatError {
        let detail = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["error"] as? [String: Any]
        switch status {
        case 401, 403: return .unauthorized
        case 429: return .rateLimited
        case 529: return .overloaded
        default: return error(named: detail?["type"] as? String, message: detail?["message"] as? String ?? "Anthropic answered with an error (\(status)).")
        }
    }

    private static func error(named type: String?, message: String?) -> ChatError {
        switch type {
        case "authentication_error", "permission_error": .unauthorized
        case "rate_limit_error": .rateLimited
        case "overloaded_error": .overloaded
        default: .failed(message ?? "Anthropic couldn't answer.")
        }
    }
}

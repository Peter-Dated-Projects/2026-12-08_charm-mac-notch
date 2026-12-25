import XCTest
@testable import Island

/// Chat: what is sent to Anthropic, how its stream is read, and what the conversation does with it.
@MainActor
final class ChatTests: XCTestCase {
    private let conversation = [
        ChatMessage(role: .user, text: "Hello"),
        ChatMessage(role: .assistant, text: "Hi."),
        ChatMessage(role: .assistant, text: ""),
        ChatMessage(role: .user, text: "And again?"),
    ]

    // MARK: The request and the stream

    func testTheRequestCarriesTheKeyTheModelAndTheConversation() throws {
        let request = try AnthropicChat.request(for: conversation, model: "claude-haiku-5-5", key: "sk-test")
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        XCTAssertEqual(request.value(forHTTPHeaderField: "content-type"), "application/json")

        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["max_tokens"] as? Int, AnthropicChat.longestAnswer)
        XCTAssertEqual(body["system"] as? String, AnthropicChat.instructions)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["user", "assistant", "user"], "a turn with nothing in it is left out")
        XCTAssertEqual(messages.map { $0["content"] }, ["Hello", "Hi.", "And again?"])
        XCTAssertFalse(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains("sk-test"), "the key travels in its header only")
    }

    func testOnlyTheLinesThatCarryWordsAreRead() throws {
        XCTAssertEqual(try AnthropicChat.text(in: #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hel"}}"#), "Hel")
        XCTAssertEqual(try AnthropicChat.text(in: #"data:{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":" lo\n"}}"#), " lo\n")
        for line in [
            "event: content_block_delta", "", ": ping", "data: [DONE]", "data: not json",
            #"data: {"type":"message_start","message":{"id":"msg_1"}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{"}}"#,
            #"data: {"type":"message_stop"}"#,
        ] {
            XCTAssertNil(try AnthropicChat.text(in: line), line)
        }
        XCTAssertThrowsError(try AnthropicChat.text(in: #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)) {
            XCTAssertEqual($0 as? ChatError, .overloaded)
        }
        XCTAssertThrowsError(try AnthropicChat.text(in: #"data: {"type":"error","error":{"type":"api_error","message":"Something broke"}}"#)) {
            XCTAssertEqual($0 as? ChatError, .failed("Something broke"))
        }
    }

    private func lines(_ lines: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            lines.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }

    func testAStreamBecomesTheAnswerPieceByPiece() async throws {
        let stream = lines([
            "event: message_start", #"data: {"type":"message_start","message":{"id":"msg_1"}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"One"}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":" two"}}"#,
            #"data: {"type":"message_stop"}"#,
        ])
        let chat = AnthropicChat(transport: { _ in (200, stream) })
        var pieces: [String] = []
        for try await piece in chat.reply(to: conversation, model: "m", key: "k") { pieces.append(piece) }
        XCTAssertEqual(pieces, ["One", " two"])
    }

    func testARefusalSaysWhatWentWrong() async {
        let cases: [(Int, String, ChatError)] = [
            (401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, .unauthorized),
            (429, #"{"type":"error","error":{"type":"rate_limit_error","message":"slow down"}}"#, .rateLimited),
            (529, "", .overloaded),
            (400, #"{"type":"error","error":{"type":"invalid_request_error","message":"model: not found"}}"#, .failed("model: not found")),
            (500, "<html>", .failed("Anthropic answered with an error (500).")),
        ]
        for (status, body, expected) in cases {
            let stream = lines([body])
            let chat = AnthropicChat(transport: { _ in (status, stream) })
            do {
                for try await _ in chat.reply(to: conversation, model: "m", key: "k") {}
                XCTFail("\(status) must not answer")
            } catch {
                XCTAssertEqual(error as? ChatError, expected, "\(status)")
            }
        }
    }

    // MARK: The conversation

    private func store(key: String? = "sk-test", provider: FakeChat = FakeChat(), preferences: Preferences? = nil) -> (ChatStore, FakeChat, FakeSecret) {
        let secret = FakeSecret(key)
        return (ChatStore(provider: provider, secret: secret, preferences: preferences ?? TestSupport.preferences(for: self)), provider, secret)
    }

    func testSendingAddsTheQuestionAndTheAnswerAsItArrives() async {
        let (store, provider, _) = store()
        store.draft = "   "
        store.send()
        XCTAssertTrue(store.messages.isEmpty, "nothing to send")

        store.draft = "  What's on my list?  "
        store.send()
        XCTAssertTrue(store.isReplying)
        XCTAssertEqual(store.draft, "")
        XCTAssertEqual(store.messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(store.messages.first?.text, "What's on my list?")
        store.draft = "impatient"
        store.send()
        XCTAssertEqual(store.messages.count, 2, "one answer at a time")

        await TestSupport.waitUntil { !store.isReplying }
        XCTAssertEqual(store.messages.last?.text, FakeChat.answer)
        XCTAssertEqual(provider.asked.count, 1)
        XCTAssertEqual(provider.asked[0].map(\.text), ["What's on my list?"], "the model is sent what was said, not the empty answer waiting for it")

        store.draft = "And then?"
        store.send()
        await TestSupport.waitUntil { !store.isReplying }
        XCTAssertEqual(provider.asked[1].map(\.role), [.user, .assistant, .user], "the whole conversation goes each time")
        XCTAssertEqual(store.messages.count, 4)

        store.clear()
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testAFailureIsShownAndLeavesNoEmptyAnswer() async {
        let provider = FakeChat()
        provider.failure = .rateLimited
        let (store, _, _) = store(provider: provider)
        store.draft = "Hello"
        store.send()
        await TestSupport.waitUntil { !store.isReplying }
        XCTAssertEqual(store.messages.map(\.role), [.user], "the question stays, to be sent again")
        XCTAssertEqual(store.problem, ChatError.rateLimited.localizedDescription)

        provider.failure = nil
        store.draft = "Hello again"
        store.send()
        XCTAssertNil(store.problem, "a new message clears the old problem")
        await TestSupport.waitUntil { !store.isReplying }
        XCTAssertEqual(store.messages.last?.text, FakeChat.answer)
    }

    func testStoppingKeepsWhatHasArrived() async {
        let provider = FakeChat()
        provider.pause = .milliseconds(15)
        let (store, _, _) = store(provider: provider)
        store.draft = "Go on"
        store.send()
        await TestSupport.waitUntil { (store.messages.last?.text.count ?? 0) > 5 }
        store.stop()
        await TestSupport.waitUntil { !store.isReplying }
        let partial = store.messages.last?.text ?? ""
        XCTAssertFalse(partial.isEmpty)
        XCTAssertTrue(FakeChat.answer.hasPrefix(partial) && partial != FakeChat.answer, "it stopped part of the way through")
    }

    func testWithoutAKeyNothingIsSentAndTheKeyIsKeptWhereItBelongs() async throws {
        let preferences = TestSupport.preferences(for: self)
        let (store, provider, secret) = store(key: nil, preferences: preferences)
        XCTAssertFalse(store.hasKey)
        store.draft = "Hello"
        store.send()
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertEqual(store.draft, "Hello", "what was typed isn't thrown away")
        XCTAssertEqual(store.problem, ChatError.noKey.localizedDescription)
        XCTAssertTrue(provider.asked.isEmpty)

        try store.setKey("  sk-live  ")
        XCTAssertTrue(store.hasKey)
        XCTAssertEqual(secret.read(), "sk-live")
        XCTAssertNil(store.problem)
        XCTAssertFalse(preferences.defaults.dictionaryRepresentation().values.contains { ($0 as? String)?.contains("sk-live") == true },
                       "the key is never written to preferences")
        store.send()
        await TestSupport.waitUntil { !store.isReplying }
        XCTAssertEqual(store.messages.count, 2)

        try store.setKey("")
        XCTAssertFalse(store.hasKey)
        XCTAssertNil(secret.read())
    }

    func testTheModelIsKeptAndAnUnknownOneFallsBackToTheFirst() {
        let preferences = TestSupport.preferences(for: self)
        let (store, _, _) = store(preferences: preferences)
        XCTAssertEqual(store.model.id, "claude-fable-5-2")
        store.setModel(ChatModel.named("claude-haiku-5-5"))
        XCTAssertEqual(self.store(preferences: preferences).0.model.name, "Claude Haiku 5.5")
        preferences.chatModel = "a-model-that-was-retired"
        XCTAssertEqual(self.store(preferences: preferences).0.model.id, "claude-fable-5-2")
        XCTAssertEqual(ChatModel.all.map(\.id), ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"])
    }

    func testTestLaunchesUseFakesAndChatStartsOffUntilThereIsAKey() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        XCTAssertTrue(environment.chatProvider is FakeChat)
        XCTAssertTrue(environment.chatSecret is FakeSecret)
        XCTAssertFalse(environment.chat.hasKey)
        XCTAssertFalse(environment.apps.isOn(.chat))

        let demo = try TestSupport.environment(["--demo-data"], for: self)
        await demo.prepare()
        XCTAssertTrue(demo.chat.hasKey)
        XCTAssertEqual(demo.chat.messages, DemoData.conversation)
        // Switching Chat off ends an answer that is on its way.
        TestSupport.show(.chat, in: demo)
        (demo.chatProvider as? FakeChat)?.pause = .milliseconds(50)
        demo.chat.draft = "One more"
        demo.chat.send()
        XCTAssertTrue(demo.chat.isReplying)
        demo.apps.setOn(.chat, false)
        await TestSupport.waitUntil { !demo.chat.isReplying }
        XCTAssertFalse(demo.chat.isReplying)
    }
}

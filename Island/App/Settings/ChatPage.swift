import SwiftUI

/// Settings → Chat: the user's API key, and the model.
struct ChatPage: View {
    let store: ChatStore
    @State private var key = ""
    @State private var problem: String?

    var body: some View {
        Group {
            SettingsCard {
                if store.hasKey {
                    SettingsRow(title: "API key", detail: "Saved in this Mac's Keychain.") {
                        Button("Remove") { save("") }
                            .accessibilityLabel("Remove the API key")
                    }
                } else {
                    SettingsRow(title: "API key", detail: "Your own key from Anthropic. It is kept in this Mac's Keychain and sent only to Anthropic.") {
                        HStack(spacing: 6) {
                            SecureField("sk-ant-…", text: $key)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 190)
                                .onSubmit { save(key) }
                                .accessibilityLabel("API key")
                            Button("Save") { save(key) }
                                .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                if let problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DesignTokens.Settings.rowInset)
                }
                SettingsRow(title: "Model", detail: "Fable is the most capable. Haiku is the fastest.") {
                    Picker("Model", selection: Binding(get: { store.model.id }, set: { store.setModel(ChatModel.named($0)) })) {
                        ForEach(ChatModel.all) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRow(title: "Conversation", detail: store.messages.isEmpty ? "Nothing yet." : "\(store.messages.count) messages, kept only while Charm Notch runs.") {
                    Button("Clear", action: store.clear)
                        .disabled(store.messages.isEmpty)
                        .accessibilityLabel("Clear the conversation")
                }
            }
            Text("What you type goes straight from this Mac to Anthropic (api.anthropic.com), with your key, and is billed to your Anthropic account. Charm Notch keeps the conversation in memory only: it is gone when you start a new chat or quit.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Link("Get a key at console.anthropic.com", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
        }
    }

    private func save(_ value: String) {
        do {
            try store.setKey(value)
            key = ""
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

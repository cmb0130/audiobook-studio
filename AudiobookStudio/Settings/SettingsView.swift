import AudiobookStudioCore
import SwiftUI

struct SettingsView: View {
    @StateObject private var model = SettingsModel()

    var body: some View {
        Form {
            Section {
                keyEditor(
                    title: "OpenAI",
                    saved: model.openAISaved,
                    draft: $model.openAIDraft,
                    save: { model.saveOpenAI() },
                    test: { model.testOpenAI() },
                    delete: { model.deleteOpenAI() }
                )
                TextField("Chat model", text: $model.chatModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Speech model", text: $model.speechModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("Default chat model is \(AudiobookPricing.defaultChatModel). Default speech model is \(AudiobookPricing.defaultSpeechModel).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("OpenAI")
            } footer: {
                Text("One key is used for speaker names and, unless you choose ElevenLabs, for speech. The key is stored in the Keychain on this phone.")
            }

            Section("Voice provider") {
                Picker("Provider", selection: $model.provider) {
                    Text("OpenAI").tag(VoiceProviderKind.openAI)
                    Text("ElevenLabs").tag(VoiceProviderKind.elevenLabs)
                }
            }

            Section {
                keyEditor(
                    title: "ElevenLabs",
                    saved: model.elevenLabsSaved,
                    draft: $model.elevenLabsDraft,
                    save: { model.saveElevenLabs() },
                    test: { model.testElevenLabs() },
                    delete: { model.deleteElevenLabs() }
                )
                TextField("Speech model", text: $model.elevenLabsModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("ElevenLabs")
            } footer: {
                Text("Optional. Used only for voices and speech. Speaker names still use OpenAI.")
            }

            if !model.status.isEmpty {
                Section {
                    Text(model.status)
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("API keys")
        .onAppear { model.refresh() }
        .onDisappear { model.persist() }
    }

    private func keyEditor(
        title: String,
        saved: Bool,
        draft: Binding<String>,
        save: @escaping () -> Void,
        test: @escaping () -> Void,
        delete: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(saved ? "\(title) key is saved" : "No \(title) key saved")
                .font(.subheadline)
            SecureField("Paste a new key", text: draft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Button("Save key", action: save)
                Button("Test key", action: test)
                Button("Delete key", role: .destructive, action: delete)
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var openAISaved = false
    @Published var elevenLabsSaved = false
    @Published var openAIDraft = ""
    @Published var elevenLabsDraft = ""
    @Published var status = ""
    @Published var chatModel: String
    @Published var speechModel: String
    @Published var elevenLabsModel: String
    @Published var provider: VoiceProviderKind

    private let secrets: SecretStore
    private let http: HTTPClient

    init(secrets: SecretStore = KeychainSecretStore(), http: HTTPClient = URLSessionHTTPClient()) {
        self.secrets = secrets
        self.http = http
        let defaults = UserDefaults.standard
        chatModel = defaults.string(forKey: Keys.chat) ?? AudiobookPricing.defaultChatModel
        speechModel = defaults.string(forKey: Keys.speech) ?? AudiobookPricing.defaultSpeechModel
        elevenLabsModel = defaults.string(forKey: Keys.eleven) ?? AudiobookPricing.defaultElevenLabsModel
        provider = VoiceProviderKind(rawValue: defaults.string(forKey: Keys.provider) ?? "") ?? .openAI
    }

    func refresh() {
        openAISaved = storedKey(SecretAccount.openAI) != nil
        elevenLabsSaved = storedKey(SecretAccount.elevenLabs) != nil
    }

    private func storedKey(_ account: String) -> String? {
        do {
            guard let value = try secrets.load(account: account), !value.isEmpty else { return nil }
            return value
        } catch {
            return nil
        }
    }

    func persist() {
        let defaults = UserDefaults.standard
        defaults.set(chatModel, forKey: Keys.chat)
        defaults.set(speechModel, forKey: Keys.speech)
        defaults.set(elevenLabsModel, forKey: Keys.eleven)
        defaults.set(provider.rawValue, forKey: Keys.provider)
    }

    func saveOpenAI() { save(openAIDraft, account: SecretAccount.openAI, clear: { openAIDraft = "" }) }
    func saveElevenLabs() { save(elevenLabsDraft, account: SecretAccount.elevenLabs, clear: { elevenLabsDraft = "" }) }

    func deleteOpenAI() { delete(SecretAccount.openAI) }
    func deleteElevenLabs() { delete(SecretAccount.elevenLabs) }

    func testOpenAI() {
        test(account: SecretAccount.openAI) { key in
            OpenAIRequestBuilder.listModels(apiKey: key)
        }
    }

    func testElevenLabs() {
        test(account: SecretAccount.elevenLabs) { key in
            ElevenLabsRequestBuilder.listModels(apiKey: key)
        }
    }

    private func save(_ draft: String, account: String, clear: () -> Void) {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            status = "Paste a key first."
            return
        }
        do {
            try secrets.save(trimmed, account: account)
            clear()
            status = "Key saved in the Keychain."
            refresh()
        } catch {
            status = error.localizedDescription
        }
    }

    private func delete(_ account: String) {
        do {
            try secrets.delete(account: account)
            status = "Key deleted."
            refresh()
        } catch {
            status = error.localizedDescription
        }
    }

    private func test(account: String, request: @escaping (String) -> HTTPRequest) {
        guard let key = storedKey(account) else {
            status = "Save a key before testing it."
            return
        }
        status = "Testing…"
        let http = http
        Task {
            do {
                let response = try await http.send(request(key))
                if (200...299).contains(response.statusCode) {
                    status = "Key works."
                } else {
                    status = "The provider rejected the key (\(response.statusCode))."
                }
            } catch {
                status = "Could not reach the provider."
            }
        }
    }

    enum Keys {
        static let chat = "openaiChatModel"
        static let speech = "openaiSpeechModel"
        static let eleven = "elevenLabsModel"
        static let provider = "voiceProvider"
    }
}

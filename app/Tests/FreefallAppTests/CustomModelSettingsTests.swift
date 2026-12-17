import AppKit
import FreefallClient
import FreefallCore
import SwiftUI
import Testing
@testable import FreefallApp

@Suite @MainActor struct CustomModelSettingsTests {
    let first = CustomModel(name: "网关一", baseURL: "https://one.example/v1", model: "demo/model:1")
    let second = CustomModel(name: "网关二", format: .messages, baseURL: "https://two.example/v1", model: "other")

    @Test func savedProfilesRemainSelectableFromDemoEvenWithABuiltInName() throws {
        let s = onboardingState()
        s.applyBrainSettings = {}
        var profile = first
        profile.name = "OpenAI"
        try s.saveCustom(profile, key: "synthetic", write: { _, _ in true })
        try s.saveCustom(second, key: "synthetic", write: { _, _ in true })
        s.chooseModel("Demo")
        #expect(s.providerChoice == .builtIn("Demo") && s.customModels.count == 2)
        s.selectCustom(profile.id)
        #expect(s.providerChoice == .custom(profile.id) && s.providerSpec == "custom:demo/model:1")
        s.chooseModel("OpenAI")
        #expect(s.providerChoice == .builtIn("OpenAI"))
        s.selectCustom(second.id)
        #expect(s.providerChoice == .custom(second.id) && s.model == second.model)
    }

    @Test func discoveryUsesOnlyTheKeyForTheExactSavedDestination() throws {
        let s = onboardingState()
        s.customModels = [first]
        s.keyIsSaved = { $0 == first.account }
        var reads: [[String]] = []
        s.brainKeys = { reads.append($0); return [first.account: "stored"] }
        var draft = CustomModel(id: first.id, baseURL: "https://one.example/v1/responses/")
        #expect(try s.customRequestKey(draft, key: "") == "stored")
        #expect(throws: CustomModel.Invalid.self) { try s.checkCustom(draft, key: "") }
        for url in ["https://one.example/other/v1", "https://other.example/v1", ""] {
            draft.baseURL = url
            #expect(throws: CustomModel.Invalid.self) { try s.customRequestKey(draft, key: "") }
        }
        draft = CustomModel(baseURL: "https://one.example")
        #expect(throws: CustomModel.Invalid.self) { try s.customRequestKey(draft, key: "") }
        #expect(try s.customRequestKey(draft, key: "fresh") == "fresh")
        #expect(reads == [[first.account]])
        s.brainKeys = { _ in [:] }
        #expect(throws: CustomModel.Invalid.self) { try s.customRequestKey(first, key: "") }
    }

    @Test func editSwitchRestoreAndDeleteWithoutPersistingSecrets() throws {
        let suite = "ai.freefall.custom.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let s = AppState(store: store)
        var vault: [String: String] = [:]
        let write: (String, String) -> Bool = { value, account in vault[account] = value; return true }
        s.keyIsSaved = { vault[$0] != nil }
        var switches = 0
        s.applyBrainSettings = { switches += 1 }
        try s.saveCustom(first, key: "synthetic-one", write: write)
        #expect(s.providerSpec == "custom:demo/model:1" && s.modelOffer == nil)
        #expect(s.notesRecipient == first.recipient && s.shownRecipients == [first.recipient])
        s.acceptDisclosure()
        #expect(s.disclosureAccepted)
        try s.saveCustom(second, key: "synthetic-two", write: write)
        #expect(!s.disclosureAccepted && s.disclosureNewLine?.contains("two.example") == true)
        #expect(s.keyAccountsForBrain.contains(second.account) && !s.keyAccountsForBrain.contains(first.account))
        #expect(!s.keyAccountsForBrain.contains("ANTHROPIC_API_KEY"))
        #expect(vault == [first.account: "synthetic-one", second.account: "synthetic-two"])
        let preferences = try PropertyListSerialization.data(fromPropertyList: store.persistentDomain(forName: suite) ?? [:],
                                                              format: .binary, options: 0)
        #expect(preferences.range(of: Data("synthetic-".utf8)) == nil)
        let restored = AppState(store: store)
        #expect(restored.customModels == [second, first] && restored.providerSpec == "custom:other")
        s.selectCustom(first.id)
        #expect(s.disclosureAccepted && s.activeCustom == first && switches == 3)
        var edited = first
        edited.format = .chat
        edited.model = "different"
        try s.saveCustom(edited, key: "", write: { _, _ in false })
        #expect(s.providerSpec == "custom:different" && switches == 4)
        s.chooseModel("Anthropic")
        #expect(!s.keyAccountsForBrain.contains(first.account))
        s.chooseModel(CustomModel.providerName)
        #expect(s.activeCustom == edited)
        s.setUseChatGPTPlan(true)
        s.setUseChatGPTPlan(false)
        #expect(s.activeCustom == edited && s.providerSpec == "custom:different")
        try s.deleteCustom(second.id) { vault.removeValue(forKey: $0) != nil }
        #expect(s.activeCustom == edited && vault[second.account] == nil)
        try s.deleteCustom(first.id) { vault.removeValue(forKey: $0) != nil }
        #expect(s.customModels.isEmpty && s.provider == "Demo" && vault.isEmpty)
    }

    @Test func aChangedDestinationCannotReuseTheStoredSecretAndFailedWritesDoNotActivate() throws {
        let s = onboardingState()
        s.keyIsSaved = { _ in true }
        #expect(throws: CustomModel.Invalid.self) { try s.saveCustom(first, key: "") }
        #expect(throws: CustomModel.Invalid.self) { try s.saveCustom(first, key: "invalid\nheader") }
        #expect(throws: CustomModel.Invalid.self) { try s.saveCustom(first, key: "key", write: { _, _ in false }) }
        #expect(s.customModels.isEmpty && s.provider == "OpenAI")
        try s.saveCustom(first, key: "key", write: { _, _ in true })
        var changed = first
        changed.baseURL = "https://other.example/v1"
        #expect(throws: CustomModel.Invalid.self) { try s.checkCustom(changed, key: "") }
        #expect(throws: CustomModel.Invalid.self) { try s.saveCustom(changed, key: "") }
        #expect(throws: CustomModel.Invalid.self) { try s.deleteCustom(first.id, remove: { _ in false }) }
        #expect(s.activeCustom == first)
        s.keyIsSaved = { _ in false }
        #expect(s.missingKey != nil && s.modelOffer?.provider == nil)
        s.connect()
        #expect(s.session == nil && s.brainNote == s.missingKey)
    }

    @Test func consentAndExternalBrainGateBlockCapture() throws {
        let s = onboardingState()
        s.keyIsSaved = { $0 == first.account }
        try s.saveCustom(first, key: "key", write: { _, _ in true })
        var launches = 0
        s.ensureBrain = { _, done in launches += 1; done(.alreadyRunning) }
        s.connect()
        #expect(s.needsDisclosure && s.session == nil && launches == 0)
        #expect(s.disclosureText.contains("one.example"))
        s.acceptDisclosure()
        #expect(s.session == nil && s.brainNote == AppState.customBrainNote && launches == 1)
        s.brainURL = "wss://elsewhere.example/v1/session"
        s.connect()
        #expect(s.session == nil && s.brainNote == AppState.customBrainNote && launches == 1)
    }

    @Test func editorFitsTheSettingsWindow() {
        _ = NSApplication.shared
        let s = onboardingState()
        s.customModels = [first]
        s.keyIsSaved = { _ in true }
        let view = NSHostingView(rootView: CustomModelEditor(state: s, draft: first))
        #expect(view.fittingSize.width <= 700 && view.fittingSize.height <= 520)
    }
}

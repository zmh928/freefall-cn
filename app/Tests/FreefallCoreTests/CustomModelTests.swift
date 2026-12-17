import Foundation
import FreefallCore
import Testing

@Suite struct CustomModelTests {
    @Test func addressNormalizationPreservesGatewayPaths() throws {
        for format in CustomModel.Format.allCases {
            for (raw, base) in [(" https://Relay.Example/ ", "https://relay.example/v1"),
                                ("https://relay.example/v1/", "https://relay.example/v1"),
                                ("https://relay.example/prefix/api", "https://relay.example/prefix/api"),
                                ("https://relay.example/team/v1" + format.path + "/", "https://relay.example/team/v1"),
                                ("http://127.0.0.1:4000/v1", "http://127.0.0.1:4000/v1"),
                                ("http://[::1]:4000", "http://[::1]:4000/v1")] {
                let draft = CustomModel(name: "  测试  ", format: format, baseURL: raw, model: " org/model:1 ")
                let checked = try draft.validated()
                #expect(checked.baseURL == base)
                #expect(checked.name == "测试" && checked.model == "org/model:1")
                #expect(try checked.validated() == checked)
            }
        }
    }

    @Test func unsafeOrInconsistentAddressesAreRefused() {
        for address in ["", "example.com", "https://", "http://relay.example/v1", "http://127.0.0.1.example/v1",
                        "ftp://relay.example", "https://user:secret@relay.example/v1", "https://relay.example:65536",
                        "https://relay.example/?key=value", "https://relay.example/#fragment", "https://relay.example/v1/messages",
                        "https://relay.example/\\bad", "https://relay.example/a b", "https://user%40relay.example"] {
            #expect(throws: CustomModel.Invalid.self) { try CustomModel(baseURL: address).normalizedBase() }
        }
    }

    @Test func gatewayIsNamedOnceWithoutHidingSpeechService() {
        let profile = CustomModel(name: "中转", baseURL: "https://relay.example/v1", model: "org/model:1")
        let names = Disclosure.recipients(provider: CustomModel.providerName, model: profile.model,
                                         liveProvider: nil, openAIKey: false, custom: profile,
                                         brainSpecs: ["custom:org/model:1", "groq:whisper"])
        #expect(names == ["自定义接口 relay.example", "Groq"])
    }

    @Test func onlyTheSelectedGatewayReceivesItsOwnKey() {
        let profile = CustomModel(name: "OpenAI", format: .messages, baseURL: "https://relay.example/v1", model: "a:b")
        let other = CustomModel()
        let base = ["OPENAI_API_KEY": "voice", "ANTHROPIC_API_KEY": "original", CustomModel.keyVariable: "stale"]
        let env = BrainLaunch.childEnvironment(base: base, keys: [profile.account: "one", other.account: "two"], custom: profile)
        #expect(env[CustomModel.keyVariable] == "one" && !env.values.contains("two"))
        #expect(env["FREEFALL_CUSTOM_BASE_URL"] == profile.baseURL && env["FREEFALL_CUSTOM_FORMAT"] == "messages")
        #expect(env["FREEFALL_APP_KEYS"] == CustomModel.keyVariable)
        #expect(env["OPENAI_API_KEY"] == nil && env["ANTHROPIC_API_KEY"] == nil)
        #expect(env[profile.account] == nil && env[other.account] == nil)
        let clean = BrainLaunch.childEnvironment(base: env, keys: [:])
        #expect(clean[CustomModel.keyVariable] == nil && clean["FREEFALL_CUSTOM_BASE_URL"] == nil)
        #expect(clean["FREEFALL_CUSTOM_FORMAT"] == nil)
        #expect(BrainLaunch.spec(provider: CustomModel.providerName, model: profile.model) == "custom:a:b")
        #expect(BrainLaunch.provider(named: CustomModel.providerName).displayName == "自定义")
    }
}

import Foundation
import Testing
@testable import FreefallCore

@Suite struct DisclosureTests {
    @Test func firstRunTextNamesTheProvider() {
        #expect(Disclosure.firstRun(recipients: ["OpenAI"])
            == "Freefall 运行期间会将屏幕、语音和当前应用中的文字发送给 OpenAI。")
        #expect(Disclosure.firstRun(recipients: ["OpenRouter", "Google", "OpenAI"])
            == "Freefall 运行期间会将屏幕、语音和当前应用中的文字发送给 OpenRouter、Google、OpenAI。")
        #expect(Disclosure.firstRun(recipients: []).contains("仅在本机"))
    }

    @Test func voiceThatStaysOnTheMacIsNotListedAsSent() {
        #expect(Disclosure.firstRun(recipients: ["OpenAI"], voiceLocal: true)
            == "Freefall 运行期间会将屏幕和当前应用中的文字发送给 OpenAI，语音则保留在本机。")
        // Live is refused while voice stays local, so its company is not a recipient.
        #expect(Disclosure.recipients(provider: "Anthropic", liveProvider: "gemini-live:gemini-4-live", openAIKey: true, voiceLocal: true)
            == ["Anthropic", "OpenAI"])
        #expect(Disclosure.recipients(provider: "Anthropic", liveProvider: "gemini-live:gemini-4-live", openAIKey: true)
            == ["Anthropic", "Google", "OpenAI"])
        #expect(Disclosure.indicator(capture: .screen, targetApp: nil, recipients: ["OpenAI"], voiceLocal: true)
            == "正在将屏幕和应用文字发送给 OpenAI；语音保留在本机。")
        #expect(Disclosure.indicator(capture: .app, targetApp: "Safari", recipients: ["OpenAI"], active: false, voiceLocal: true)
            == "隐私模式：仅在你发出请求时共享 Safari 的内容给 OpenAI；语音保留在本机。")
        #expect(!Disclosure.indicator(capture: .screen, targetApp: nil, recipients: ["OpenAI"], voiceLocal: true).contains("屏幕、语音"))
    }

    @Test func localVoiceWorksWithConsentAndNamedCompanies() {
        // OpenAI stays named with its key saved even with local voice: the safety check uses it.
        #expect(Disclosure.recipients(provider: "Anthropic", liveProvider: nil, openAIKey: true, voiceLocal: true)
            == ["Anthropic", "OpenAI"])
        // The ChatGPT plan and a remote Ollama are still named (#53).
        #expect(Disclosure.recipients(provider: "OpenAI", model: "gpt-6-luna", liveProvider: nil, openAIKey: false, voiceLocal: true)
            == ["OpenAI"])
        #expect(Disclosure.recipients(provider: "Local", liveProvider: "gemini-live:x", openAIKey: false,
                                      localBaseURL: "http://gpu-box.lan:11434/v1", voiceLocal: true)
            == ["Ollama 服务器 gpu-box.lan"])
        // Consent: what was accepted with local voice covers the same set; once the
        // 脑端不再报告语音在本机处理时，会新增 Live 模型的服务商，因此需要再次确认。
        var consent = Disclosure.Consent()
        let local = Disclosure.recipients(provider: "Anthropic", liveProvider: "gemini-live:x", openAIKey: false, voiceLocal: true)
        consent.accept(local)
        #expect(consent.covers(local))
        let cloud = Disclosure.recipients(provider: "Anthropic", liveProvider: "gemini-live:x", openAIKey: false)
        #expect(!consent.covers(cloud) && consent.unaccepted(cloud) == ["Google"])
        // The setup-level first run passes it through.
        #expect(Disclosure.firstRun(provider: "Anthropic", model: nil, liveProvider: "gemini-live:x", liveOn: true,
                                    openAIKey: false, voiceLocal: true)
            == "Freefall 运行期间会将屏幕和当前应用中的文字发送给 Anthropic，语音则保留在本机。")
        #expect(Disclosure.firstRun(provider: "Anthropic", model: nil, liveProvider: "gemini-live:x", liveOn: true, openAIKey: false)
            .contains("发送给 Anthropic、Google"))
    }

    @Test func localVoiceAndMemoryBothShow() {
        let both = Disclosure.firstRun(recipients: ["OpenAI"], voiceLocal: true, memoryOn: true)
        #expect(both == "Freefall 运行期间会将屏幕和当前应用中的文字发送给 OpenAI，语音则保留在本机。 "
            + Disclosure.memorySent)
        #expect(!both.contains("语音和当前应用"))
        // The setup-level overload passes both through.
        #expect(Disclosure.firstRun(provider: "Anthropic", model: nil, liveProvider: "gemini-live:x", liveOn: true,
                                    openAIKey: false, voiceLocal: true, memoryOn: true)
            == "Freefall 运行期间会将屏幕和当前应用中的文字发送给 Anthropic，语音则保留在本机。 "
            + Disclosure.memorySent)
    }

    @Test func firstRunMentionsMemoryOnlyWhenOn() {
        let off = Disclosure.firstRun(recipients: ["OpenAI"], memoryOn: false)
        let on = Disclosure.firstRun(recipients: ["OpenAI"], memoryOn: true)
        #expect(off == Disclosure.firstRun(recipients: ["OpenAI"]))  // unchanged when off
        #expect(!off.contains("记忆已开启"))
        #expect(on == off + " " + Disclosure.memorySent)
        #expect(on.contains("最近任务和明确表达偏好的简短摘要") && on.contains("~/.freefall"))
        // 使用本机模型时，记忆也只保存在本机。
        let local = Disclosure.firstRun(recipients: [], memoryOn: true)
        #expect(local.hasSuffix(Disclosure.memoryLocal))
        #expect(local.contains("保存在本机"))
    }

    @Test func recipientsAreEveryCompanyThatGetsData() {
        // Planner, Live model and OpenAI (speech-to-text, safety check), once each.
        #expect(Disclosure.recipients(provider: "OpenAI", liveProvider: "openai-realtime:gpt-realtime", openAIKey: true) == ["OpenAI"])
        #expect(Disclosure.recipients(provider: "OpenRouter", liveProvider: "gemini-live:gemini-4-live", openAIKey: true)
            == ["OpenRouter", "Google", "OpenAI"])
        #expect(Disclosure.recipients(provider: "Anthropic", liveProvider: nil, openAIKey: false) == ["Anthropic"])
        #expect(Disclosure.recipients(provider: "DeepSeek", model: "deepseek-flash", liveProvider: nil, openAIKey: false) == ["DeepSeek"])
        // Local and Demo models keep frames on the Mac.
        #expect(Disclosure.recipients(provider: "Local", liveProvider: nil, openAIKey: false).isEmpty)
        #expect(Disclosure.recipients(provider: "Demo", liveProvider: nil, openAIKey: true) == ["OpenAI"])
        #expect(Disclosure.list(["A", "B"]) == "A、B")
    }

    /// The Live model's company is named only while Live is on: the Demo model
    /// with Live off must not say the screen goes to Google.
    @Test func firstRunNamesTheLiveModelOnlyWhileLiveIsOn() {
        let demoLiveOff = Disclosure.firstRun(provider: "Demo", model: "demo", liveProvider: "gemini-live:gemini-4-live",
                                              liveOn: false, openAIKey: false)
        #expect(!demoLiveOff.contains("Google") && demoLiveOff.contains("仅在本机"))
        #expect(Disclosure.firstRun(provider: "Demo", model: "demo", liveProvider: "gemini-live:gemini-4-live",
                                    liveOn: true, openAIKey: false).contains("发送给 Google"))
        #expect(Disclosure.firstRun(provider: "OpenAI", model: "gpt-6-luna", liveProvider: "gemini-live:gemini-4-live",
                                    liveOn: false, openAIKey: true)
            == "Freefall 运行期间会将屏幕、语音和当前应用中的文字发送给 OpenAI。")
        #expect(Disclosure.firstRun(provider: "Anthropic", model: nil, liveProvider: "gemini-live:gemini-4-live",
                                    liveOn: true, openAIKey: false).contains("发送给 Anthropic、Google"))
    }

    /// The ChatGPT plan sends screenshots to OpenAI through the Codex CLI, with
    /// no OpenAI key saved: it must never read as "stays on 本机".
    @Test func chatGPTPlanNamesOpenAIWithoutAKey() {
        #expect(Disclosure.company(vendor: "chatgpt") == "OpenAI" && Disclosure.company(vendor: "codex") == "OpenAI")
        #expect(Disclosure.recipients(provider: ChatGPTPlan.providerName, liveProvider: nil, openAIKey: false) == ["OpenAI"])
        let text = Disclosure.firstRun(provider: ChatGPTPlan.providerName, model: nil, liveProvider: "gemini-live:gemini-4-live",
                                       liveOn: false, openAIKey: false)
        #expect(text == "Freefall 运行期间会将屏幕、语音和当前应用中的文字发送给 OpenAI。")
        #expect(Disclosure.menuBarTitle(capture: .screen, targetApp: nil,
                                        recipients: Disclosure.recipients(provider: ChatGPTPlan.providerName, liveProvider: nil,
                                                                          openAIKey: false)) == "屏幕 → OpenAI")
    }

    /// Picking DeepSeek (planner, and push to talk when no OpenAI key is
    /// saved) adds DeepSeek: nothing goes there until the user agrees to a
    /// disclosure that names it.
    @Test func switchingToDeepSeekAsksAgainAndNamesIt() {
        var consent = Disclosure.Consent()
        consent.accept(Disclosure.recipients(provider: "OpenAI", liveProvider: nil, openAIKey: true))
        let deepseek = Disclosure.recipients(provider: "DeepSeek", model: "deepseek-flash", liveProvider: nil, openAIKey: false)
        #expect(deepseek == ["DeepSeek"])
        #expect(!consent.covers(deepseek) && consent.unaccepted(deepseek) == ["DeepSeek"])
        #expect(Disclosure.newRecipientsLine(consent.unaccepted(deepseek)) == "自上次确认后，数据接收方有变更：DeepSeek。")
        // With an OpenAI key saved, push to talk and the safety check use OpenAI: both named.
        #expect(Disclosure.recipients(provider: "DeepSeek", model: nil, liveProvider: nil, openAIKey: true) == ["DeepSeek", "OpenAI"])
        // A DeepSeek model routed through OpenRouter names both.
        #expect(Disclosure.recipients(provider: "OpenRouter", model: "deepseek/deepseek-chat", liveProvider: nil, openAIKey: false)
            == ["OpenRouter（DeepSeek 模型）"])
    }

    /// Turning Live on adds the Live model's company: the accepted set does
    /// not cover it, so the app asks again and names who is new.
    @Test func liveOnAddsGoogleAndAsks() {
        var consent = Disclosure.Consent()
        let liveOff = Disclosure.recipients(provider: "OpenAI", liveProvider: nil, openAIKey: false)
        let liveOn = Disclosure.recipients(provider: "OpenAI", liveProvider: "gemini-live:gemini-4-live", openAIKey: false)
        #expect(!consent.covers(liveOff))  // first run: always asks
        consent.accept(liveOff)
        #expect(consent.covers(liveOff))
        #expect(!consent.covers(liveOn) && consent.unaccepted(liveOn) == ["Google"])
        #expect(Disclosure.newRecipientsLine(consent.unaccepted(liveOn)) == "自上次确认后，数据接收方有变更：Google。")
        consent.accept(liveOn)
        #expect(consent.covers(liveOn) && consent.covers(liveOff))
        #expect(Disclosure.newRecipientsLine([]) == nil)
        // The Demo model with Live off sends nothing, but the first run still asks once.
        var demo = Disclosure.Consent()
        let demoOff = Disclosure.recipients(provider: "Demo", liveProvider: nil, openAIKey: false)
        #expect(demoOff.isEmpty && !demo.covers(demoOff))
        demo.accept(demoOff)
        #expect(demo.covers(demoOff))
        #expect(!demo.covers(Disclosure.recipients(provider: "Demo", liveProvider: "gemini-live:gemini-4-live", openAIKey: false)))
    }

    /// Switching to a new company asks; switching back to one already
    /// accepted does not.
    @Test func switchingBackToAnAcceptedCompanyDoesNotAsk() {
        var consent = Disclosure.Consent()
        let openAI = Disclosure.recipients(provider: "OpenAI", liveProvider: nil, openAIKey: false)
        let anthropic = Disclosure.recipients(provider: "Anthropic", liveProvider: nil, openAIKey: false)
        consent.accept(openAI)
        #expect(!consent.covers(anthropic) && consent.unaccepted(anthropic) == ["Anthropic"])
        consent.accept(anthropic)
        #expect(consent.covers(openAI))  // back to OpenAI: no new disclosure
        #expect(consent.covers(anthropic))
        #expect(consent.stored == ["Anthropic", "OpenAI"])
    }

    /// Accepted "仅在本机" with the Demo model, then switched to
    /// OpenAI: a new company, so the app asks before anything goes there.
    @Test func demoToOpenAIAsks() {
        var consent = Disclosure.Consent()
        consent.accept(Disclosure.recipients(provider: "Demo", liveProvider: nil, openAIKey: false))
        let openAI = Disclosure.recipients(provider: "OpenAI", model: "gpt-6-luna", liveProvider: nil, openAIKey: false)
        #expect(!consent.covers(openAI) && consent.unaccepted(openAI) == ["OpenAI"])
        // Saving an OpenAI key (speech-to-text, safety check) also adds OpenAI.
        #expect(!consent.covers(Disclosure.recipients(provider: "Demo", liveProvider: nil, openAIKey: true)))
    }

    /// The Local model stays "on 本机" only when Ollama listens on a
    /// loopback address; any other host is named.
    @Test func nonLoopbackOllamaIsNotThisMac() {
        #expect(Disclosure.recipients(provider: "Local", liveProvider: nil, openAIKey: false).isEmpty)
        for url in ["http://localhost:11434/v1", "http://127.0.0.1:11434/v1", "http://[::1]:11434/v1"] {
            #expect(Disclosure.recipients(provider: "Local", liveProvider: nil, openAIKey: false, localBaseURL: url).isEmpty)
        }
        let remote = Disclosure.recipients(provider: "Local", liveProvider: nil, openAIKey: false,
                                           localBaseURL: "https://gpu-box.example.net/v1")
        #expect(remote == ["Ollama 服务器 gpu-box.example.net"])
        #expect(Disclosure.firstRun(recipients: remote).contains("发送给 Ollama 服务器 gpu-box.example.net"))
        #expect(!Disclosure.firstRun(recipients: remote).contains("本机"))
        #expect(Disclosure.recipients(provider: "Local", liveProvider: nil, openAIKey: false,
                                      localBaseURL: "http://192.168.1.20:11434/v1") == ["Ollama 服务器 192.168.1.20"])
        #expect(!Disclosure.isLoopback(host: "127.example.com") && Disclosure.isLoopback(host: "127.0.0.2"))
        // A remote Ollama is a new recipient: accepting "本机" does not cover it.
        var consent = Disclosure.Consent()
        consent.accept([])
        #expect(!consent.covers(remote))
        // Where the brain reads it: the variable first, then the config file.
        let toml = "provider = \"ollama:x\"\n[base_urls]\nollama = \"http://gpu-box.example.net:11434/v1\" # remote\n"
        #expect(Disclosure.ollamaBaseURL(env: [:], configText: toml) == "http://gpu-box.example.net:11434/v1")
        #expect(Disclosure.ollamaBaseURL(env: ["FREEFALL_OLLAMA_BASE_URL": "http://10.0.0.5/v1"], configText: toml)
            == "http://10.0.0.5/v1")
        #expect(Disclosure.ollamaBaseURL(env: [:], configText: "base_urls.ollama = 'http://h/v1'\n") == "http://h/v1")
        #expect(Disclosure.ollamaBaseURL(env: [:], configText: "[base_urls]\nopenai = \"x\"\n") == nil)
        #expect(Disclosure.ollamaBaseURL(env: [:], configText: nil) == nil)
    }

    /// Stored as the accepted set; an install that accepted the old plain
    /// flag counts as accepted for the current recipients (Live off).
    @Test func consentLoadsTheSetOrMigratesTheOldFlag() {
        #expect(Disclosure.Consent.load(stored: ["OpenAI"], legacyAccepted: true, legacyRecipients: { ["X"] }).stored == ["OpenAI"])
        let migrated = Disclosure.Consent.load(stored: nil, legacyAccepted: true, legacyRecipients: { ["OpenAI"] })
        #expect(migrated.covers(["OpenAI"]))
        #expect(!migrated.covers(["OpenAI", "Google"]))  // Live on still asks
        #expect(Disclosure.Consent.load(stored: nil, legacyAccepted: false, legacyRecipients: { ["OpenAI"] }).accepted == nil)
        #expect(Disclosure.Consent.load(stored: [], legacyAccepted: false, legacyRecipients: { [] }).covers([]))
    }

    /// A router passes the request to another company: name both.
    @Test func routedModelsNameTheModelsCompany() {
        #expect(Disclosure.recipients(provider: "OpenRouter", model: "google/gemini-3.1-flash-lite", liveProvider: nil, openAIKey: false)
            == ["OpenRouter（Google 模型）"])
        #expect(Disclosure.recipients(provider: "OpenRouter", model: "anthropic/claude-haiku-5.5",
                                      liveProvider: "gemini-live:gemini-4-live", openAIKey: true)
            == ["OpenRouter（Anthropic 模型）", "Google", "OpenAI"])
        #expect(Disclosure.plannerName(provider: "OpenRouter", model: "someone-new/model") == "OpenRouter")
        #expect(Disclosure.plannerName(provider: "OpenAI", model: "gpt-6-luna") == "OpenAI")
        #expect(Disclosure.plannerName(provider: "Local", model: "qwen/qwen2.5vl") == nil)  // stays on the Mac
        #expect(Disclosure.firstRun(recipients: ["OpenRouter（Google 模型）", "OpenAI"])
            == "Freefall 运行期间会将屏幕、语音和当前应用中的文字发送给 OpenRouter（Google 模型）、OpenAI。")
    }

    /// Idle: frames stay with the brain on 本机 until you ask.
    @Test func idleIndicatorSaysSharedWhenYouAsk() {
        #expect(Disclosure.menuBarTitle(capture: .screen, targetApp: nil, recipients: ["OpenAI"], active: false)
            == "仅在你发出请求时共享给 OpenAI")
        #expect(Disclosure.menuBarTitle(capture: .app, targetApp: "Safari", recipients: ["OpenAI", "Google"], active: false)
            == "仅在你发出请求时共享给 OpenAI、Google")
        #expect(Disclosure.indicator(capture: .screen, targetApp: nil, recipients: ["OpenAI"], active: false)
            .hasPrefix("仅在你发出请求时共享屏幕、语音和应用文字给 OpenAI"))
        #expect(!Disclosure.indicator(capture: .screen, targetApp: nil, recipients: ["OpenAI"], active: false).contains("正在将"))
        #expect(Disclosure.menuBarTitle(capture: .app, targetApp: nil, recipients: ["OpenAI"]) == "隐私模式：尚未选择应用")
        #expect(Disclosure.menuBarTitle(capture: .screen, targetApp: nil, recipients: []) == "保留在本机")
    }

    @Test func indicatorSaysWhatAndToWhom() {
        #expect(Disclosure.indicator(capture: .screen, targetApp: nil, recipients: ["OpenAI"])
            == "正在将屏幕、语音和应用文字发送给 OpenAI")
        #expect(Disclosure.indicator(capture: .app, targetApp: "Safari", recipients: ["OpenAI", "Google"])
            == "隐私模式：正在仅向 OpenAI、Google 发送 Safari 的内容")
        #expect(Disclosure.indicator(capture: .app, targetApp: nil, recipients: ["OpenAI"]).contains("选择要共享的应用"))
        #expect(Disclosure.indicator(capture: .screen, targetApp: nil, recipients: []) == "屏幕、语音和应用文字均保留在本机")
        #expect(Disclosure.menuBarTitle(capture: .screen, targetApp: nil, recipients: ["OpenAI", "Google"]) == "屏幕 → OpenAI、Google")
        #expect(Disclosure.menuBarTitle(capture: .app, targetApp: "Safari", recipients: ["OpenAI"]) == "Safari → OpenAI")
    }

    @Test func sessionCreateCarriesCaptureAndConfirmations() throws {
        let d = DisplayInfo(id: 1, widthPt: 100, heightPt: 100, scale: 2, originX: 0, originY: 0)
        let screen = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            SessionCreate(displays: [d], mode: .background, inputBackend: "ax+pid"))) as? [String: Any]
        #expect(screen?["capture"] as? String == "screen")
        #expect(screen?["confirmations"] == nil)  // default on: not sent
        let priv = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            SessionCreate(displays: [d], mode: .background, inputBackend: "ax+pid", targetApp: "FixtureApp",
                          capture: .app, confirmations: false))) as? [String: Any]
        #expect(priv?["capture"] as? String == "app")
        #expect(priv?["confirmations"] as? Bool == false)
    }

    /// Public #1250: the planner, safety check and speech-to-text a connected
    /// brain reports are named, so a brain started by hand with an OpenAI key
    /// in its shell never sends to OpenAI under "Stays on this Mac".
    @Test func whatTheConnectedBrainReportsIsNamed() {
        func r(_ specs: [String], openAIKey: Bool = false, baseURL: @escaping (String) -> String? = { _ in nil }) -> [String] {
            Disclosure.recipients(provider: "Local", liveProvider: nil, openAIKey: openAIKey,
                                  brainSpecs: specs, baseURL: baseURL)
        }
        #expect(r(["ollama:qwen2.5vl:7b", "local", "off"]).isEmpty)
        #expect(r(["ollama:qwen2.5vl:7b", "heuristic", "whisper-local", "parakeet:v3"]).isEmpty)
        #expect(r(["ollama:qwen2.5vl:7b", "openai:gpt-6-luna", "openai:gpt-4o-mini-transcribe"]) == ["OpenAI"])
        #expect(r(["anthropic:claude-sonnet-5", "openai:gpt-6-luna"]) == ["Anthropic", "OpenAI"])
        #expect(r(["structured:openrouter:google/gemini-2.5-flash"]) == ["OpenRouter（Google 模型）"])
        #expect(r(["jev:openrouter:typesafe/jev-1.14"]) == ["OpenRouter"])
        #expect(r(["jev"]) == ["TypeSafe"])
        #expect(r(["groq:whisper-large-v3"]) == ["Groq"])
        #expect(r(["someco:model"]) == ["someco"])  // unknown here: named by its id, never left out
        #expect(r([Disclosure.unknownSpeechSpec]) == ["未知语音识别服务"])
        #expect(r(["nemotron"]).isEmpty)  // its default address is this Mac
        #expect(r(["nemotron"], baseURL: { _ in "http://127.0.0.1:8000/v1" }).isEmpty)
        #expect(r(["nemotron"], baseURL: { _ in "http://gpu-box.lan:8000/v1" }) == ["Nemotron 服务器 gpu-box.lan"])
        #expect(r(["openai:gpt-6-luna"], openAIKey: true) == ["OpenAI"])  // named once
        // The same names as the app's own settings, so a brain the app started asks nothing new.
        #expect(Disclosure.recipients(provider: "OpenRouter", model: "google/gemini-3.1-flash-lite", liveProvider: nil,
                                      openAIKey: false, brainSpecs: ["openrouter:google/gemini-3.1-flash-lite", "local"])
            == ["OpenRouter（Google 模型）"])
        #expect(Disclosure.recipients(provider: "Local", liveProvider: nil, openAIKey: false,
                                      localBaseURL: "http://gpu-box.lan:11434",
                                      brainSpecs: ["ollama:qwen2.5vl:7b"], baseURL: { _ in "http://gpu-box.lan:11434" })
            == ["Ollama 服务器 gpu-box.lan"])
    }

    @Test func geminiDeciderNamesGoogle() {
        // A Gemini Decision safety check gets the action, the task and the newest frame.
        #expect(Disclosure.recipients(provider: "Anthropic", liveProvider: nil, openAIKey: false,
                                      decider: "gemini-decision:gemini-decision-2") == ["Anthropic", "Google"])
        #expect(Disclosure.recipients(provider: "Gemini", liveProvider: nil, openAIKey: true, decider: "gemini-decision")
            == ["Google", "OpenAI"])
        #expect(Disclosure.firstRun(provider: "Anthropic", model: nil, liveProvider: "gemini-live:gemini-4-live", liveOn: false,
                                    openAIKey: false, decider: "gemini-decision").contains("发送给 Anthropic、Google"))
        #expect(Disclosure.deciderCompany("structured:gemini:gemini-3.1-flash-lite") == "Google")
        #expect(Disclosure.deciderCompany("gemini:gemini-decision-2") == "Google")
        #expect(Disclosure.deciderCompany("jev") == "TypeSafe")
        #expect(Disclosure.deciderCompany("jev:openrouter:typesafe/jev-1.14") == "OpenRouter")
        // The default OpenAI Decisions checker is named by the OpenAI key, as before; offline ones by nobody.
        for spec in ["openai:gpt-6-luna", "structured:openai:gpt-6-luna", "local", "nemotron", "fake", "", "  "] {
            #expect(Disclosure.deciderCompany(spec) == nil)
        }
        #expect(Disclosure.recipients(provider: "Anthropic", liveProvider: nil, openAIKey: false, decider: "openai:gpt-6-luna")
            == ["Anthropic"])
        // A user who accepted Anthropic only is asked again before a Gemini decider gets anything.
        let consent = Disclosure.Consent(accepted: ["Anthropic"])
        #expect(!consent.covers(Disclosure.recipients(provider: "Anthropic", liveProvider: nil, openAIKey: false,
                                                      decider: "gemini-decision")))
    }

    @Test func deciderSpecComesFromTheEnvironmentThenTheConfigFile() {
        let toml = """
            provider = "anthropic:claude-haiku-5-5"
            decider = "gemini-decision:gemini-decision-2"  # safety check
            [base_urls]
            decider = "x"
            """
        #expect(Disclosure.deciderSpec(env: [:], configText: toml) == "gemini-decision:gemini-decision-2")
        #expect(Disclosure.deciderSpec(env: ["FREEFALL_DECIDER": "local"], configText: toml) == "local")
        #expect(Disclosure.deciderSpec(env: [:], configText: "[base_urls]\ndecider = \"x\"\n") == nil)
        #expect(Disclosure.deciderSpec(env: [:], configText: nil) == nil)
        // Base URLs read the same way as before.
        #expect(Disclosure.baseURL(vendor: "ollama", env: [:], configText: "[base_urls]\nollama = \"http://gpu:11434/v1\"\n")
            == "http://gpu:11434/v1")
        #expect(Disclosure.baseURL(vendor: "ollama", env: [:], configText: "base_urls.ollama = \"http://a/v1\"\n")
            == "http://a/v1")
    }
}

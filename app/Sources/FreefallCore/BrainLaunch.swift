import CryptoKit
import Foundation

/// Pure logic for starting the local brain from the app: which provider spec,
/// which keys, which command, and what to tell the user when it fails.
/// The process itself lives in FreefallClient/BrainProcess.swift.
public enum BrainLaunch {
    /// A provider the app offers, with the brain's vendor prefix and key name.
    public struct Provider: Equatable, Sendable {
        public let name: String  // stable provider key stored in UserDefaults
        public let vendor: String  // brain spec prefix
        public let keyAccount: String?  // Keychain account = env var name
        public let defaultModel: String
        public let keyHint: String  // where to get a key, plain words
        /// User-facing label; `name` remains the stable preference/provider key.
        public var displayName: String {
            switch name {
            case "Local": return "本地（Ollama）"
            case "Demo": return "演示"
            case CustomModel.providerName: return "自定义"
            default: return name
            }
        }
        /// Replays a fixed script without looking at the screen: dry run only.
        public var scripted: Bool { vendor == "fake" }
    }

    /// What a change of provider, model or key does to a running setup.
    public enum SettingsChange: Equatable, Sendable {
        /// Nothing is connected (first run): the next connect uses the new settings.
        case nothing
        /// A brain someone else started: reopen the session (re-applies the mode; Demo = dry run).
        case reconnect
        /// The brain the app started: stop it and start it again with the new model and keys.
        case restart
    }

    public static func settingsChange(brainRunning: Bool, sessionOpen: Bool) -> SettingsChange {
        if brainRunning { return .restart }
        return sessionOpen ? .reconnect : .nothing
    }

    /// The mode a session really gets. The Demo model is always a dry run (its
    /// script would click and type blindly) or Guide (which never acts), and
    /// Drive needs consent.
    public static func effectiveMode(requested: InputMode, provider name: String, driveConsent: Bool) -> InputMode {
        if provider(named: name).scripted { return requested == .guide ? .guide : .dryRun }
        if requested == .drive && !driveConsent { return .background }
        return requested
    }

    public static let providers: [Provider] = [
        Provider(name: "OpenRouter", vendor: "openrouter", keyAccount: "OPENROUTER_API_KEY",
                 defaultModel: "google/gemini-3.1-flash-lite", keyHint: "一个密钥即可使用多种模型：openrouter.ai/keys"),
        Provider(name: "OpenAI", vendor: "openai", keyAccount: "OPENAI_API_KEY",
                 defaultModel: "gpt-6-luna", keyHint: "platform.openai.com/api-keys"),
        Provider(name: "Anthropic", vendor: "anthropic", keyAccount: "ANTHROPIC_API_KEY",
                 defaultModel: "claude-haiku-5-5", keyHint: "console.anthropic.com/settings/keys"),
        Provider(name: "Gemini", vendor: "gemini", keyAccount: "GEMINI_API_KEY",
                 defaultModel: "gemini-3.1-flash-lite", keyHint: "aistudio.google.com/apikey"),
        Provider(name: "DeepSeek", vendor: "deepseek", keyAccount: "DEEPSEEK_API_KEY",
                 defaultModel: "deepseek-flash", keyHint: "platform.deepseek.com/api_keys"),
        Provider(name: "Local", vendor: "ollama", keyAccount: nil,
                 defaultModel: "qwen2.5vl:7b", keyHint: "使用这台 Mac 上的 Ollama，无需密钥"),
        Provider(name: ChatGPTPlan.providerName, vendor: "chatgpt", keyAccount: nil,
                 defaultModel: "default", keyHint: "使用你自己的 Codex CLI（codex login），无需 API 密钥"),
        Provider(name: CustomModel.providerName, vendor: "custom", keyAccount: nil,
                 defaultModel: "", keyHint: "每条自定义配置使用独立的密钥"),
        Provider(name: "Demo", vendor: "fake", keyAccount: nil,
                 defaultModel: "demo", keyHint: "体验用的固定演示模型：无需密钥，也不联网"),
    ]

    /// Built-in Keychain accounts. Custom profiles have individual accounts.
    public static var keyAccounts: [String] { providers.compactMap(\.keyAccount) }

    /// The accounts handed to the brain the app starts: the selected
    /// provider's key, the Live model's key, and the OpenAI key, which the
    /// brain uses for push-to-talk speech-to-text and the safety checker (it
    /// falls back to an offline checker without one). Other saved keys stay
    /// in the Keychain.
    public static func brainKeyAccounts(provider name: String, liveProvider: String) -> [String] {
        let liveVendor = liveProvider.split(separator: ":").first.map { $0.lowercased() } ?? ""
        let liveKey = ["gemini-live": "GEMINI_API_KEY", "gemini": "GEMINI_API_KEY",
                       "openai-realtime": "OPENAI_API_KEY", "realtime": "OPENAI_API_KEY",
                       "openai": "OPENAI_API_KEY"][liveVendor]
        var out: [String] = []
        for a in [provider(named: name).keyAccount, liveKey, "OPENAI_API_KEY"].compactMap({ $0 }) where !out.contains(a) {
            out.append(a)
        }
        return out
    }

    /// A model API key the app's own environment may carry (exported in a
    /// shell the app was opened from, or set with launchctl): any `*_API_KEY`
    /// and every Keychain account name, in any case (public #1220).
    static func isInheritedAPIKeyEnv(_ name: String) -> Bool {
        let upper = name.uppercased()
        return upper.hasSuffix("_API_KEY") || keyAccounts.contains(upper)
    }

    /// Environment for the brain the app starts: the app's own environment
    /// without inherited model API keys (public #1220: the app names only the
    /// companies whose key is saved in it, so only those keys may reach its
    /// brain), plus the Keychain keys (child process only; never arguments,
    /// files or the WebSocket), plus the key names (never values) so the brain
    /// can say where its key came from, plus the exit-with-app switch: the
    /// brain quits when the app closes its stdin, so a crashed app never
    /// leaves a brain with stale keys behind. A brain started by hand keeps
    /// its own environment; this is only the app's launch.
    public static func childEnvironment(base: [String: String], keys: [String: String],
                                        custom: CustomModel? = nil, ownerToken: String? = nil) -> [String: String] {
        var env = base.filter { !isInheritedAPIKeyEnv($0.key) }
        env.removeValue(forKey: ownerTokenEnv)  // only the token made for this launch
        env["FREEFALL_CUSTOM_BASE_URL"] = custom?.baseURL
        env["FREEFALL_CUSTOM_FORMAT"] = custom?.format.rawValue
        env[CustomModel.keyVariable] = nil
        var given = keys.filter { !$0.value.isEmpty && !$0.key.hasPrefix("custom.") }
        if let custom, let value = keys[custom.account], !value.isEmpty { given[CustomModel.keyVariable] = value }
        for (k, v) in given { env[k] = v }
        if let ownerToken { env[ownerTokenEnv] = ownerToken }
        env["FREEFALL_APP_KEYS"] = given.keys.sorted().joined(separator: ",")
        env["FREEFALL_EXIT_WITH_APP"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        return env
    }

    /// The brain reads its owner token from here once at start and removes
    /// it from its environment (public #958).
    public static let ownerTokenEnv = "FREEFALL_OWNER_TOKEN"

    /// A fresh owner token for each brain the app starts: 32 random bytes
    /// as hex. The app sends it in session.create so the brain knows the
    /// session is the app that started it, the only client whose Drive
    /// consent, confirmations and Live provider count as the user's
    /// settings. Kept in memory only: never in arguments, files or logs.
    public static func newOwnerToken() -> String {
        var rng = SystemRandomNumberGenerator()  // the system CSPRNG
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
    }

    /// Who signs an owner proof. The two labels keep the app's proof from
    /// being replayed as the brain's (src/freefall/server/__init__.py).
    public enum OwnerRole: String, Sendable {
        case app = "freefall owner app\n"
        case brain = "freefall owner brain\n"
    }

    /// hex HMAC-SHA256(token, role + nonce). The token never crosses the
    /// socket: the app sends a fresh nonce and its proof in session.create,
    /// and opens nothing to a brain whose session.created lacks the brain's.
    public static func ownerProof(token: String, role: OwnerRole, nonce: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data((role.rawValue + nonce).utf8),
                                                  using: SymmetricKey(data: Data(token.utf8)))
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    /// What the app says when another program holds the port of the brain it
    /// would start. That program gets no session.
    public static func foreignListenerNote(url: String) -> String {
        let place = localEndpoint(url).map { "port \($0.port)" } ?? "the brain's port"
        return "Another program is using \(place), so Freefall did not connect to it. Quit that program, "
            + "or to use a brain you started yourself, turn off Start the brain automatically in Settings > Brain."
    }

    /// What the app says when auto-start is on but the brain it started is
    /// not there to prove itself; it opens no session then.
    public static let ownBrainMissingNote = "The brain Freefall started is not running, so Freefall did not connect. Retry, "
        + "or to use a brain you started yourself, turn off Start the brain automatically in Settings > Brain."

    /// Constant-time comparison of two proofs.
    public static func proofsMatch(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// In-memory fingerprint of the keys a brain was started with, so a
    /// changed key restarts it. Hasher is seeded per process; never persisted.
    public static func fingerprint(_ keys: [String: String]) -> Int {
        var h = Hasher()
        for (k, v) in keys.filter({ !$0.value.isEmpty }).sorted(by: { $0.key < $1.key }) {
            h.combine(k)
            h.combine(v)
        }
        return h.finalize()
    }

    /// Plain words when the app talks to a brain it did not start: keys saved
    /// in the app are not pushed to it.
    public static func externalBrainNote(brainURL: String, provider name: String, keySaved: Bool) -> String {
        let p = provider(named: name)
        var note = "正在使用已运行于 \(brainURL) 的脑端服务。"
        if let account = p.keyAccount, keySaved {
            note += "Freefall 已保存你的 \(p.name) 密钥，但该脑端服务由应用外部启动，使用其自身环境变量（\(account)）。"
        }
        return note
    }

    /// Scrub key values and common token shapes from text shown in the UI.
    public static func redact(_ text: String, secrets: [String]) -> String {
        var t = text
        for s in secrets where s.count >= 8 { t = t.replacingOccurrences(of: s, with: "[redacted]") }
        let patterns = [(#"\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]{6,}"#, "$1 [redacted]"),
                        (#"\bsk-[A-Za-z0-9_\-]{8,}"#, "[redacted]"),
                        (#"\bAIza[0-9A-Za-z_\-]{30,}"#, "[redacted]"),
                        (#"([?&](?:key|api[_-]?key|access[_-]?token|token)=)[^&\s"']+"#, "$1[redacted]")]
        for (p, r) in patterns {
            t = t.replacingOccurrences(of: p, with: r, options: [.regularExpression, .caseInsensitive])
        }
        return t
    }

    public static func provider(named name: String) -> Provider {
        providers.first { $0.name.lowercased() == name.lowercased() }
            ?? (name.caseInsensitiveCompare(ChatGPTPlan.legacyProviderName) == .orderedSame
                ? providers.first { $0.vendor == "chatgpt" } : nil)
            ?? providers[0]
    }

    /// "OpenRouter" + "google/gemini-3.1-flash-lite" -> "openrouter:google/gemini-3.1-flash-lite".
    public static func spec(provider name: String, model: String) -> String {
        let p = provider(named: name)
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(p.vendor):\(m.isEmpty ? p.defaultModel : m)"
    }

    /// An absolute WebSocket endpoint from the app's Brain settings.
    public static func sessionURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["ws", "wss"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.fragment == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        return components.url
    }

    /// Host and port when the brain URL points at this Mac (the only case the app starts a brain).
    public static func localEndpoint(_ urlString: String) -> (host: String, port: Int)? {
        guard let u = URL(string: urlString), let host = u.host?.lowercased(),
              ["127.0.0.1", "localhost", "::1"].contains(host) else { return nil }
        return (host == "localhost" ? "127.0.0.1" : host, u.port ?? 8765)
    }

    /// Where `make app` / `scripts/install.sh` recorded the brain.
    public struct Install: Codable, Equatable, Sendable {
        public var python: String?
        public var root: String?
        public init(python: String? = nil, root: String? = nil) {
            self.python = python
            self.root = root
        }
    }

    public struct Command: Equatable, Sendable {
        public var executable: String
        public var arguments: [String]
        /// True for the brain shipped inside Freefall.app (the DMG build).
        public var bundled = false
    }

    /// The brain shipped inside Freefall.app by scripts/build_dmg.sh: a
    /// relocatable CPython with the pinned brain in its site-packages.
    public static let bundledBrainDir = "Contents/Resources/brain"
    public static func bundledPython(bundlePath: String) -> String {
        bundlePath + "/" + bundledBrainDir + "/python/bin/python3"
    }

    /// Flags for the bundled interpreter: -I isolates it from the user's
    /// Python (no PYTHON* variables, user site-packages or current folder on
    /// the path), -B never writes bytecode into the signed bundle (it ships
    /// compiled), -u keeps the log unbuffered (-I ignores PYTHONUNBUFFERED).
    public static let bundledFlags = ["-I", "-B", "-u"]

    public enum LaunchError: Error, Equatable {
        case notInstalled
    }

    /// The repo root when the app runs from `<root>/app/build/Freefall.app`.
    public static func rootNextTo(bundlePath: String) -> String {
        URL(fileURLWithPath: bundlePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().path
    }

    /// Voice settings for the brain the app starts. `local` keeps the audio on
    /// this Mac: speech-to-text goes to a Whisper server on 127.0.0.1 (the
    /// brain refuses any other host). `language` is an ISO 639-1 code, "" =
    /// detect. Command and setting names stay English whatever it is.
    public struct Voice: Equatable, Sendable {
        public var local: Bool
        public var language: String
        /// A speech model the brain runs on this Mac (LocalSpeechModel id),
        /// "" = none. When set it is the speech-to-text, whatever `local` says.
        public var model: String
        public init(local: Bool = false, language: String = "", model: String = "") {
            self.local = local
            self.language = language
            self.model = model
        }

        public static let localSTT = "whisper-local"
        public static let localURL = "http://127.0.0.1:8178/v1"

        /// Names shown in Settings > Voice; codes are the values Whisper expects.
        public static let languages: [(code: String, name: String)] = [
            ("", "自动检测"), ("en", "英语"), ("es", "西班牙语"), ("fr", "法语"),
            ("de", "德语"), ("pt", "葡萄牙语（巴西）"), ("ar", "阿拉伯语"), ("hi", "印地语"),
            ("zh", "中文"), ("ja", "日语"), ("ko", "韩语"), ("ru", "俄语"),
        ]

        /// Extra `serve` arguments. Only known codes pass, so a stored value
        /// can never inject another flag.
        public var serveArguments: [String] {
            var out: [String] = []
            if let m = LocalSpeechModel.named(model) {
                out += ["--stt", m.id]  // a speech model the brain runs itself
            } else if local {
                out += ["--stt", Self.localSTT]
            }
            if Self.languages.contains(where: { $0.code == language && !$0.code.isEmpty }) {
                out += ["--stt-language", language]
            }
            return out
        }

        /// Whether the disclosure may say "your voice stays on this Mac" and
        /// leave out the Live model's company. The setting alone is not
        /// enough (a brain someone else started ignores it, and our own may
        /// not have restarted yet): true only when the connected brain
        /// reported local speech-to-text (`session.created.voice_local`).
        /// Before it reports, or for an older brain, false.
        public static func staysLocal(brainReported: Bool?) -> Bool { brainReported == true }
    }

    /// Pick the command: the brain bundled in the app (DMG build), then the
    /// recorded venv Python, then the venv next to the app, then `uv run` in
    /// the repo. `exists` is injected for tests.
    public static func command(install: Install?, bundlePath: String, uvCandidates: [String],
                               host: String, port: Int, providerSpec: String, extraArguments: [String] = [],
                               exists: (String) -> Bool) throws -> Command {
        let serve = ["-m", "freefall.cli", "serve", "--host", host, "--port", String(port), "--provider", providerSpec]
            + extraArguments
        return try pythonCommand(serve, install: install, bundlePath: bundlePath, uvCandidates: uvCandidates,
                                 exists: exists)
    }

    /// Any `freefall-client` subcommand (Settings > Voice runs `speech-model`), with the
    /// same Python as the brain: the one bundled in the app first.
    public static func tool(install: Install?, bundlePath: String, uvCandidates: [String], arguments: [String],
                            exists: (String) -> Bool) throws -> Command {
        try pythonCommand(["-m", "freefall.cli"] + arguments, install: install, bundlePath: bundlePath,
                          uvCandidates: uvCandidates, exists: exists)
    }

    /// The same interpreter search for any `python ARGS` (the updater runs
    /// `-m freefall.cli update ...` with it).
    public static func pythonCommand(_ pythonArguments: [String], install: Install?, bundlePath: String,
                                     uvCandidates: [String], exists: (String) -> Bool) throws -> Command {
        let cli = pythonArguments
        let bundled = bundledPython(bundlePath: bundlePath)
        if exists(bundled) {
            return Command(executable: bundled, arguments: bundledFlags + cli, bundled: true)
        }
        let nearRoot = rootNextTo(bundlePath: bundlePath)
        let roots = [install?.root, nearRoot].compactMap { $0 }.filter { exists($0 + "/pyproject.toml") }
        let pythons = [install?.python] + roots.map { $0 + "/.venv/bin/python" }
        if let py = pythons.compactMap({ $0 }).first(where: exists) {
            return Command(executable: py, arguments: cli)
        }
        if let root = roots.first, let uv = uvCandidates.first(where: exists) {
            return Command(executable: uv, arguments: ["run", "--quiet", "--project", root, "python"] + cli)
        }
        throw LaunchError.notInstalled
    }

    public static let notInstalledMessage =
        "Freefall 找不到脑端服务。请在 Freefall 文件夹中运行：make app"

    /// Turn the tail of the brain's log into one plain sentence. `bundled`:
    /// the brain shipped inside the app, so the fix is a fresh download, not
    /// `make app`.
    public static func explain(logTail: String, port: Int, bundled: Bool = false) -> String {
        let t = logTail
        if bundled && (t.contains("No module named") || t.contains("ModuleNotFoundError")
            || t.contains("Library not loaded") || t.contains("code signature")) {
            return "Freefall 内置脑端服务已损坏。请重新下载 Freefall 并替换当前应用。"
        }
        if t.contains("No module named") || t.contains("ModuleNotFoundError") {
            return "脑端服务的 Python 环境尚未配置完整。请在 Freefall 文件夹中运行：make app"
        }
        if t.contains("already in use") || t.contains("Address already in use") || t.contains("Errno 48") {
            return "端口 \(port) 已被其他程序占用。请退出占用该端口的程序，或在设置中更改脑端服务地址。"
        }
        if t.contains("must be private") {
            return "文件夹 ~/.freefall 对其他用户开放。请运行：chmod 700 ~/.freefall"
        }
        if t.contains("requires a different Python") || t.contains("SyntaxError") {
            return "脑端服务需要 Python 3.11 或更高版本。请运行：make app"
        }
        let last = t.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        if let last, !last.isEmpty {
            return "脑端服务已停止：\(last.prefix(160))"
        }
        return "脑端服务未能启动。请查看 ~/Library/Logs/Freefall/brain.log"
    }
}

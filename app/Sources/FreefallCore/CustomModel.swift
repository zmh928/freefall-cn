import Foundation

/// Only non-secret metadata is Codable. A profile's name and model ID are
/// user input, never provider identifiers, environment names or Keychain IDs.
public struct CustomModel: Codable, Identifiable, Equatable, Sendable {
    public static let providerName = "Custom"
    public static let keyVariable = "FREEFALL_CUSTOM_API_KEY"

    public enum Format: String, Codable, CaseIterable, Sendable {
        case chat, responses, messages
        public var title: String {
            switch self {
            case .chat: return "OpenAI Chat Completions"
            case .responses: return "OpenAI Responses"
            case .messages: return "Anthropic Messages"
            }
        }
        public var path: String {
            switch self {
            case .chat: return "/chat/completions"
            case .responses: return "/responses"
            case .messages: return "/messages"
            }
        }
    }

    public let id: UUID
    public var name: String
    public var format: Format
    public var baseURL: String
    public var model: String
    public var account: String { "custom.\(id.uuidString)" }

    public init(id: UUID = UUID(), name: String = "", format: Format = .responses,
                baseURL: String = "", model: String = "") {
        self.id = id
        self.name = name
        self.format = format
        self.baseURL = baseURL
        self.model = model
    }

    public struct Invalid: LocalizedError {
        public var errorDescription: String?
        public init(_ message: String) { errorDescription = message }
    }

    /// A bare host means /v1. Keep gateway prefixes exactly as supplied;
    /// a pasted full endpoint must match the chosen wire format.
    public func normalizedBase() throws -> String {
        let raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.contains("\\"), !raw.contains(where: { $0.isWhitespace || $0.isNewline }),
              var parts = URLComponents(string: raw), let host = parts.host, !host.isEmpty,
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              !(parts.percentEncodedHost ?? "").contains("%"), !host.contains("@") else {
            throw Invalid("请输入有效的基础地址，不要包含账号、密码、查询参数或片段。")
        }
        guard KeyCheck.brainAllows(baseURL: raw) else {
            throw Invalid("远程接口必须使用 HTTPS，只有本机地址允许 HTTP。")
        }
        parts.scheme = scheme
        parts.host = host.lowercased()
        var path = parts.percentEncodedPath
        while path.last == "/" { path.removeLast() }
        if let match = Format.allCases.first(where: { path.hasSuffix($0.path) }) {
            guard match == format else { throw Invalid("接口路径与所选格式不一致，请检查地址或切换格式。") }
            path.removeLast(match.path.count)
        }
        parts.percentEncodedPath = path.isEmpty ? "/v1" : path
        guard let url = parts.url else { throw Invalid("无法识别基础地址。") }
        return url.absoluteString
    }

    public func validated() throws -> Self {
        var profile = self
        profile.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.name.isEmpty, profile.name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Invalid("请输入配置名称。")
        }
        profile.baseURL = try normalizedBase()
        guard !profile.model.isEmpty, profile.model.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Invalid("请输入中转服务提供的模型 ID。")
        }
        return profile
    }

    public var recipient: String {
        // Even localhost can forward data to another service. Identify the
        // gateway, not the vendor whose wire protocol it happens to implement.
        guard let parts = URLComponents(string: baseURL), let host = parts.host else { return "自定义接口（未配置）" }
        return "自定义接口 \(host)" + (parts.port.map { ":\($0)" } ?? "")
    }
}

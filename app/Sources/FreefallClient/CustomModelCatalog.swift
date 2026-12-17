import Foundation
import FreefallCore

/// Listing a relay's models is independent of the brain, the selected model and
/// the image probe. Never send a prompt or follow a gateway-supplied URL here.
public enum CustomModelCatalog {
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: String
        public let displayName: String?

        public func matches(_ search: String) -> Bool {
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
            return query.isEmpty || id.localizedCaseInsensitiveContains(query)
                || displayName?.localizedCaseInsensitiveContains(query) == true
        }
    }

    public static func fetch(_ draft: CustomModel, key: String) async throws -> [Entry] {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await fetch(draft, key: key) { request in
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard (200..<300).contains(http.statusCode) else { return (http.statusCode, Data()) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 4 * 1024 * 1024 else { throw CustomModel.Invalid("模型列表过大，请手动填写模型 ID。") }
                data.append(byte)
            }
            return (http.statusCode, data)
        }
    }

    /// Use the same URL and authentication rules as the built-in key check,
    /// but never fall back to the vendor's address for an incomplete draft.
    static func fetch(_ draft: CustomModel, key: String,
                      send: (URLRequest) async throws -> (Int, Data)) async throws -> [Entry] {
        let base = try draft.normalizedBase()
        let provider = draft.format == .messages ? "Anthropic" : "OpenAI"
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }),
              case .send(let first, _) = KeyCheck.plan(provider: provider, key: key, baseURL: base),
              let url = first.url else { throw CustomModel.Invalid("请检查基础地址和 API 密钥。") }
        var request = first
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var entries: [Entry] = []
        var seen = Set<String>()
        var cursors = Set<String>()
        while true {
            try Task.checkCancellation()
            let (status, data): (Int, Data)
            do { (status, data) = try await send(request) }
            catch let error as CustomModel.Invalid { throw error }
            catch let error as URLError where error.code == .timedOut { throw CustomModel.Invalid("获取模型超时，请稍后重试。") }
            catch { throw CustomModel.Invalid("无法连接中转服务，请检查网络、基础地址和证书。") }
            try Task.checkCancellation()
            switch status {
            case 200..<300: break
            case 300..<400: throw CustomModel.Invalid("接口要求跳转。为保护密钥，请直接填写最终地址。")
            case 401, 403: throw CustomModel.Invalid("没有读取模型列表的权限，请检查密钥和接口格式。")
            case 404, 405: throw CustomModel.Invalid("未找到 /models 接口，请检查基础地址或手动填写模型 ID。")
            case 429: throw CustomModel.Invalid("请求过于频繁，请稍后重试。")
            default: throw CustomModel.Invalid("获取模型失败（HTTP \(status)），请检查中转服务。")
            }
            let json = try? JSONSerialization.jsonObject(with: data)
            let object = json as? [String: Any]
            guard let rows = (object?["data"] ?? object?["models"] ?? json) as? [Any] else {
                throw CustomModel.Invalid("无法识别返回的模型列表，请检查接口格式。")
            }
            for row in rows {
                let item = row as? [String: Any]
                guard let id = text(item?["id"] ?? item?["model"] ?? row), seen.insert(id).inserted else { continue }
                let name = text(item?["display_name"] ?? item?["name"])
                entries.append(Entry(id: id, displayName: name == id ? nil : name))
            }
            guard object?["has_more"] as? Bool == true else { break }
            // Anthropic pagination: reuse the original URL, not a next-page link.
            guard let cursor = text(object?["last_id"]), cursors.count < 19, cursors.insert(cursor).inserted else {
                throw CustomModel.Invalid("无法完整读取分页列表，请重试或手动填写模型 ID。")
            }
            request.url = url.appending(queryItems: [URLQueryItem(name: "after_id", value: cursor)])
        }
        guard !entries.isEmpty else { throw CustomModel.Invalid("未返回可用模型，请检查密钥权限或手动填写模型 ID。") }
        return entries.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !string.isEmpty, string.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return string
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil) // In particular, x-api-key must not travel to another host.
        }
    }
}

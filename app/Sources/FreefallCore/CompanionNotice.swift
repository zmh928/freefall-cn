import Foundation

/// What the companion says when something goes wrong, in two sizes: a plain
/// line that fits the 40-character overlay label, and the full reason for the
/// answer card. Pure, so every message is testable without a window.
public struct CompanionNotice: Equatable, Sendable {
    /// The overlay label's limit, in characters.
    public static let limit = 40

    /// At most `limit` characters, plain words, never cut mid-word.
    public let short: String
    /// Everything we know, for the answer card.
    public let full: String

    public init(short: String, full: String) {
        self.short = Self.fit(short)
        self.full = full
    }

    /// `text` on one line within `limit` characters: whole words, then "…".
    public static func fit(_ text: String, limit: Int = limit) -> String {
        let one = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard one.count > limit else { return one }
        var out = ""
        for word in one.split(separator: " ") {
            let next = out.isEmpty ? String(word) : out + " " + word
            if next.count > limit - 1 { break }
            out = next
        }
        if out.isEmpty { out = String(one.prefix(limit - 1)) }  // one long word
        while let last = out.last, ",;:-".contains(last) { out.removeLast() }
        return out + "…"
    }

    // MARK: - Errors from the brain (`error` events)

    /// A plain line for an `error` event. Short messages pass as they are;
    /// long ones get a plain summary by code, and the card keeps the message.
    public static func error(code: String, message: String) -> CompanionNotice {
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if let known = knownTaskIssue(msg) { return known }
        if code == "instant", let launch = launchIssue(msg) { return launch }
        let hasChinese = msg.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        if msg.count <= limit, !msg.isEmpty, hasChinese { return CompanionNotice(short: msg, full: msg) }
        let lower = msg.lowercased()
        let short: String
        switch code {
        case "timeout":
            short = "耗时过长，已停止"
        case "stuck":
            short = "操作没有进展，已停止"
        case "max_turns":
            short = "达到操作次数上限，尚未完成"
        case "unverified":
            short = "操作已结束，但无法确认结果"
        case "instant":
            short = "指令未执行"
        case "insert":
            short = "未能输入回答"
        case "agent_acting":
            short = "另一个代理正在操作"
        case "acting_lock":
            short = "无法创建操作锁"
        case "audio", "audio_busy", "audio_empty":
            short = "没有听清语音"
        case "capture_start":
            short = "屏幕捕获已停止"
        default:
            if lower.contains("401") || lower.contains("403") || lower.contains("api key") || lower.contains("unauthorized") {
                short = "模型服务拒绝了密钥"
            } else if lower.contains("429") || lower.contains("quota") || lower.contains("rate limit") {
                short = "模型服务繁忙或额度不足"
            } else if lower.contains("timed out") || lower.contains("took longer") || lower.contains("timeout") {
                short = "模型响应超时"
            } else if lower.contains("connect") || lower.contains("network") || lower.contains("offline") {
                short = "无法连接模型服务"
            } else {
                short = "操作未成功"
            }
        }
        // These audio codes have a stable, short explanation in the client;
        // the original English implementation detail adds no useful context.
        if ["audio", "audio_busy", "audio_empty"].contains(code), msg.count <= limit {
            return CompanionNotice(short: short, full: short)
        }
        return CompanionNotice(short: short, full: msg.isEmpty || hasChinese ? (msg.isEmpty ? short : msg) : "\(short)。详细信息：\(msg)")
    }

    // MARK: - The connection to the brain

    /// Lost the connection; Freefall is trying again by itself.
    public static func reconnecting(reason: String, attempt: Int, of total: Int) -> CompanionNotice {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return CompanionNotice(
            short: "脑端连接断开，正在重连",
            full: "Freefall 与脑端服务的连接已断开" + (why.isEmpty ? "" : "（\(why)）")
                + "，正在自动重连（第 \(attempt)/\(total) 次）。连接恢复前不会执行操作。")
    }

    /// Back after a lost connection.
    public static let reconnected = CompanionNotice(
        short: "脑端连接已恢复",
        full: "Freefall 已重新连接脑端服务。连接中断时正在运行的任务已停止；如需继续，请重新发送指令。")

    /// Every try failed: the user decides what next.
    public static func gaveUp(reason: String, tries: Int) -> CompanionNotice {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return CompanionNotice(
            short: "无法连接脑端服务",
            full: "Freefall 尝试连接 \(tries) 次后仍无法连接脑端服务" + (why.isEmpty ? "" : "（\(why)）")
                + "。请检查“设置 > 脑端服务”，或重新发送指令再试一次。")
    }
}

/// When to try the brain again after the connection drops: a few quick tries
/// that back off, then stop and say so. Pure, so the schedule is testable.
public struct ReconnectPolicy: Equatable, Sendable {
    public let delays: [Double]

    public init(delays: [Double] = [0.5, 1, 2, 4, 8]) { self.delays = delays }

    public var tries: Int { delays.count }

    /// Seconds before try `attempt` (1-based), or nil when every try is used.
    public func delay(before attempt: Int) -> Double? {
        attempt >= 1 && attempt <= delays.count ? delays[attempt - 1] : nil
    }
}

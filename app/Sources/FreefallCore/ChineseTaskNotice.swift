import Foundation

/// Local wire identifiers only. These are not commands in the model grammar.
public enum NetEaseAction: String, CaseIterable, Sendable {
    case afterLaunch = "cn.netease.play"
    case pause = "cn.netease.pause"
    case resume = "cn.netease.resume"
    case namedPause = "cn.netease.pause.named"
    case namedResume = "cn.netease.resume.named"

    public var pauses: Bool { self == .pause || self == .namedPause }
    public var named: Bool { self == .namedPause || self == .namedResume }

    public func summary(verified: Bool) -> String {
        if pauses { return verified ? "已确认网易云音乐已暂停" : "未确认网易云音乐已暂停" }
        return verified ? "已确认网易云音乐正在播放" : "未确认网易云音乐播放成功"
    }
}

/// Translate only known diagnostics, never an arbitrary provider response.
/// Keep the original history data intact so old and new clients can share it.
extension CompanionNotice {
    public static let screenCaptureNeeded = CompanionNotice(
        short: "没有收到屏幕画面",
        full: "Freefall 还没收到屏幕画面。请检查屏幕录制权限；如果刚刚授权，请完全退出 Freefall 后重新打开。")

    static func knownTaskIssue(_ message: String) -> CompanionNotice? {
        // The old single menu sample could predate the actual track change.
        // Never infer the final playback state from that saved message.
        switch message {
        case "网易云音乐仍显示未播放，任务没有完成。请检查选中的歌曲是否可播放，或是否需要登录。":
            return CompanionNotice(short: "旧记录未确认最终播放状态",
                                   full: "旧版当时未确认播放，菜单状态可能滞后。这条记录不能说明歌曲最终是否已播放。")
        case "网易云音乐显示正在播放，但没有足够证据确认当前歌曲符合你的要求。已停止操作，不会重复点击。":
            return CompanionNotice(short: "正在播放，未能核实曲目", full: message)
        case "已尝试选曲，但还没确认播放状态。请查看底部播放栏；如果显示暂停按钮，说明已经在播放，不必再点。":
            return CompanionNotice(short: "已尝试选曲，未能确认播放状态", full: message)
        case "复核时播放状态不一致或画面没有更新，暂时无法确认结果。为避免误暂停，已停止点击。":
            return CompanionNotice(short: "播放状态待确认，已停止点击", full: message)
        default: break
        }
        // Older history has the event name but not the original relay payload.
        if message.hasPrefix("Model call failed (custom:"), message.hasSuffix("): OpenAI Responses: error") {
            return CompanionNotice(short: "自定义模型返回错误，任务已停止",
                                   full: "自定义模型返回错误，任务已停止。旧记录没有保留具体原因。请先检查已执行的步骤，再到“设置 → 模型”测试连接。")
        }
        if message.hasPrefix("自定义模型："), let summary = message.split(separator: "。").first {
            return CompanionNotice(short: String(summary), full: message)
        }
        if message.contains("the model returned no text") {
            return CompanionNotice(
                short: "模型未返回本轮内容，任务已停止",
                full: "模型本轮没有返回可执行指令，因此没有执行本轮新操作。任务此前已完成的步骤不会撤销，请先查看任务记录，再检查模型服务或中转接口后重试。"
            )
        }
        if message.contains("model timed out before producing usable text") {
            let text = "自定义模型在 8 秒内没有返回可用指令，已停止，未执行本轮新操作。实时控制建议更换响应更快的模型或中转线路。"
            return CompanionNotice(short: "模型响应过慢，已停止", full: text)
        }
        if message.contains("model stream timed out") || message.contains("Partial actions may have run") {
            let text = "模型响应中断或停滞，Freefall 已停止后续操作。部分步骤可能已经执行，结果尚未核实；请先检查当前屏幕，再决定是否重试。"
            return CompanionNotice(short: "已执行部分步骤，结果待核实", full: text)
        }
        // A turn is a model round, not a mouse click. Match only the server's
        // exact template, including the singular form, also for saved history.
        if message.hasPrefix("Stopped after "),
           let count = Int(message.dropFirst("Stopped after ".count).prefix(while: { $0.isNumber })), count > 0,
           message == "Stopped after \(count) \(count == 1 ? "turn" : "turns") without finishing" {
            return CompanionNotice(short: "已达到 \(count) 轮上限，任务未完成",
                                   full: "已达到 \(count) 轮上限，任务仍未完成，已停止。请先检查实际进度，避免重复操作。")
        }
        // The overlay includes the task title; history stores just the reason.
        var reason = message[...]
        if message.hasPrefix("“"), let split = message.range(of: "”: ", options: .backwards) {
            reason = message[split.upperBound...]
        }
        switch reason {
        case "scrolled, but nothing on screen moved. Point at what should scroll and say it again.":
            return CompanionNotice(short: "已发送滚动指令，画面没有变化", full: "已发送滚动指令，但画面没有变化。请把指针移到要滚动的区域再试。")
        case "scroll sent, but no new screen frame came to check that anything moved.":
            return CompanionNotice(short: "未能确认滚动结果", full: "已发送滚动指令，但没有收到新画面，无法确认滚动结果。请先检查屏幕。")
        default: break
        }
        switch message {
        case "Stopped: the same text was typed in 2 turns in a row without finishing the task, so it was not typed a third time (the field may now hold it twice). Check the field.":
            return CompanionNotice(short: "重复输入了相同内容，已停止", full: "连续两轮输入了相同内容，任务仍未完成。已阻止第三次输入，请检查输入框中是否有重复内容。")
        case "Task stopped: the user took over", userTakeoverInterruptionNote:
            return CompanionNotice(short: "你已接管电脑，任务已停止", full: "你已接管电脑，任务已停止；操作结果尚未核实。")
        case "Task stopped: not sent again: the user did not confirm a second send":
            return CompanionNotice(short: "未确认再次发送，已停止", full: "你没有确认再次发送，Freefall 已停止。请检查上一条消息是否已送达。")
        case "Stopped: the same actions kept repeating without progress":
            return CompanionNotice(short: "多次操作后没有进展，已停止",
                                   full: "重复操作后没有看到变化，Freefall 已停止。请检查目标窗口是否可见，或把任务拆成两步。")
        case "请检查屏幕录制权限", "Task failed: no frames captured (Screen Recording permission?)",
             "No screen frame yet: Freefall needs Screen Recording to act.":
            return screenCaptureNeeded
        case "Task exceeded its time limit":
            return CompanionNotice(short: "任务超时，已停止", full: "任务未能在规定时间内完成，已停止。请检查当前进度后再试。")
        case "Task stopped: command failed or denied":
            return CompanionNotice(short: "操作失败或未获批准，已停止", full: "有一步操作失败或未获批准，任务已停止。可在历史记录中查看已执行的步骤。")
        case "Task stopped: action not approved":
            return CompanionNotice(short: "操作未获批准，已停止", full: "最后一步操作未通过安全检查或没有得到确认，未执行。请检查操作内容和确认提示。")
        case "Task stopped: target changed, action not approved":
            return CompanionNotice(short: "目标位置发生变化，后续操作未获批准", full: "画面变化导致点击未执行。后续操作也未通过安全检查或没有得到确认，任务已停止。")
        default: return nil
        }
    }

    static func launchIssue(_ message: String) -> CompanionNotice? {
        guard let split = message.range(of: "” did not run: ", options: .backwards) else { return nil }
        switch message[split.upperBound...] {
        case "app_window_unverified":
            return CompanionNotice(short: "已请求打开，但还没看到窗口",
                                   full: "已向系统发送打开请求，但还没看到应用窗口。请稍等片刻；如果仍未显示，请检查程序坞或菜单栏。")
        case "no app or folder by that name":
            return CompanionNotice(short: "找不到应用或文件夹", full: "没有找到匹配的应用或文件夹。请检查是否已安装，或试试在访达中显示的完整名称。")
        case "open_failed":
            return CompanionNotice(short: "系统未能打开目标", full: "系统未能打开目标。请先在访达中尝试打开，检查是否有系统提示。")
        case "open_timeout":
            return CompanionNotice(short: "系统尚未回应打开请求", full: "系统尚未回应打开请求。请稍等片刻，确认没有打开后再试。")
        case "music_accessibility":
            return CompanionNotice(short: "控制播放需要辅助功能权限", full: "请在系统设置的“隐私与安全性 → 辅助功能”中允许 Freefall 控制网易云音乐。")
        case "music_target_changed":
            return CompanionNotice(short: "无法确认目标播放器", full: "网易云音乐的窗口或进程已变化，未继续操作。请切回网易云音乐，或明确说“暂停网易云音乐”或“继续播放网易云音乐”。")
        case "music_not_running":
            return CompanionNotice(short: "没有找到正在运行的网易云音乐", full: "无法确定唯一的网易云音乐进程。请确认播放器已打开后重试。")
        case "music_control_unavailable":
            return CompanionNotice(short: "没有找到可用的播放菜单", full: "网易云音乐的“控制 → 播放/暂停”不可用。请检查登录状态和播放队列。")
        case "music_pause_unverified":
            return CompanionNotice(short: "未确认音乐已暂停", full: "网易云音乐未显示已暂停。为避免重新播放，未重复操作。请检查播放器状态。")
        case "music_unverified":
            return CompanionNotice(short: "未确认音乐开始播放", full: "网易云音乐已打开，但未确认播放状态。请检查播放队列是否有可播放的歌曲。为避免暂停音乐，未重复操作。")
        case "blocked by the safety gate":
            return knownTaskIssue("Task stopped: action not approved")
        default: return nil
        }
    }

    public static func historyNote(_ text: String) -> String {
        if text.hasPrefix("instant: cn.netease."), let token = text.dropFirst("instant: ".count).split(separator: " ").first,
           let action = NetEaseAction(rawValue: String(token)) {
            return action.summary(verified: text == "instant: \(action.rawValue) (ok)")
        }
        if text.hasPrefix("instant: open \"网易云音乐\" (ok); cn.netease.play ") {
            return text.hasSuffix(" (ok)") ? "已打开网易云音乐，并确认正在播放。" : "已打开网易云音乐，未确认播放成功。"
        }
        if text.hasPrefix("instant: open ") { return "即时指令：打开 " + text.dropFirst("instant: open ".count) }
        return knownTaskIssue(text)?.full ?? text
    }
}

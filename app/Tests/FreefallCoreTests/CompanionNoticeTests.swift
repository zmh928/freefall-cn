import Testing
@testable import FreefallCore

@Suite struct CompanionNoticeTests {
    @Test func shortLinesFitTheOverlayAndNeverCutAWord() {
        let long = "Task failed: ProviderError: HTTP 429 from generativelanguage.googleapis.com: RESOURCE_EXHAUSTED"
        let fit = CompanionNotice.fit(long)
        #expect(fit.count <= 40)
        #expect(fit == "Task failed: ProviderError: HTTP 429…")
        #expect(CompanionNotice.fit("Blocked for safety") == "Blocked for safety")  // short text is kept
        #expect(CompanionNotice.fit("two\nlines   and  spaces") == "two lines and spaces")
        #expect(CompanionNotice.fit(String(repeating: "x", count: 60)).count == 40)  // one long word
        #expect(CompanionNotice.fit("Stopped because the window closed, and then something else") == "Stopped because the window closed, and…")
        #expect(CompanionNotice.fit("Stopped because the window had closed, then more") == "Stopped because the window had closed…")  // no dangling comma
    }

    @Test func everyErrorSaysWhatHappenedInFortyCharacters() {
        let long = String(repeating: "detail ", count: 30)
        for code in ["timeout", "stuck", "max_turns", "unverified", "instant", "insert", "agent_acting", "acting_lock", "audio", "audio_busy",
                     "audio_empty", "capture_start", "task", "error", "something_new"] {
            let n = CompanionNotice.error(code: code, message: long)
            #expect(n.short.count <= CompanionNotice.limit, "\(code): \(n.short)")
            #expect(!n.short.isEmpty && n.full.contains(long.trimmingCharacters(in: .whitespaces)))
        }
    }

    @Test func aLongModelErrorGetsAPlainLineAndTheCardKeepsTheReason() {
        let quota = "Task failed: ProviderError: HTTP 429 from api.example.com: rate limit reached for requests"
        #expect(CompanionNotice.error(code: "task", message: quota).short == "模型服务繁忙或额度不足")
        let key = "Task failed: ProviderError: HTTP 401 from api.example.com: invalid api key provided [redacted]"
        let n = CompanionNotice.error(code: "task", message: key)
        #expect(n.short == "模型服务拒绝了密钥" && n.full == key + ". 请在“设置 > 模型”中重新输入密钥。")
        let slow = "Task failed: ProviderError: the Codex turn took longer than 120 s, so it was stopped by Freefall"
        #expect(CompanionNotice.error(code: "task", message: slow).short == "模型响应超时")
    }

    @Test func aRetypeStopSaysSoAndTheCardKeepsTheReason() {
        let retype = "Stopped: the same text was typed in 2 turns in a row without finishing the task, so it was not typed a third time (the field may now hold it twice). Check the field."
        let n = CompanionNotice.error(code: "stuck", message: retype)
        #expect(n.short == "重复输入了相同内容，已停止" && n.short.count <= CompanionNotice.limit)
        #expect(n.full.contains("已阻止第三次输入") && n.full.contains("请检查输入框"))
        #expect(CompanionNotice.historyNote(retype) == n.full)
        let other = "Stopped: the same actions kept repeating without progress"
        #expect(CompanionNotice.error(code: "stuck", message: other).short == "多次操作后没有进展，已停止")
    }

    /// A model failure says what to do next.
    @Test func aModelFailureSaysWhatToDoNext() {
        let quota = "Task failed: ProviderError: HTTP 429 from api.example.com: rate limit reached"
        #expect(CompanionNotice.error(code: "task", message: quota).full == quota + ". 请稍后再试或选择其他模型。")
        let net = "Task failed: ConnectError: could not connect to api.example.com"
        #expect(CompanionNotice.error(code: "task", message: net).full.hasSuffix("请检查网络或代理后重试。"))
        // The brain already leads with the step: not said twice.
        let brain = "Model call failed (gemini): Wait a minute or pick another model. (the model call failed after one retry: HTTP 429)"
        #expect(CompanionNotice.error(code: "task", message: brain).full == brain)
        // A short message gets the step too.
        #expect(CompanionNotice.error(code: "task", message: "HTTP 401").full == "HTTP 401. 请在“设置 > 模型”中重新输入密钥。")
        // Errors that are not about the model keep their words.
        let stopped = "Task exceeded its time limit"
        #expect(CompanionNotice.error(code: "timeout", message: stopped).full == "任务未能在规定时间内完成，已停止。请检查当前进度后再试。")
        #expect(CompanionNotice.error(code: "task", message: "Blocked for safety").full == "Blocked for safety")
    }

    @Test func aShortErrorIsShownAsItIs() {
        let n = CompanionNotice.error(code: "audio_empty", message: "No audio: hold the talk keys")
        #expect(n.short == "没有听清语音，请按住语音快捷键说话。" && n.full == n.short)
    }

    @Test func theConnectionNoticesFitAndExplain() {
        let r = CompanionNotice.reconnecting(reason: "The network connection was lost.", attempt: 2, of: 5)
        #expect(r.short == "脑端连接断开，正在重连" && r.short.count <= 40)
        #expect(r.full.contains("The network connection was lost.") && r.full.contains("第 2/5 次"))
        let g = CompanionNotice.gaveUp(reason: "Could not connect to the server.", tries: 5)
        #expect(g.short == "无法连接脑端服务" && g.full.contains("尝试连接 5 次") && g.full.contains("设置 > 脑端服务"))
        #expect(CompanionNotice.reconnected.short == "脑端连接已恢复")
    }

    /// #1237: the label says which setting keeps Live off, whole, for every model.
    @Test func liveRefusedFitsTheLabelForEveryCause() {
        for model in LocalSpeechModel.all.map(Optional.some) + [nil] {
            for whisperServer in [true, false] {
                let n = CompanionNotice.liveRefused(model: model, whisperServer: whisperServer)
                #expect(n.short.hasSuffix("，实时模式已关闭"), "\(n.short)")  // not cut
                #expect(n.short.count <= CompanionNotice.limit)
                // The bubble shows 4 lines and the card 6: what to do comes first, and it stays short.
                #expect(n.full.hasPrefix("如需使用实时模式，") && n.full.count <= 200, "\(n.full.count): \(n.full)")
                if let model { #expect(n.short.hasPrefix(model.name) && n.full.contains("选择“云端”")) }
            }
        }
    }

    @Test func retriesBackOffThenStop() {
        let p = ReconnectPolicy()
        #expect((1...5).compactMap { p.delay(before: $0) } == [0.5, 1, 2, 4, 8])
        #expect(p.delay(before: 6) == nil && p.delay(before: 0) == nil && p.tries == 5)
    }
}

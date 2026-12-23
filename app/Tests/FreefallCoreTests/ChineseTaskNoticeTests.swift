import Testing
@testable import FreefallCore

struct ChineseTaskNoticeTests {
    @Test func playbackStateIsNotTheSameAsSongVerification() {
        let old = "网易云音乐仍显示未播放，任务没有完成。请检查选中的歌曲是否可播放，或是否需要登录。"
        let oldNote = CompanionNotice.historyNote(old)
        #expect(oldNote.contains("旧版") && !oldNote.contains("仍显示未播放") && !oldNote.contains("登录"))
        #expect(CompanionNotice.historyNote(old + "其他内容") == old + "其他内容")
        let track = "网易云音乐显示正在播放，但没有足够证据确认当前歌曲符合你的要求。已停止操作，不会重复点击。"
        let state = "已尝试选曲，但还没确认播放状态。请查看底部播放栏；如果显示暂停按钮，说明已经在播放，不必再点。"
        let conflict = "复核时播放状态不一致或画面没有更新，暂时无法确认结果。为避免误暂停，已停止点击。"
        for text in [track, state, conflict] {
            let notice = CompanionNotice.error(code: "unverified", message: text)
            #expect(notice.full == text && notice.short != notice.full)
            #expect(notice.short.contains("正在播放") == (text == track))
            #expect(CompanionNotice.historyNote(text) == text)
        }
    }

    @Test func oldAndNewRelayFailuresShowAPlainReasonInHistoryAndOnTheCard() {
        let old = "Model call failed (custom:org/sample): OpenAI Responses: error"
        let note = CompanionNotice.historyNote(old)
        #expect(note.contains("没有保留具体原因") && !note.contains("sample"))
        #expect(CompanionNotice.error(code: "error", message: old).full == note)
        let newer = "自定义模型：中转账户额度不足。请检查余额。"
        let notice = CompanionNotice.error(code: "error", message: newer)
        #expect(notice.short == "自定义模型：中转账户额度不足" && notice.full == newer)
        #expect(CompanionNotice.historyNote(old + ": other details") == old + ": other details")
    }

    @Test func roundLimitIsLocalizedForCardsAndExistingHistory() {
        for text in ["Stopped after 1 turn without finishing", "Stopped after 10 turns without finishing"] {
            let notice = CompanionNotice.error(code: "max_turns", message: text)
            let rounds = text.contains("10") ? "10 轮" : "1 轮"
            #expect(notice.short.contains(rounds) && notice.full.contains(rounds))
            #expect(!notice.full.contains("Stopped") && CompanionNotice.historyNote(text) == notice.full)
        }
        let other = "Stopped after 10 turns without finishing: other issue"
        #expect(CompanionNotice.historyNote(other) == other)
    }

    @Test func emptyModelResponsesAndUserTakeoverHaveClearNonSuccessNotices() {
        let empty = "Model call failed (custom:relay/model): the model returned no text after one retry; this response contained no command lines. Check the model service or proxy response, then try again."
        let emptyNotice = CompanionNotice.error(code: "error", message: empty)
        #expect(emptyNotice.short.contains("模型未返回本轮内容"))
        #expect(emptyNotice.full.contains("此前已完成的步骤不会撤销") && !emptyNotice.full.contains("Model call failed"))
        #expect(CompanionNotice.historyNote(empty).contains("此前已完成的步骤不会撤销"))

        let interruption = CompanionNotice.historyNote(CompanionNotice.userTakeoverInterruptionNote)
        #expect(interruption.contains("你已接管电脑") && interruption.contains("尚未核实"))
        #expect(CompanionNotice.historyNote("Task stopped: command failed or denied") != interruption)
    }

    @Test func slowCustomModelFailsFastAndPartialActionsStayUnverified() {
        let slow = "Model call failed (custom:relay/model): model timed out before producing usable text (8 seconds). Choose a faster model or relay route for real-time control."
        let slowNotice = CompanionNotice.error(code: "error", message: slow)
        #expect(slowNotice.short == "模型响应过慢，已停止")
        #expect(slowNotice.full.contains("更换响应更快的模型"))

        let partial = "Task ended without verification: model stream timed out after 3 seconds without new text"
        let partialNotice = CompanionNotice.error(code: "unverified", message: partial)
        #expect(partialNotice.short == "已执行部分步骤，结果待核实")
        #expect(partialNotice.full.contains("请先检查当前屏幕"))
        #expect(CompanionNotice.historyNote("Not verified: Partial actions may have run; the model response timed out")
            .contains("结果尚未核实"))
    }

    @Test func failedActionsAndMusicVerification() {
        for why in ["command failed or denied", "action not approved", "target changed, action not approved"] {
            let issue = CompanionNotice.error(code: "stopped", message: "Task stopped: " + why)
            #expect(!issue.full.contains("Task stopped") && issue.full.contains("操作"))
        }
        for reason in ["music_control_unavailable", "music_target_changed", "music_unverified", "music_accessibility",
                       "music_not_running", "music_pause_unverified"] {
            let issue = CompanionNotice.error(code: "instant", message: "“打开网易云并放首歌” did not run: " + reason)
            #expect(!issue.full.contains("did not run") && issue.full.contains("网易云音乐"))
        }
        let history = "instant: open \"网易云音乐\" (ok); cn.netease.play "
        #expect(CompanionNotice.historyNote(history + "(ok)").contains("确认正在播放"))
        #expect(CompanionNotice.historyNote(history + "(error: music_unverified)").contains("未确认"))
        for action in [NetEaseAction.pause, .namedPause, .resume, .namedResume] {
            let note = "instant: \(action.rawValue) "
            #expect(CompanionNotice.historyNote(note + "(ok)").contains(action.pauses ? "已暂停" : "正在播放"))
            #expect(CompanionNotice.historyNote(note + "(error: failed)").contains("未确认"))
        }
    }

    @Test func scrollResultsDistinguishNoChangeFromMissingFrame() {
        for (reason, detail) in [
            ("scrolled, but nothing on screen moved. Point at what should scroll and say it again.", "画面没有变化"),
            ("scroll sent, but no new screen frame came to check that anything moved.", "没有收到新画面"),
        ] {
            let notice = CompanionNotice.error(code: "instant", message: "“向下滚动”: " + reason)
            #expect(notice.full.contains(detail))
            #expect(CompanionNotice.historyNote(reason) == notice.full)
        }
    }

    @Test func knownReasonsArePlainChineseAndUnknownOnesArePreserved() {
        let takeover = CompanionNotice.error(code: "stopped", message: "Task stopped: the user took over")
        #expect(takeover.full == CompanionNotice.historyNote(CompanionNotice.userTakeoverInterruptionNote))
        #expect(takeover.full.contains("接管"))
        let declined = "Task stopped: not sent again: the user did not confirm a second send"
        #expect(CompanionNotice.historyNote(declined).contains("没有确认再次发送"))
        let repeated = "Stopped: the same actions kept repeating without progress"
        let n = CompanionNotice.error(code: "stuck", message: repeated)
        #expect(n.full.contains("重复操作") && !n.full.contains("Stopped"))
        #expect(CompanionNotice.historyNote(repeated) == n.full)
        for why in ["app_window_unverified", "open_failed", "open_timeout", "no app or folder by that name"] {
            let text = "“打开网易云” did not run: " + why
            let issue = CompanionNotice.error(code: "instant", message: text)
            #expect(issue.short != issue.full && !issue.full.contains("did not run"))
            #expect(!issue.full.contains(why) && !issue.full.contains("已打开"))
        }
        let frame = "Task failed: no frames captured (Screen Recording permission?)"
        #expect(CompanionNotice.error(code: "task", message: frame) == .screenCaptureNeeded)
        #expect(CompanionNotice.error(code: "capture_start", message: "请检查屏幕录制权限") == .screenCaptureNeeded)
        #expect(CompanionNotice.historyNote("instant: open 微信") == "即时指令：打开 微信")
        let other = "“打开微信” did not run: unknown_code"
        #expect(CompanionNotice.error(code: "instant", message: other).full.contains(other))
    }
}

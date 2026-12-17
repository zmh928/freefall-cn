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

    @Test func knownReasonsArePlainChineseAndUnknownOnesArePreserved() {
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

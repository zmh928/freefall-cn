import Foundation
import Testing
@testable import FreefallApp

@Test func historyDetailIgnoresASelectionHiddenBySearch() {
    let date = Date(timeIntervalSince1970: 0)
    let unrelated = TaskRecord(id: "1", title: "Shopping", state: "done", started: date, mode: "dryRun")
    let matching = TaskRecord(id: "2", title: "Draft notes", state: "done", started: date, mode: "dryRun")

    #expect(HistoryView.detailTask(from: [unrelated, matching], matching: "NOTES", selection: unrelated.id)?.id == matching.id)
    #expect(HistoryView.detailTask(from: [unrelated], matching: "notes", selection: unrelated.id) == nil)
    #expect(HistoryView.detailTask(from: [unrelated, matching], matching: "", selection: unrelated.id)?.id == unrelated.id)
}

@Test func historySearchIgnoresLeadingAndTrailingWhitespace() {
    let date = Date(timeIntervalSince1970: 0)
    let unrelated = TaskRecord(id: "1", title: "Shopping", state: "done", started: date, mode: "dryRun")
    let matching = TaskRecord(id: "2", title: "Draft notes", state: "done", started: date, mode: "dryRun")
    let tasks = [unrelated, matching]

    #expect(HistoryView.filter(tasks, matching: "  draft notes\n") == [matching])
    #expect(HistoryView.detailTask(from: tasks, matching: "\t \n", selection: unrelated.id)?.id == unrelated.id)
    #expect(HistoryView.filter(tasks, matching: "draft  notes").isEmpty)
}

@Test func failedClickNeverReadsAsSuccess() {
    var step = Step(id: "c", line: "click 640 688", text: "已点击", status: .failed, ok: false)
    #expect(step.displayText == "点击未成功")
    step.text = "目标区域发生变化，未执行"
    #expect(step.displayText == step.text)
    step.ok = true
    step.text = "已点击"
    #expect(step.displayText == "已点击")
}

@Test func unplayedMusicIsNotShownAsCompletedAndOriginalDataIsRetained() {
    let text = "网易云音乐当前显示歌曲《如愿》，但尚未开始播放。"
    let done = Step(id: "c", line: "done \"\(text)\"", text: text, status: .done, ok: true, via: "noop")
    var row = TaskRecord(id: "old", title: "播放一首我喜欢的粤语歌", state: "done", started: Date(), mode: "drive",
                         notes: [text], steps: [done])
    #expect(!row.landed && row.unplayedClaim && row.state == "done" && row.notes == [text])
    row.title = "当前是否在播放？"
    #expect(row.landed)
    row.title = "播放音乐"
    row.steps[0].text = "已经开始播放。"
    #expect(row.landed)
}

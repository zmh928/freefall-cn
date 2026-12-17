import AppKit
import Testing
@testable import FreefallClient
@testable import FreefallCore

@Suite struct NetEasePlaybackTests {
    @Test func statusIsReadOnlyAndRequiresTheSameForegroundProcess() throws {
        let player = ProcessIdentity(pid: 123, startSec: 888, startUsec: 5)
        for menu in [NetEasePlayback.Control.play, .pause] {
            let status = NetEasePlayback.status(target: player, active: { player }, read: { _ in menu })
            #expect(status == (menu == .pause ? "playing" : "paused"))
        }
        var current: ProcessIdentity? = player
        let changed = NetEasePlayback.status(target: player, active: { current }, read: { _ in current = nil; return .pause })
        #expect(changed == nil)
        let query = try Envelope(type: EventType.axQuery, ts: 0, data: ["query_id": "q", "cn_netease_status": true]).payload(AXQuery.self)
        #expect(query.cn_netease_status == true && query.app == nil)
        let ordinary = try Envelope(type: EventType.axQuery, ts: 0, data: ["query_id": "q"]).payload(AXQuery.self)
        #expect(ordinary.cn_netease_status == nil)
        var result = AXResult(queryID: "q", app: nil, elements: [])
        result.cn_netease_status = "playing"
        let encoded = try JSONValue.from(result)
        #expect(encoded == ["query_id": "q", "elements": [], "cn_netease_status": "playing"])
    }

    @MainActor @Test func listeningBetweenTasksDoesNotDiscardTheConfirmedPlayerButStopDoes() {
        let session = ClientSession(config: SessionConfig())
        let player = ProcessIdentity(pid: 11, startSec: 22, startUsec: 33)
        session.lastVerifiedPlayer = player
        session.handle(Envelope(type: EventType.labelUpdated, ts: 1, data: ["label": "Listening"]))
        #expect(session.lastVerifiedPlayer == player)
        session.handle(Envelope(type: EventType.labelUpdated, ts: 2, data: ["label": "Paused"]))
        #expect(session.lastVerifiedPlayer == nil)
        session.lastVerifiedPlayer = player
        session.userStop()
        #expect(session.lastVerifiedPlayer == nil)
    }

    @Test func playPausePauseResumeVerifiesEveryTransition() {
        var menu = NetEasePlayback.Control.play
        var posted: [NetEasePlayback.Control] = []
        for action in [NetEaseAction.afterLaunch, .pause, .pause, .resume, .namedResume, .namedPause] {
            let out = NetEasePlayback.run(desired: action.pauses ? .pause : .play, active: { true }, read: { menu }, press: {
                posted.append(menu)
                menu = menu == .pause ? .play : .pause
                return true
            }, wait: {})
            #expect(out.ok && out.observed["playback"] == (action.pauses ? "paused" : "playing"))
        }
        #expect(posted == [.play, .pause, .play, .pause])
    }

    @Test func pauseNeverBlindlyTogglesOrClaimsAnUnverifiedResult() {
        var calls = 0
        let paused = NetEasePlayback.run(desired: .pause, active: { true }, read: { .play },
                                        press: { calls += 1; return true }, wait: {})
        #expect(paused.ok && paused.via == "noop" && paused.observed["playback"] == "paused" && calls == 0)
        let stuck = NetEasePlayback.run(desired: .pause, active: { true }, read: { .pause },
                                       press: { calls += 1; return true }, wait: {})
        #expect(!stuck.ok && stuck.error == "music_pause_unverified" && calls == 1)
        var active = true
        let cancelled = NetEasePlayback.run(desired: .pause, active: { active }, read: { active = false; return .pause },
                                           press: { calls += 1; return true }, wait: {})
        #expect(!cancelled.ok && calls == 1)
    }

    @Test func followUpIsBoundToThePlayerNotTheGlobalMediaSession() {
        let player = ProcessIdentity(pid: 11, startSec: 22, startUsec: 33)
        let restarted = ProcessIdentity(pid: 11, startSec: 23, startUsec: 33)
        for action in [NetEaseAction.pause, .resume] {
            #expect(NetEasePlayback.permits(action, target: player, launched: nil, recent: player, foreground: nil, typingHere: true))
            #expect(NetEasePlayback.permits(action, target: player, launched: nil, recent: nil, foreground: player, typingHere: false))
            #expect(!NetEasePlayback.permits(action, target: restarted, launched: nil, recent: player, foreground: nil, typingHere: true))
            #expect(!NetEasePlayback.permits(action, target: player, launched: nil, recent: player, foreground: nil, typingHere: false))
            #expect(!NetEasePlayback.permits(action, target: player, launched: nil, recent: nil, foreground: nil, typingHere: true))
        }
        #expect(NetEasePlayback.permits(.namedPause, target: player, launched: nil, recent: nil, foreground: nil, typingHere: false))
        #expect(!NetEasePlayback.permits(.afterLaunch, target: player, launched: nil, recent: player, foreground: player, typingHere: false))
    }

    @Test func waitsForTheMenuPressesOnlyOnceAndChecksForPause() {
        var states: [NetEasePlayback.Control?] = [nil, .play, .play, .play, .pause]
        var presses = 0
        let out = NetEasePlayback.run(active: { true }, read: { states.removeFirst() },
                                     press: { presses += 1; return true }, wait: {})
        #expect(out.ok && out.observed["playback"] == "playing" && presses == 1 && states.isEmpty)
    }

    @Test func noToggleWhenAlreadyPlayingOrAfterLosingFocus() {
        var presses = 0
        let playing = NetEasePlayback.run(active: { true }, read: { .pause },
                                         press: { presses += 1; return true }, wait: {})
        #expect(playing.ok && playing.via == "noop")
        var active = true
        let moved = NetEasePlayback.run(active: { active }, read: { active = false; return .play },
                                       press: { presses += 1; return true }, wait: {})
        #expect(moved.error == "music_target_changed" && presses == 0)
    }

    @Test func missingDisabledOrUnconfirmedIsNeverSuccess() {
        for present in [true, false] {
            var presses = 0
            let out = NetEasePlayback.run(active: { true }, read: { present ? .play : nil },
                                         press: { presses += 1; return false }, wait: {})
            #expect(!out.ok && out.error == (present ? "music_unverified" : "music_control_unavailable"))
            #expect(presses == (present ? 1 : 0))
        }
    }

    @MainActor @Test func onlyDriveCanOptInAndOrphanPlaybackNeverPostsInput() throws {
        for mode in [InputMode.drive, .background, .dryRun, .guide] {
            var cfg = SessionConfig()
            cfg.mode = mode
            cfg.driveConsent = true
            let session = ClientSession(config: cfg)
            #expect(!session.capabilities.contains(NetEasePlayback.capability))
            session.enableDirectAppOpen()
            #expect(session.capabilities.contains(NetEasePlayback.capability) == (mode == .drive))
            #expect(session.capabilities.contains(NetEasePlayback.controlCapability) == (mode == .drive))
            #expect(session.capabilities.contains(NetEasePlayback.statusCapability) == (mode == .drive))
            for action in NetEaseAction.allCases { #expect(CommandParser.parse(action.rawValue)?.command == nil) }
            var results: [ExecOutcome] = []
            session.events.commandDone = { _, out in results.append(out) }
            let cmd = WireCommand(cmdID: "c1", line: NetEasePlayback.line, mode: mode.rawValue)
            let payload = try JSONValue.from(CommandsEvent(cmds: [cmd, cmd]))
            session.handle(Envelope(type: EventType.commands, ts: 0, data: payload))
            #expect(results.count == 1 && results.first?.ok == false)
            #expect(session.executor.postedCount == 0 && session.simulation.postedCount == 0)
        }
    }

    @Test func rejectOtherApplicationEvenIfItHasTheRightName() {
        let executor = Executor(mode: .drive)
        executor.resolveOpen = { _ in .app(path: "/tmp/网易云音乐.app") }
        executor.performOpen = { _, _ in Issue.record("opened a different app"); return nil }
        var result: ExecOutcome?
        #expect(DirectAppOpen.run(.open(target: "网易云音乐"), NetEasePlayback.launch, executor,
                                  cancelled: { false }, finish: { result = $0 }))
        #expect(result?.error == "open_not_found" && executor.postedCount == 0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FREEFALL_CN_MUSIC_READONLY"] == "1"))
    func installedMenuReadOnly() throws {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: NetEasePlayback.bundleID)
        let pid = try #require(apps.first?.processIdentifier)
        let (_, item) = try #require(NetEasePlayback.control(pid))
        #expect(item.pid == pid)
        let current = try #require(NetEasePlayback.runningPlayer())
        let state = NetEasePlayback.status(target: current, active: { NetEasePlayback.runningPlayer() },
                                           read: { NetEasePlayback.control($0)?.0 })
        #expect(state == "playing" || state == "paused")
    }
}

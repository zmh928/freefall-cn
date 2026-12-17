import AppKit
import ApplicationServices
import FreefallCore

/// Local, user-requested playback controls. Never send the Space key,
/// a media key or a screen click. A stale or unavailable menu fails closed.
enum NetEasePlayback {
    static let capability = "cn.netease-play"
    static let controlCapability = "cn.netease-control"
    static let statusCapability = "cn.netease-status"
    static let launch = "show-for-playback"
    static let line = NetEaseAction.afterLaunch.rawValue
    static let bundleID = "com.netease.163music"

    static func frontmost() -> ProcessIdentity? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundleID,
              app.isActive, !app.isTerminated else { return nil }
        return ProcessIdentity.of(app.processIdentifier)
    }

    /// A named request can reach a running player without stealing focus. A
    /// short follow-up can only use the foreground player or our own prompt
    /// with the last verified player. Never follow a PID into a new process.
    static func runningPlayer() -> ProcessIdentity? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        guard apps.count == 1 else { return nil }
        return ProcessIdentity.of(apps[0].processIdentifier)
    }

    static func permits(_ action: NetEaseAction, target: ProcessIdentity, launched: ProcessIdentity?,
                        recent: ProcessIdentity?, foreground: ProcessIdentity?, typingHere: Bool) -> Bool {
        if action == .afterLaunch { return launched == target && foreground == target }
        if action.named { return true }
        return foreground == target || (typingHere && recent == target)
    }

    enum Control { case play, pause }

    /// A read-only query cannot start, resume, or toggle a track. The menu
    /// names the action available NOW, not the current state.
    static func status(target: ProcessIdentity, active: () -> ProcessIdentity?,
                       read: (pid_t) -> Control?) -> String? {
        guard active() == target, let item = read(target.pid), active() == target else { return nil }
        return item == .pause ? "playing" : "paused"
    }

    /// Only the unique Control > Play/Pause item with the player's own plain
    /// Space equivalent. In particular, never select Shuffle or Play All.
    static func control(_ pid: pid_t) -> (Control, AXNode)? {
        let app = AXNode.application(pid: pid)
        AXUIElementSetMessagingTimeout(app.element, 0.25)
        guard let bar = app.node(kAXMenuBarAttribute) else { return nil }
        let menus = bar.children.filter { ["控制", "Controls"].contains($0.title) }
        guard menus.count == 1, let menu = menus[0].children.first, menu.role == kAXMenuRole else { return nil }
        let items = menu.children.filter {
            ["播放", "暂停", "Play", "Pause"].contains($0.title) && $0.role == kAXMenuItemRole
        }
        guard items.count == 1, let item = items.first, item.pid == pid,
              item.attr(kAXEnabledAttribute) as? Bool == true,
              item.attr(kAXMenuItemCmdVirtualKeyAttribute) as? Int == 49,
              item.attr(kAXMenuItemCmdModifiersAttribute) as? Int == 8,
              item.actions.contains(kAXPressAction) else { return nil }
        switch item.title {
        case "播放", "Play": return (.play, item)
        case "暂停", "Pause": return (.pause, item)
        default: return nil
        }
    }

    static func perform(_ action: NetEaseAction, target: ProcessIdentity, launched: ProcessIdentity?,
                        recent: ProcessIdentity?, cancelled: () -> Bool) -> ExecOutcome {
        guard AXIsProcessTrusted() else { return failure("music_accessibility") }
        func active() -> Bool {
            guard !cancelled(), runningPlayer() == target else { return false }
            let typingHere = NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
            return permits(action, target: target, launched: launched, recent: recent,
                           foreground: frontmost(), typingHere: typingHere) && !cancelled()
        }
        let desired: Control = action.pauses ? .pause : .play
        return run(desired: desired, active: active, read: { control(target.pid)?.0 }, press: {
            // Re-read after the safety decision; the menu may have toggled.
            guard let (state, item) = control(target.pid), state == desired, active() else { return false }
            return item.perform(kAXPressAction)
        }, wait: { Thread.sleep(forTimeInterval: 0.15) })
    }

    /// A cold start may take a moment to populate the menu. Once pressed,
    /// wait for the opposite menu title. Never toggle twice, even on timeout.
    static func run(desired: Control = .play, active: () -> Bool, read: () -> Control?,
                    press: () -> Bool, wait: () -> Void) -> ExecOutcome {
        var attempted = false
        var pressed = false
        for _ in 0..<24 {
            guard active() else { return failure("music_target_changed") }
            let state = read()
            guard active() else { return failure("music_target_changed") }
            if let state, state != desired {
                return ExecOutcome(ok: true, via: pressed ? "ax-press" : "noop",
                                   observed: ["playback": desired == .pause ? "paused" : "playing"])
            }
            if state == desired && !attempted {
                attempted = true
                pressed = press()
            }
            wait()
        }
        guard attempted else { return failure("music_control_unavailable") }
        return failure(desired == .pause ? "music_pause_unverified" : "music_unverified")
    }

    static func failure(_ code: String) -> ExecOutcome { ExecOutcome(ok: false, error: code, via: "none") }
}

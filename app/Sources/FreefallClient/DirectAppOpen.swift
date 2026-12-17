import AppKit
import ApplicationServices
import FreefallCore

/// Community extension: make one explicitly requested *application* visible.
/// The upstream executor still resolves the target, applies mode and privacy
/// restrictions, posts the Workspace request and tracks the background PID.
/// No synthesized input, change to Drive, or command outside the safety gate.
enum DirectAppOpen {
    static let capability = "cn.app-open"

    /// Only on the serial executor queue, for the duration of this one call.
    /// Neither a title nor a line written by the model can opt into activation.
    static func run(_ command: Command, _ presentation: String, _ backend: Executor,
                    cancelled: @escaping () -> Bool, finish: @escaping (ExecOutcome) -> Void) -> Bool {
        let music = presentation == NetEasePlayback.launch
        if music {
            guard command == .open(target: "网易云音乐"), backend.mode == .drive, backend.targetApp == nil else {
                finish(NetEasePlayback.failure("music_target_changed")); return true
            }
        }
        guard case .open(let name) = command, backend.targetApp == nil,
              backend.mode == .background || backend.mode == .drive,
              presentation == "show" || presentation == "background" || music else { return false }
        let upstream = backend.performOpen
        var opened: String?
        backend.performOpen = { target, activate in
            guard case .app(let path) = target else {
                if music { return "open_not_found" }
                return upstream(target, presentation == "background" ? false : activate)
            }
            if music && Bundle(path: path)?.bundleIdentifier != NetEasePlayback.bundleID { return "open_not_found" }
            guard ApplicationNames.matches(name, url: URL(fileURLWithPath: path)) else { return "open_not_found" }
            guard !cancelled() else { return "stopped" }
            if presentation != "background" { opened = path }
            return upstream(target, presentation != "background")
        }
        defer { backend.performOpen = upstream }
        let out = backend.execute(command, mapping: nil)
        guard out.ok, let path = opened else { finish(out); return true }
        // Never keep the input queue (and Stop) waiting for a window to appear.
        let lookup = backend.runningPID
        DispatchQueue.global(qos: .userInitiated).async {
            guard verify(path, lookup: lookup, cancelled: cancelled) else {
                finish(ExecOutcome(ok: false, error: "app_window_unverified", via: out.via))
                return
            }
            finish(out)
        }
        return true
    }

    /// Match visible window metadata, not a process or an off-screen helper
    /// window. No window titles, pixels or AX text are read for verification.
    static func visible(_ rect: CGRect, displays: [CGRect]) -> Bool {
        displays.contains { display in
            let visible = display.intersection(rect)
            return !visible.isNull && visible.width >= 64 && visible.height >= 48
        }
    }

    private static func hasWindow(_ pid: pid_t) -> Bool {
        let displays = Displays.all().map { CGDisplayBounds($0.id) }
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (rows as? [[String: Any]] ?? []).contains { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return visible(rect, displays: displays)
        }
    }

    /// Workspace activates/unhides the app. If all its normal windows are
    /// minimized, restore just one while the user still has that app in front.
    /// Wait briefly for a cold launch, never repeatedly launch or steal focus.
    static func verify(_ path: String, lookup: (String) -> pid_t?, cancelled: () -> Bool) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let end = ProcessInfo.processInfo.systemUptime + 2.5
        var checkedMinimized = false
        repeat {
            guard !cancelled() else { return false }
            if let pid = lookup(path), let app = NSRunningApplication(processIdentifier: pid),
               app.bundleURL?.standardizedFileURL == url, app.isActive {
                if hasWindow(pid) { return true }
                if !checkedMinimized, AXIsProcessTrusted(), !cancelled() {
                    checkedMinimized = true
                    let node = AXNode.application(pid: pid)
                    AXUIElementSetMessagingTimeout(node.element, 0.25)
                    let windows = node.windows.filter { $0.subrole == kAXStandardWindowSubrole }
                    if let first = windows.first,
                       windows.allSatisfy({ $0.attr(kAXMinimizedAttribute) as? Bool == true }),
                       app.isActive, !cancelled() {
                        first.set(kAXMinimizedAttribute, kCFBooleanFalse)
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while ProcessInfo.processInfo.systemUptime < end
        return false
    }
}

extension ClientSession {
    /// Called once before the desktop app starts its own local session. Other
    /// clients, external brains and private sessions retain upstream behavior.
    public func enableDirectAppOpen() {
        guard !directAppOpenEnabled, config.captureMode == .screen, config.targetApp == nil,
              config.mode != .guide, Disclosure.isLoopback(host: config.brainURL.host ?? "") else { return }
        directAppOpenEnabled = true
    }
}

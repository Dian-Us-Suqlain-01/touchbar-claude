import Cocoa

// Choosing the model and effort from the details view.
// A running session gets the matching slash command typed into its Terminal tab.
// With no session running, the choice is saved and used by the next one started from the bar.

enum Choice: String {
    case model, effort

    var options: [String] {
        switch self {
        case .model: return ["fable", "opus", "sonnet", "haiku"]
        case .effort: return ["low", "medium", "high", "xhigh", "max"]
        }
    }

    private var key: String { self == .model ? "nextModel" : "nextEffort" }

    /// What the next session started from the bar will use; nil means Claude Code's own default.
    var next: String? {
        get { UserDefaults.standard.string(forKey: key).flatMap { options.contains($0) ? $0 : nil } }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static var launchFlags: String {
        [Choice.model, .effort].compactMap { c in c.next.map { " --\(c.rawValue) \($0)" } }.joined()
    }

    static func title(_ option: String) -> String {
        option == "xhigh" ? "XHigh" : option.prefix(1).uppercased() + option.dropFirst()
    }
}

struct Picker {
    enum Action { case page(Choice), choose(String?), close }
    struct Button { var rect: CGRect; var title: String; var selected: Bool; var action: Action }

    var sessionId: String?          // nil: choosing for the next session
    var page = Choice.model

    func buttons(in bounds: CGRect, details d: SessionDetails?) -> [Button] {
        var out: [Button] = []
        var x = bounds.minX + 54
        func add(_ title: String, _ width: CGFloat, _ selected: Bool, _ action: Action) {
            out.append(Button(rect: CGRect(x: x, y: bounds.minY, width: width, height: bounds.height),
                              title: title, selected: selected, action: action))
            x += width
        }
        add("Model", 54, page == .model, .page(.model))
        add("Effort", 54, page == .effort, .page(.effort))
        x += 10
        // "Default" only makes sense before a session starts.
        let options: [String?] = (sessionId == nil ? [nil] : []) + page.options.map { $0 }
        let width = (bounds.maxX - x - 30) / CGFloat(options.count)
        for o in options {
            let selected: Bool
            if sessionId == nil { selected = page.next == o }
            else if page == .model { selected = o.map { d?.model.contains($0) ?? false } ?? false }
            else { selected = d?.effort == o }
            add(o.map(Choice.title) ?? "Default", width, selected, .choose(o))
        }
        add("✕", 30, false, .close)
        return out
    }

    func draw(_ c: CGContext, bounds: CGRect, details: SessionDetails?) {
        let clay = CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        for b in buttons(in: bounds, details: details) {
            var isTab = false
            if case .page = b.action { isTab = true }
            let r = b.rect.insetBy(dx: 1.5, dy: 1)
            // Tabs are outlined by a lighter fill; the current option is orange.
            c.setFillColor(b.selected ? (isTab ? Brightness.gray(0.35) : clay) : Brightness.gray(isTab ? 0.08 : 0.17))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
            let a = NSAttributedString(string: b.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.white])
            let size = a.size()
            a.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
        }
    }
}

enum TerminalTyper {
    /// Types a line into the Terminal tab on `tty`, and brings that tab forward so the result
    /// (or any confirmation Claude Code asks for) is visible. macOS asks for permission once.
    static func type(_ line: String, tty: String, done: @escaping (_ error: String?) -> Void) {
        let script = """
        on run argv
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is (item 1 of argv) then
                            do script (item 2 of argv) in t
                            set selected of t to true
                            set index of w to 1
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end tell
            return "missing"
        end run
        """
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script, tty, line]
        p.standardOutput = out
        p.standardError = err
        p.terminationHandler = { p in
            let said = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let failed = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            var error: String?
            if p.terminationStatus != 0 {
                NSLog("Touchbar Claude: osascript failed: %@", failed)
                error = failed.contains("-1743") ? "Allow it in Privacy settings → Automation" : "Couldn't type into Terminal"
            } else if !said.hasPrefix("ok") {
                error = "Couldn't find that Terminal tab"
            }
            DispatchQueue.main.async { done(error) }
        }
        do { try p.run() } catch { done("Couldn't type into Terminal") }
    }

    static func canFocus(_ bundle: String) -> Bool { ["com.apple.Terminal", "com.googlecode.iterm2"].contains(bundle) }

    /// Brings the Terminal or iTerm2 tab on `tty` to the front. `done(false)` if it couldn't.
    static func focus(tty: String, in bundle: String, done: @escaping (Bool) -> Void) {
        let terminal = """
        on run argv
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is (item 1 of argv) then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end tell
            return "missing"
        end run
        """
        let iterm = """
        on run argv
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is (item 1 of argv) then
                                select w
                                tell t to select
                                tell s to select
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return "missing"
        end run
        """
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", bundle == "com.apple.Terminal" ? terminal : iterm, tty]
        p.standardOutput = out
        p.standardError = Pipe()
        p.terminationHandler = { p in
            let said = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let ok = p.terminationStatus == 0 && said.hasPrefix("ok")
            DispatchQueue.main.async { done(ok) }
        }
        do { try p.run() } catch { done(false) }
    }

    /// The tty of the tab you're looking at in Terminal or iTerm2 (nil if it can't be asked).
    static func selectedTTY(in bundle: String, done: @escaping (String?) -> Void) {
        let script = bundle == "com.apple.Terminal"
            ? "tell application \"Terminal\" to get tty of selected tab of front window"
            : "tell application \"iTerm2\" to get tty of current session of current window"
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = out
        p.standardError = Pipe()
        p.terminationHandler = { p in
            let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async { done(p.terminationStatus == 0 && s.hasPrefix("/dev/") ? s : nil) }
        }
        do { try p.run() } catch { done(nil) }
    }

    /// The terminal device a process is attached to, e.g. "/dev/ttys003".
    static func tty(of pid: pid_t) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_eproc.e_tdev != -1,
              let name = devname(info.kp_eproc.e_tdev, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }
}

/// VS Code and its relatives: finds the window for a session's project by its title (needs
/// Accessibility permission, asked for once) so a tap brings forward the right one.
enum EditorWindows {
    private static let schemes = ["com.microsoft.VSCode": "vscode", "com.microsoft.VSCodeInsiders": "vscode-insiders",
                                  "com.todesktop.230313mzl4w4u92": "cursor", "com.exafunction.windsurf": "windsurf",
                                  "com.vscodium": "vscodium", "com.google.antigravity-ide": "antigravity-ide"]
    private static var asked = false

    static func isEditor(_ bundle: String) -> Bool { schemes[bundle] != nil }

    /// Each editor's extensions folder under the home folder, to see if the bridge is installed.
    private static let extensionFolders = ["com.microsoft.VSCode": ".vscode", "com.microsoft.VSCodeInsiders": ".vscode-insiders",
                                           "com.todesktop.230313mzl4w4u92": ".cursor", "com.exafunction.windsurf": ".windsurf",
                                           "com.vscodium": ".vscode-oss", "com.google.antigravity-ide": ".antigravity-ide"]

    /// Asks the Touchbar Claude Bridge extension to show the integrated terminal whose shell is one of
    /// `pids` (comma-separated). Does nothing when the bridge isn't installed in that editor, so the
    /// editor doesn't offer to find a missing extension.
    static func showTerminal(pids: String, bundle: String) {
        guard !pids.isEmpty, bridgeInstalled(bundle), let scheme = schemes[bundle],
              let url = URL(string: "\(scheme)://touchbarclaude.bridge/focus?pids=\(pids)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Asks the bridge to press a key ("enter" or "esc") in the terminal whose shell is one of `pids`.
    static func sendKey(_ key: String, pids: String, bundle: String) {
        guard !pids.isEmpty, bridgeInstalled(bundle), let scheme = schemes[bundle],
              let url = URL(string: "\(scheme)://touchbarclaude.bridge/send?pids=\(pids)&key=\(key)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The Touchbar Claude Bridge extension is installed in this editor.
    static func bridgeInstalled(_ bundle: String) -> Bool {
        guard let folder = extensionFolders[bundle] else { return false }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("\(folder)/extensions")
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?
            .contains { $0.lowercased().hasPrefix("touchbarclaude.bridge-") } ?? false
    }

    /// The editor terminal you were last in (written by the bridge): its shell's pid, and when.
    static func focusedTerminal() -> (pid: Int, at: Double)? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/editor-focus")
        guard let parts = (try? String(contentsOf: url, encoding: .utf8))?.split(whereSeparator: \.isWhitespace),
              parts.count >= 2, let pid = Int(parts[0]), let at = Double(parts[1]) else { return nil }
        return (pid, at)
    }

    /// Each editor's settings folder name under ~/Library/Application Support.
    private static let supportFolders = ["com.microsoft.VSCode": "Code", "com.microsoft.VSCodeInsiders": "Code - Insiders",
                                         "com.todesktop.230313mzl4w4u92": "Cursor", "com.exafunction.windsurf": "Windsurf",
                                         "com.vscodium": "VSCodium", "com.google.antigravity-ide": "Antigravity IDE"]

    /// The open window holding `cwd`: the folder (or workspace file) of the window whose folder is
    /// `cwd` or the closest one above it, from the editor's own list of open windows. Asking the editor
    /// to open it switches to that window, even on another Space or in full screen, where the
    /// Accessibility API can't see it; it's only ever a folder already open, so no new window appears.
    static func openWindow(for cwd: String, bundle: String) -> URL? {
        guard let folder = supportFolders[bundle], !cwd.isEmpty else { return nil }
        let storage = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(folder)/User/globalStorage/storage.json")
        guard let data = try? Data(contentsOf: storage),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = o["windowsState"] as? [String: Any] else { return nil }
        let windows = (state["openedWindows"] as? [[String: Any]] ?? []) + [state["lastActiveWindow"] as? [String: Any] ?? [:]]
        var best: (url: URL, depth: Int)?
        for w in windows {
            // A folder window, or a multi-root workspace (matched by the folder its file is in).
            let folderURL = (w["folder"] as? String).flatMap(URL.init(string:))
            let workspace = ((w["workspace"] as? [String: Any])?["configPath"] as? String).flatMap(URL.init(string:))
            guard let open = folderURL ?? workspace, open.isFileURL else { continue }
            let root = (folderURL ?? open.deletingLastPathComponent()).standardizedFileURL.path
            guard cwd == root || cwd.hasPrefix(root + "/") else { continue }
            let depth = root.split(separator: "/").count
            if best == nil || depth > best!.depth { best = (open, depth) }
        }
        return best?.url
    }

    /// Folder names a window title might show, most specific first: the session's folder,
    /// its git project, then the folders above it (the window may have a parent folder open).
    static func names(project: String, cwd: String) -> [String] {
        var parts = (cwd as NSString).pathComponents.filter { $0 != "/" }
        let home = (NSHomeDirectory() as NSString).pathComponents.filter { $0 != "/" }
        if parts.starts(with: home) { parts.removeFirst(home.count) }
        var out: [String] = []
        for (i, name) in parts.reversed().enumerated() {
            out.append(name)
            if i == 0, !project.isEmpty { out.append(project) }
        }
        if out.isEmpty, !project.isEmpty { out.append(project) }
        return out
    }

    /// Titles look like "file.swift — project" or "project (Workspace) — profile": the whole parts.
    static func titleParts(_ title: String) -> [String] {
        title.components(separatedBy: " — ").flatMap { $0.components(separatedBy: " - ") }
            .map { $0.replacingOccurrences(of: " (Workspace)", with: "").trimmingCharacters(in: .whitespaces) }
    }

    /// The title of an app's focused window (needs Accessibility; nil without it).
    static func focusedTitle(_ pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        var w: CFTypeRef?, t: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, &w) == .success,
              let win = w, CFGetTypeID(win) == AXUIElementGetTypeID() else { return nil }
        AXUIElementCopyAttributeValue(win as! AXUIElement, kAXTitleAttribute as CFString, &t)
        return t as? String
    }

    @discardableResult
    static func raise(_ app: NSRunningApplication, matching names: [String]) -> Bool {
        guard AXIsProcessTrusted() else {
            if !asked {
                asked = true
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            }
            return false
        }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return false }
        // Titles look like "file.swift — project" or "project (Workspace) — profile": compare whole parts.
        let titled: [(AXUIElement, [String])] = windows.map { w in
            var t: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
            return (w, titleParts(t as? String ?? ""))
        }
        for name in names {
            guard let (w, _) = titled.first(where: { $0.1.contains(name) }) else { continue }
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            return true
        }
        return false
    }
}

/// The "Stretch timer?" buttons drawn on the right of the bar while the mascot asks.
enum StretchPrompt {
    static let options: [(title: String, minutes: Int)] = [("5m", 5), ("10m", 10), ("15m", 15), ("Skip", 0)]

    static func rects(in bounds: CGRect) -> [CGRect] {
        let w: CGFloat = 44, gap: CGFloat = 4
        var x = bounds.maxX - 6 - (CGFloat(options.count) * w + CGFloat(options.count - 1) * gap)
        var out: [CGRect] = []
        for _ in options {
            out.append(CGRect(x: x, y: bounds.minY + 3, width: w, height: bounds.height - 6))
            x += w + gap
        }
        return out
    }

    static func draw(_ c: CGContext, bounds: CGRect) {
        for (r, o) in zip(rects(in: bounds), options) {
            c.setFillColor(o.minutes == 0 ? Brightness.gray(0.12)
                           : CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
            let a = NSAttributedString(string: o.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.white])
            let s = a.size()
            a.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
        }
    }

    /// The minutes of the button under x (0 = Skip), or nil if x is not on a button.
    static func minutes(at x: CGFloat, in bounds: CGRect) -> Int? {
        for (r, o) in zip(rects(in: bounds), options) where x >= r.minX && x < r.maxX { return o.minutes }
        return nil
    }
}


import Cocoa

// MARK: - Per-session extras the hook and the status line leave behind

/// What a session is up to beyond its state: the tool a permission prompt is about, Claude's
/// to-do progress, how much it has changed in git, and its running cost and output tokens.
struct SessionExtras {
    var askTool = ""                 // asks/<sid>: "<tool> <summary>"
    var askWhat = ""
    var todoDone = 0, todoTotal = 0  // todos/<sid>: "<done> <total> <doing now>"
    var todoNow = ""
    var added = 0, removed = 0       // git/<sid>: "<added> <removed>"
    var hasDiff = false
    var cost: Double?                // status/<sid>.json: cost.total_cost_usd
    var outputTokens: Int?           // status/<sid>.json: context_window.total_output_tokens

    private static let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar")

    static func read(_ sid: String) -> SessionExtras {
        var e = SessionExtras()
        if let line = firstLine(base.appendingPathComponent("asks/\(sid)")) {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            e.askTool = parts.first ?? ""
            e.askWhat = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        }
        if let line = firstLine(base.appendingPathComponent("todos/\(sid)")) {
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            if parts.count >= 2, let d = Int(parts[0]), let t = Int(parts[1]) {
                e.todoDone = d; e.todoTotal = t
                e.todoNow = parts.count > 2 ? parts[2] : ""
            }
        }
        if let line = firstLine(base.appendingPathComponent("git/\(sid)")) {
            let parts = line.split(separator: " ").compactMap { Int($0) }
            if parts.count == 2 { e.added = parts[0]; e.removed = parts[1]; e.hasDiff = true }
        }
        if let data = try? Data(contentsOf: base.appendingPathComponent("status/\(sid).json")),
           let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            e.cost = (o["cost"] as? [String: Any])?["total_cost_usd"] as? Double
            e.outputTokens = ((o["context_window"] as? [String: Any])?["total_output_tokens"] as? NSNumber)?.intValue
        }
        return e
    }

    private static func firstLine(_ url: URL) -> String? {
        (try? String(contentsOf: url, encoding: .utf8))?
            .split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init)
    }

    /// "Bash · npm test", for the permission prompt.
    var askSummary: String {
        guard !askTool.isEmpty else { return "" }
        let tool = askTool.hasPrefix("mcp__") ? (askTool.split(separator: "_").last.map(String.init) ?? askTool) : askTool
        return askWhat.isEmpty ? tool : "\(tool) · \(askWhat)"
    }

    /// "▰▰▱▱▱ 2/5 · Writing tests", while a to-do list is unfinished.
    var todoText: String? {
        guard todoTotal > 0, todoDone < todoTotal else { return nil }
        let cells = 5, filled = Int((Double(todoDone) / Double(todoTotal) * Double(cells)).rounded())
        let bar = String(repeating: "▰", count: filled) + String(repeating: "▱", count: cells - filled)
        return "\(bar) \(todoDone)/\(todoTotal)" + (todoNow.isEmpty ? "" : " · \(todoNow)")
    }

    /// "+120 −34".
    var diffText: String? { hasDiff && (added > 0 || removed > 0) ? "+\(added) −\(removed)" : nil }
}

/// "$0.12", "3.1k tokens".
enum Money {
    static func cost(_ usd: Double) -> String { usd < 10 ? String(format: "$%.2f", usd) : String(format: "$%.0f", usd) }
    static func tokens(_ n: Int) -> String {
        n < 1000 ? "\(n) tokens" : n < 1_000_000 ? String(format: "%.1fk tokens", Double(n) / 1000)
            : String(format: "%.1fM tokens", Double(n) / 1_000_000)
    }
}

// MARK: - Buttons drawn on the bar (Allow / Deny on a permission prompt, Stop while working)

enum BarButton { case allow, deny, stop }

enum BarButtons {
    private(set) static var hits: [(button: BarButton, minX: CGFloat, maxX: CGFloat)] = []

    static func width(_ buttons: [BarButton]) -> CGFloat {
        buttons.isEmpty ? 0 : buttons.map(size).reduce(0, +) + CGFloat(buttons.count - 1) * 4 + 8
    }

    private static func size(_ b: BarButton) -> CGFloat { b == .stop ? 40 : 52 }

    private static func title(_ b: BarButton) -> String {
        switch b {
        case .allow: return "Allow"
        case .deny: return "Deny"
        case .stop: return "■ Stop"
        }
    }

    /// Draws the buttons ending at `maxX`.
    static func draw(_ c: CGContext, _ buttons: [BarButton], maxX: CGFloat, bounds: CGRect) {
        hits = []
        var x = maxX - width(buttons) + 4
        for b in buttons {
            let r = CGRect(x: x, y: bounds.minY + 3, width: size(b), height: bounds.height - 6)
            let fill: CGColor
            switch b {
            case .allow: fill = CGColor(srgbRed: 0.33, green: 0.62, blue: 0.36, alpha: 1)
            case .deny: fill = Brightness.gray(0.17)
            case .stop: fill = Brightness.gray(0.14)
            }
            c.setFillColor(fill)
            c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
            let a = NSAttributedString(string: title(b), attributes: [
                .font: NSFont.systemFont(ofSize: b == .stop ? 10.5 : 11.5, weight: .medium), .foregroundColor: NSColor.white])
            let s = a.size()
            a.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
            hits.append((b, r.minX, r.maxX))
            x += size(b) + 4
        }
    }

    static func clear() { hits = [] }

    static func button(at x: CGFloat) -> BarButton? { hits.first { x >= $0.minX && x < $0.maxX }?.button }
}

// MARK: - Levels, streaks and outfits

/// XP for good moments: a finished reply (+2), passing tests (+5), a commit (+10) and a daily
/// streak bonus (+5 a day in a row, up to +35). Levels unlock outfits for the mascot.
enum Progress {
    private static let d = UserDefaults.standard
    static var xp: Int { d.integer(forKey: "xp") }
    static var streak: Int { d.integer(forKey: "streak") }
    static var prompts: Int { d.integer(forKey: "promptsTotal") }

    /// Level n needs 25·n·(n-1) XP: 50, 150, 300, 500, 750, 1050...
    static func level(for xp: Int) -> Int {
        var n = 1
        while 25 * (n + 1) * n <= xp { n += 1 }
        return n
    }
    static var level: Int { level(for: xp) }
    static func xpFor(level n: Int) -> Int { 25 * n * (n - 1) }

    /// Fraction of the way to the next level.
    static var progress: Double {
        let n = level, lo = xpFor(level: n), hi = xpFor(level: n + 1)
        return Double(xp - lo) / Double(max(1, hi - lo))
    }

    static let unlocks: [(level: Int, name: String)] = [(2, "a cap"), (4, "shades"), (6, "a bow tie"), (8, "a crown")]
    static func unlock(at level: Int) -> String? { unlocks.first { $0.level == level }?.name }

    /// Adds XP; returns the new level if this crossed one.
    @discardableResult
    static func add(_ points: Int) -> Int? {
        let before = level
        touchDay()
        d.set(xp + points, forKey: "xp")
        let after = level
        if after > before { d.set(today, forKey: "levelUpDay"); return after }
        return nil
    }

    static func countPrompt() {
        let n = prompts + 1
        d.set(n, forKey: "promptsTotal")
        if n % 100 == 0 { d.set(today, forKey: "milestoneDay") }   // a party hat for every 100th prompt
    }

    /// The first activity of a day extends the streak (or starts a new one) and pays the bonus.
    private static func touchDay() {
        let t = today, last = d.double(forKey: "lastActiveDay")
        guard last != t else { return }
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date(timeIntervalSince1970: t))!.timeIntervalSince1970
        let s = last == yesterday ? streak + 1 : 1
        d.set(s, forKey: "streak")
        d.set(t, forKey: "lastActiveDay")
        d.set(xp + 5 * min(s, 7), forKey: "xp")
    }

    /// A party today: levelled up, or hit a 100-prompt milestone.
    static var partyToday: Bool { d.double(forKey: "levelUpDay") == today || d.double(forKey: "milestoneDay") == today }

    /// Streak as shown: zero once a day has been missed.
    static var liveStreak: Int {
        let last = d.double(forKey: "lastActiveDay")
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date(timeIntervalSince1970: today))!.timeIntervalSince1970
        return last == today || last == yesterday ? streak : 0
    }

    private static var today: Double { Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 }

    static var outfitsOn: Bool {
        get { d.object(forKey: "outfits") as? Bool ?? true }
        set { d.set(newValue, forKey: "outfits") }
    }
}

enum Hat { case none, cap, crown, nightcap, party }

/// What the big mascot wears right now.
struct Outfit {
    var hat: Hat = .none
    var shades = false
    var bowTie = false
    var mug = false

    /// From the level, the time of day and what it's doing. `reading`: it has its reading glasses on.
    static func current(mood: Mood, reading: Bool, napping: Bool) -> Outfit {
        var o = Outfit()
        guard Progress.outfitsOn else { return o }
        let hour = Calendar.current.component(.hour, from: Date())
        let level = Progress.level
        if napping || (0..<5).contains(hour) { o.hat = .nightcap }
        else if Progress.partyToday { o.hat = .party }
        else if level >= 8 { o.hat = .crown }
        else if level >= 2 { o.hat = .cap }
        o.shades = level >= 4 && !reading && !napping
        o.bowTie = level >= 6
        o.mug = mood == .idle && !napping && (6..<11).contains(hour)
        return o
    }
}

// MARK: - Trackpad tap

enum Haptics {
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "haptics") }
        set { UserDefaults.standard.set(newValue, forKey: "haptics") }
    }

    /// Three gentle taps on the Force Touch trackpad (felt only while a finger rests on it).
    static func nudge() {
        guard enabled else { return }
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.12) {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }
}

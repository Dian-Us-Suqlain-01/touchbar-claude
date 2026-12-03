import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    /// False when a tap would start a new session instead of jumping to one.
    private var canJump = false
    /// With no session the mascot roams without text; a tap shows the text for a few seconds.
    var roaming: Bool { mood == .idle && !canJump && clock >= promptUntil }
    /// While the mascot is being petted the idle animation is paused, so it stays under your finger.
    private var petStart: Double?
    private var petEnd = 0.0
    /// After this long with nothing happening the mascot dozes off. The idle animation pauses too,
    /// so it sleeps (and wakes up) where it stopped.
    static let napAfter: Double = 2 * 60
    private var napStart: Double?
    private var lastActivity = CACurrentMediaTime()
    private var clock: Double { petStart ?? napStart ?? CACurrentMediaTime() }
    var isPetted: Bool { petStart != nil }
    private var wasRoaming = false
    private var roamStart = 0.0
    private var promptStart = 0.0
    private var promptUntil = 0.0
    private var slideFrom: CGFloat = 0
    private var preview: (mood: Mood, warning: Warning?, until: Double)?
    private var warning: Warning?
    private var lastWarningCheck = 0.0
    /// Little moments: a stretch after an hour of Claude working, a yawn on the first idle look each morning.
    enum Moment { case stretch, yawn }
    private var moment: (kind: Moment, start: Double)?
    private var workedFor = 0.0
    private var lastFrame = CACurrentMediaTime()
    static let stretchEvery: Double = 60 * 60
    /// The "Stretch timer?" prompt: when it was shown, and when the countdown the user started ends.
    private(set) var stretchOffer: Double?
    private(set) var stretchEnds: Double?
    static let offerFor: Double = 20          // seconds before an ignored prompt goes away
    static let stretchCycle: Double = 30      // while a timer runs, the mascot stretches this often
    var onAlert: (() -> Void)?                // asks the app to show the bar
    var offeringStretch: Bool { stretchOffer != nil }
    var stretchRunning: Bool { stretchEnds != nil }
    var onMoodChange: ((Mood) -> Void)?
    /// Sessions whose process is still running.
    private var live: [Session] = []
    /// The latest reaction-worthy moment per session (from the hook's events folder), and the
    /// states and moments already heard, so each one plays its sound once.
    private var events: [String: (kind: ReactionKind, at: Double)] = [:]
    private var heardStates: [String: String]?
    private var heardEvents: [String: Double] = [:]
    /// Previews of the new animations, cleared when the preview ends.
    private var previewTool: ToolKind?
    private var previewReaction: (kind: ReactionKind, start: Double)?
    private var buddiesPreview: Double?
    private var outfitPreview: Double?
    /// The session the big mascot is about (a running one when there is one), and each session's colour.
    private var mainId: String?
    /// The session you picked by tapping its buddy: it stays the big mascot until it ends, giving way
    /// only while another session needs you.
    private var pinned: String?
    /// Pinned by holding its buddy: switching windows and tapping other buddies leave it on stage.
    private(set) var locked = false
    private var pinnedSession: Session? {
        guard let p = pinned else { return nil }
        return live.first { $0.id == p }
    }
    private var colors: [String: Int]?
    /// Per running session: its to-dos, git changes, cost (read each poll), and whether Allow / Deny /
    /// Stop can reach it (a terminal session in Terminal, iTerm2 or an editor with the bridge).
    private var extras: [String: SessionExtras] = [:]
    private var answerable: Set<String> = []
    /// Each session's cost and output tokens when its current reply began, for "this reply" figures.
    private var costBase: [String: (work: Double, cost: Double, tokens: Int)] = [:]
    /// The session the bar's buttons act on, as last drawn.
    private var buttonSid: String?
    private var toast: (text: String, until: Double)?
    private var levelUp: (level: Int, at: Double)?
    private static let colorDir = dir.deletingLastPathComponent().appendingPathComponent("colors")

    func tick() {
        defer {
            if roaming && !wasRoaming { roamStart = CACurrentMediaTime() }   // always set off from home
            wasRoaming = roaming
        }
        let now = CACurrentMediaTime()
        if petStart != nil, now >= petEnd { endPet() }
        updateMoments(now)
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions()
        live = sessions.filter { Self.hostApp(of: $0.id) != nil }
        events = Self.readEvents(for: sessions)
        extras = Dictionary(uniqueKeysWithValues: live.map { ($0.id, SessionExtras.read($0.id)) })
        answerable = Set(live.filter { Self.canAnswer($0.id) }.map(\.id))
        updateCostBase()
        playSounds()
        followFocus()
        let couldJump = canJump
        canJump = !live.isEmpty
        if canJump != couldJump { wake() }          // a session started or ended
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { endPreview() }
        }
        setMood(m)
        let focus = focusSession.flatMap { f in live.contains { $0.id == f.id } ? f : nil }
        mainId = (focus ?? live.max { $0.updated < $1.updated } ?? focusSession)?.id
        assignColors()
        if let p = preview {
            warning = p.warning
            lastWarningCheck = 0          // go back to the real value as soon as the preview ends
        } else if now - lastWarningCheck >= 2 {
            lastWarningCheck = now
            warning = currentWarning()
        }
        if preview == nil { updateNap(now) }
    }

    private func updateMoments(_ now: Double) {
        let dt = now - lastFrame
        lastFrame = now
        guard dt < 5 else { return }                 // the Mac was asleep: don't count the gap
        if mood == .working { workedFor += dt }
        if let ends = stretchEnds, now >= ends {     // the user's countdown finished
            stretchEnds = nil
            moment = (.stretch, now)
            onAlert?()
        }
        if let m = moment {
            if now - m.start > (m.kind == .stretch ? stretchDuration : yawnDuration) { moment = nil }
            return
        }
        if let offer = stretchOffer {
            if mood != .idle {                       // Claude got busy: ask again at the next quiet moment
                stretchOffer = nil
                workedFor = Self.stretchEvery
            } else if now - offer > Self.offerFor {  // ignored: wait another hour
                stretchOffer = nil
            }
            return
        }
        guard mood == .idle, preview == nil, petStart == nil, napStart == nil else { return }
        if workedFor >= Self.stretchEvery {
            workedFor = 0
            stretchOffer = now
            onAlert?()
        } else if Self.yawnDue() {
            Self.markYawned()
            moment = (.yawn, now)
        }
    }

    private static func yawnDue() -> Bool {
        let cal = Calendar.current
        guard (6..<11).contains(cal.component(.hour, from: Date())) else { return false }
        let today = cal.startOfDay(for: Date()).timeIntervalSince1970
        return UserDefaults.standard.double(forKey: "yawnDay") != today
    }

    private static func markYawned() {
        UserDefaults.standard.set(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970, forKey: "yawnDay")
    }

    /// The user's answer to the prompt. 0 minutes skips it.
    func chooseStretch(minutes: Int) {
        stretchOffer = nil
        if minutes > 0 { stretchEnds = CACurrentMediaTime() + Double(minutes) * 60 }
    }

    func cancelStretchTimer() { stretchEnds = nil }

    func previewStretchOffer() {
        startPreview(.idle)
        stretchOffer = CACurrentMediaTime()
    }

    /// m:ss, rounded up so the last second still shows.
    static func mmss(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func previewMoment(_ kind: Moment) {
        startPreview(.idle)
        moment = (kind, CACurrentMediaTime())
    }

    private func updateNap(_ now: Double) {
        // A warning shown next to an open session matters more than a nap.
        if canJump && warning != nil { wake(); return }
        if mood == .idle, petStart == nil, napStart == nil, now - lastActivity >= Self.napAfter {
            napStart = now
        }
    }

    /// Something happened: wake up if dozing, and start counting the quiet time again.
    func wake() {
        lastActivity = CACurrentMediaTime()
        guard let start = napStart else { return }
        shiftClocks(by: lastActivity - start)
        napStart = nil
    }

    func previewNap() {
        startPreview(.idle)
        napStart = CACurrentMediaTime()
    }

    private func currentWarning() -> Warning? {
        // Context belongs to one session, so only warn while that session is still running.
        let (_, limits) = detailInfo()
        guard let l = limits else { return nil }
        return Warning.from(l, context: liveSession != nil ? l.context : nil)
    }

    func startPreview(_ m: Mood, warning: Warning? = nil) {
        previewTool = nil; previewReaction = nil; buddiesPreview = nil; outfitPreview = nil
        if m == .waiting { SoundFX.needsYou.play() }
        if m == .done { SoundFX.done.play() }
        preview = (m, warning, CACurrentMediaTime() + (m == .done ? 20 : 12))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func endPreview() {
        preview = nil
        previewTool = nil; previewReaction = nil; buddiesPreview = nil; outfitPreview = nil
        wake()
    }

    func previewTool(_ kind: ToolKind) {
        startPreview(.working)
        previewTool = kind
    }

    func previewReaction(_ kind: ReactionKind) {
        startPreview(.working)
        previewReaction = (kind, CACurrentMediaTime())
        (kind == .oops ? SoundFX.oops : SoundFX.win).play()
    }

    /// Tries on every outfit, two seconds each.
    func previewOutfits() {
        startPreview(.idle)
        outfitPreview = CACurrentMediaTime()
    }

    func previewLevelUp() {
        startPreview(.idle)
        levelUp = (Progress.level + 1, CACurrentMediaTime())
        SoundFX.win.play()
    }

    func previewBuddies() {
        startPreview(.working)
        buddiesPreview = CACurrentMediaTime()
    }

    // MARK: Reactions and sounds

    private static func readEvents(for sessions: [Session]) -> [String: (kind: ReactionKind, at: Double)] {
        let dir = Self.dir.deletingLastPathComponent().appendingPathComponent("events")
        var out: [String: (kind: ReactionKind, at: Double)] = [:]
        for s in sessions {
            guard let text = try? String(contentsOf: dir.appendingPathComponent(s.id), encoding: .utf8) else { continue }
            let parts = text.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, let kind = ReactionKind(rawValue: String(parts[0])), let at = Double(parts[1]) else { continue }
            out[s.id] = (kind, at)
        }
        return out
    }

    /// A session's reaction, while it's still playing.
    private func reaction(of sid: String) -> Reaction? {
        guard let e = events[sid] else { return nil }
        let t = Date().timeIntervalSince1970 - e.at
        return t >= 0 && t < e.kind.duration ? Reaction(kind: e.kind, t: t) : nil
    }

    /// One sound per poll at most, the most important first. Nothing plays for what was
    /// already there when the app started.
    private func playSounds() {
        var states: [String: String] = [:]
        for s in sessions { states[s.id] = s.state }
        defer { heardStates = states }
        let fresh = events.filter { heardEvents[$0.key] != $0.value.at }
        for (sid, e) in events { heardEvents[sid] = e.at }
        guard let before = heardStates else { return }
        let changed = sessions.filter { before[$0.id] != $0.state }.map(\.state)
        let now = Date().timeIntervalSince1970
        let kinds = fresh.values.filter { now - $0.at < 10 }.map(\.kind)
        if changed.contains("waiting") { SoundFX.needsYou.play() }
        else if kinds.contains(.oops) { SoundFX.oops.play() }
        else if changed.contains("done") { SoundFX.done.play() }
        else if !kinds.isEmpty { SoundFX.win.play() }
        if changed.contains("waiting") { Haptics.nudge() }
        earnXP(before: before, kinds: kinds)
    }

    /// XP: +2 a finished reply, +5 passing tests, +10 a commit (plus the daily streak bonus).
    private func earnXP(before: [String: String], kinds: [ReactionKind]) {
        for s in sessions where s.state == "working" && before[s.id] != "working" && before[s.id] != "waiting" {
            Progress.countPrompt()
        }
        let finished = sessions.filter { $0.state == "done" && before[$0.id] == "working" }.count
        let points = 2 * finished + 5 * kinds.filter { $0 == .tests }.count + 10 * kinds.filter { $0 == .commit }.count
        guard points > 0, let level = Progress.add(points) else { return }
        levelUp = (level, CACurrentMediaTime())
        SoundFX.win.play()
        onAlert?()
    }

    // MARK: Cost of the current reply

    private func updateCostBase() {
        for s in live {
            guard let cost = extras[s.id]?.cost else { continue }
            if costBase[s.id]?.work != s.workStart {
                costBase[s.id] = (s.workStart, cost, extras[s.id]?.outputTokens ?? 0)
            }
        }
        let ids = Set(live.map(\.id))
        costBase = costBase.filter { ids.contains($0.key) }
    }

    /// What the session's current (or just finished) reply has cost so far, and its output tokens.
    private func replyCost(_ s: Session) -> (cost: Double, tokens: Int)? {
        guard let base = costBase[s.id], base.work == s.workStart, let cost = extras[s.id]?.cost else { return nil }
        return (max(0, cost - base.cost), max(0, (extras[s.id]?.outputTokens ?? 0) - base.tokens))
    }

    private func costText(_ s: Session) -> String? {
        guard let r = replyCost(s), r.cost >= 0.01 || r.tokens > 0 else { return nil }
        var parts: [String] = []
        if r.cost >= 0.01 { parts.append(Money.cost(r.cost)) }
        if r.tokens > 0 { parts.append(Money.tokens(r.tokens)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Allow / Deny / Stop from the bar

    /// A terminal session (not the VS Code panel or the Claude app) in Terminal, iTerm2, or an
    /// editor with the bridge, so a key press reaches it.
    private static func canAnswer(_ sid: String) -> Bool {
        let lines = metaLines(sid)
        let entry = lines.count > 7 ? lines[7] : ""
        guard entry.isEmpty || entry == "cli", let app = hostApp(of: sid) else { return false }
        let bundle = app.bundleIdentifier ?? ""
        return TerminalTyper.canFocus(bundle) || (EditorWindows.isEditor(bundle) && EditorWindows.bridgeInstalled(bundle))
    }

    /// A tap on Allow, Deny or Stop.
    func answer(_ b: BarButton) {
        guard let sid = buttonSid else { return }
        let need = b == .stop ? "working" : "waiting"
        let said = b == .allow ? "Allowed" : b == .deny ? "Denied" : "Stopped"
        press(b == .allow ? .enter : .esc, in: sid, whileState: need) { [weak self] text in
            self?.toast = (text ?? said, CACurrentMediaTime() + 3)
            self?.wake()
        }
    }

    enum SessionKey { case enter, esc
        var code: CGKeyCode { self == .enter ? 36 : 53 }
        var name: String { self == .enter ? "enter" : "esc" }
    }

    /// Presses a key in a session's terminal, only while it is still in `state` (so Allow can never
    /// land on the prompt input, nor Stop on a session that has finished). `report(nil)` when sent.
    private func press(_ key: SessionKey, in sid: String, whileState state: String, report: @escaping (String?) -> Void) {
        let stillThere = { Self.readSessions().first { $0.id == sid }?.state == state }
        guard stillThere() else { return report(state == "waiting" ? "Already answered" : "Claude already stopped") }
        guard let app = Self.hostApp(of: sid) else { return report("That session has ended") }
        let bundle = app.bundleIdentifier ?? "", name = app.localizedName ?? "its app"
        let lines = Self.metaLines(sid)
        if EditorWindows.isEditor(bundle) {
            guard EditorWindows.bridgeInstalled(bundle) else { return report("Run ./install.sh to add the bridge to \(name)") }
            let pids = lines.count > 3 ? lines[3].split(separator: " ").joined(separator: ",") : ""
            bringForward(sid)                  // so you see what you answered
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard stillThere() else { return report(state == "waiting" ? "Already answered" : "Claude already stopped") }
                EditorWindows.sendKey(key.name, pids: pids, bundle: bundle)
                report(nil)
            }
        } else if TerminalTyper.canFocus(bundle), let pid = Self.claudePid(of: sid), let tty = TerminalTyper.tty(of: pid) {
            guard KeyTyper.allowed else {
                KeyTyper.requestAccess()
                return report("Allow Touchbar Claude in Accessibility settings")
            }
            TerminalTyper.focus(tty: tty, in: bundle) { ok in
                guard ok else { return report("Couldn't find that \(name) tab") }
                // Only press once that app is really in front, so the key never lands somewhere else.
                func attempt(_ n: Int) {
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            guard stillThere() else { return report("Already answered") }
                            KeyTyper.press(key.code)
                            report(nil)
                        }
                    } else if n < 20 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
                    } else {
                        report("Couldn't bring \(name) to the front")
                    }
                }
                attempt(0)
            }
        } else {
            report("Answer it in \(name)")
        }
    }

    private func sessionMood(_ s: Session) -> Mood {
        let now = Date().timeIntervalSince1970
        switch s.state {
        case "waiting": return .waiting
        case "working": return now - s.updated < Self.staleWorking ? .working : .idle
        case "done": return now - s.since < Self.doneHold ? .done : .idle
        default: return .idle
        }
    }

    /// Gives each running session a colour no other running session has, and saves it to
    /// colors/<session> ("index r g b name") for the status line to show in Terminal.
    private func assignColors() {
        let fm = FileManager.default
        var colors = self.colors ?? [:]
        if self.colors == nil {                     // first run: pick up the colours from before a restart
            for f in (try? fm.contentsOfDirectory(atPath: Self.colorDir.path)) ?? [] where !f.hasPrefix(".") {
                let text = try? String(contentsOf: Self.colorDir.appendingPathComponent(f), encoding: .utf8)
                if let i = text?.split(separator: " ").first.flatMap({ Int($0) }) { colors[f] = i }
            }
        }
        let ids = Set(sessions.map(\.id))
        for sid in colors.keys where !ids.contains(sid) {
            colors[sid] = nil
            try? fm.removeItem(at: Self.colorDir.appendingPathComponent(sid))
        }
        for s in live.sorted(by: { $0.since < $1.since }) where colors[s.id] == nil {
            let used = Set(live.compactMap { colors[$0.id] })
            let i = (0..<SessionColor.all.count).first { !used.contains($0) } ?? live.count % SessionColor.all.count
            colors[s.id] = i
            let c = SessionColor.all[i]
            let line = "\(i) \(c.rgb >> 16 & 0xFF) \(c.rgb >> 8 & 0xFF) \(c.rgb & 0xFF) \(c.name)\n"
            try? fm.createDirectory(at: Self.colorDir, withIntermediateDirectories: true)
            try? line.write(to: Self.colorDir.appendingPathComponent(s.id), atomically: true, encoding: .utf8)
        }
        self.colors = colors
    }

    private func color(of sid: String?) -> Int { sid.flatMap { colors?[$0] } ?? 0 }

    /// Every running session except the one the big mascot is about, in a steady order.
    private func buddies() -> [Buddy] {
        if let start = buddiesPreview {
            let t = CACurrentMediaTime() - start
            return [Buddy(id: "", mood: .waiting, t: t, color: 1), Buddy(id: "", mood: .done, t: t, color: 2),
                    Buddy(id: "", mood: .idle, t: t, color: 3)]
        }
        let now = Date().timeIntervalSince1970
        return live.filter { $0.id != mainId }.sorted { color(of: $0.id) < color(of: $1.id) }.prefix(4).map {
            Buddy(id: $0.id, mood: sessionMood($0), t: now - $0.since, reaction: reaction(of: $0.id), color: color(of: $0.id))
        }
    }

    /// Where a slash command should go: the session in the app you're using (its most recent one),
    /// else the session the bar is about.
    func commandTarget() -> (sid: String?, app: NSRunningApplication?, meta: [String]) {
        if let front = NSWorkspace.shared.frontmostApplication {
            for s in live.sorted(by: { $0.updated > $1.updated })
            where Self.hostApp(of: s.id)?.processIdentifier == front.processIdentifier {
                return (s.id, front, Self.metaLines(s.id))
            }
        }
        guard let s = liveSession else { return (nil, nil, []) }
        return (s.id, Self.hostApp(of: s.id), Self.metaLines(s.id))
    }

    private var usageCache: (at: Double, usage: AccountUsage?)?
    /// Plan usage from the newest status line snapshot of any session (account-wide).
    func accountUsage() -> AccountUsage? {
        let now = CACurrentMediaTime()
        if let c = usageCache, now - c.at < 2 { return c.usage }
        let u = AccountUsage.latest()
        usageCache = (now, u)
        return u
    }

    // MARK: Following the window you're in

    /// Make the session in the window you switch to the big mascot.
    static var followsFocus: Bool {
        get { UserDefaults.standard.object(forKey: "followFocus") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "followFocus") }
    }
    private var lastFocus = ""
    private var askingTTY = false

    /// Checks, each poll, which window is in front. Only when that changes does it work out which
    /// session lives there (from the window title in an editor, or the selected tab's tty in Terminal
    /// or iTerm2) and swaps it in. Windows without a session leave the big mascot alone.
    private func followFocus() {
        guard Self.followsFocus, !locked, live.count > 1, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid(), let bundle = front.bundleIdentifier else { return }
        let here = live.filter { Self.hostApp(of: $0.id)?.processIdentifier == front.processIdentifier }
        guard !here.isEmpty else { return }
        let title = EditorWindows.focusedTitle(front.processIdentifier) ?? ""
        let terminal = EditorWindows.isEditor(bundle) ? EditorWindows.focusedTerminal() : nil
        let key = "\(front.processIdentifier)|\(title)|\(terminal?.pid ?? 0)"
        guard key != lastFocus else { return }
        lastFocus = key
        // The terminal you switched to in an editor (reported by the bridge) names its session exactly.
        if let pid = terminal?.pid, let s = here.first(where: {
            let m = Self.metaLines($0.id)
            return m.count > 3 && m[3].split(separator: " ").contains { Int($0) == pid }
        }) {
            pick(s.id)
            return
        }
        if EditorWindows.isEditor(bundle) {
            let parts = EditorWindows.titleParts(title)
            // The most specific match: the session's own folder beats its project, which beats a folder above it.
            let scored = here.compactMap { s -> (Session, Int)? in
                let m = Self.metaLines(s.id)
                let names = EditorWindows.names(project: m.count > 4 ? m[4] : "", cwd: m.count > 1 ? m[1] : "")
                return names.firstIndex(where: parts.contains).map { (s, $0) }
            }
            guard let best = scored.map(\.1).min() else { return }
            let matches = scored.filter { $0.1 == best }.map(\.0)
            if matches.contains(where: { $0.id == mainId }) { return }   // already showing one from this window
            pick(matches.max { $0.updated < $1.updated }?.id)
        } else if TerminalTyper.canFocus(bundle), !askingTTY {
            askingTTY = true
            TerminalTyper.selectedTTY(in: bundle) { [weak self] tty in
                guard let self else { return }
                self.askingTTY = false
                guard let tty else { return }
                self.pick(here.first { Self.claudePid(of: $0.id).flatMap(TerminalTyper.tty(of:)) == tty }?.id)
            }
        }
    }

    /// Holding a buddy: lock it on the main stage.
    func pin(_ sid: String) {
        guard live.contains(where: { $0.id == sid }) else { return }
        pinned = sid
        locked = true
        lastPoll = 0
        wake()
    }

    /// More than one session running, so there's something to pin against.
    var canPin: Bool { live.count > 1 }

    /// Holding the big mascot: pin the session it's showing, or unpin it if it already is.
    func togglePinMain() {
        if locked { unpin() } else if let id = mainId { pin(id) }
    }

    func unpin() {
        locked = false
        lastFocus = ""                 // follow the window you're in again straight away
        wake()
    }

    private func pick(_ sid: String?) {
        guard let sid, sid != pinned else { return }
        pinned = sid
        lastPoll = 0
        wake()
    }

    /// A tap on a buddy: bring its session forward.
    func jump(to sid: String) {
        if !locked {                   // a pinned session keeps the stage
            pinned = sid
            lastPoll = 0               // swap it in on the next frame
        }
        wake()
        bringForward(sid)
    }

    /// Brings a session forward: its own window and tab in Terminal or iTerm2, its project's
    /// window in VS Code (by its title, for both the terminal and the extension panel). Other apps
    /// come forward as a whole.
    private func bringForward(_ sid: String) {
        guard let app = Self.hostApp(of: sid) else { return }
        let activate = { _ = app.activate(options: [.activateAllWindows]) }
        let tty = Self.claudePid(of: sid).flatMap(TerminalTyper.tty(of:))
        let bundle = app.bundleIdentifier ?? ""
        if let tty, TerminalTyper.canFocus(bundle) {
            TerminalTyper.focus(tty: tty, in: bundle) { ok in if !ok { activate() } }
            return
        }
        guard EditorWindows.isEditor(bundle) else { activate(); return }
        let lines = Self.metaLines(sid)
        let cwd = lines.count > 1 ? lines[1] : ""
        // Several sessions can share one window as terminal tabs: once the window is in front, the
        // bridge extension (editor-bridge/) shows the tab running this session's Claude.
        defer {
            let pids = lines.count > 3 ? lines[3].split(separator: " ").joined(separator: ",") : ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                EditorWindows.showTerminal(pids: pids, bundle: bundle)
            }
        }
        if EditorWindows.raise(app, matching: EditorWindows.names(project: lines.count > 4 ? lines[4] : "", cwd: cwd)) {
            activate()
        } else if let window = EditorWindows.openWindow(for: cwd, bundle: bundle), let appURL = app.bundleURL {
            // On another Space or full screen: the editor switches to the window that has it open.
            NSWorkspace.shared.open([window], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            activate()
        }
        // Not the Claude Code extension's "open session" link: it opens in whichever window is
        // in front, and a window that doesn't hold the conversation resumes it as a second copy.
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        endPet()
        wake()
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    /// Called while a finger strokes the mascot. It stays happy for a moment after the last stroke.
    func pet() {
        guard mood == .idle else { return }          // not while it's busy
        wake()
        let now = CACurrentMediaTime()
        if petStart == nil { petStart = now }
        petEnd = now + 2
    }

    /// Moves the animation clocks forward by the pause, so it carries on from where it stopped.
    private func endPet() {
        guard let start = petStart else { return }
        shiftClocks(by: CACurrentMediaTime() - start)
        petStart = nil
        lastActivity = CACurrentMediaTime()
    }

    private func shiftClocks(by paused: Double) {
        animStart += paused
        roamStart += paused
        promptStart += paused
        promptUntil += paused
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return out
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if pinned != nil, pinnedSession == nil { pinned = nil; locked = false }   // that session has ended
        if let p = pinnedSession, !waiting.contains(where: { $0.id != p.id }) { return sessionMood(p) }
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        if let p = pinnedSession, mood != .waiting || p.state == "waiting" { return p }
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = (liveSession ?? focusSession)?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                info.diff = (extras[sid] ?? SessionExtras.read(sid)).diffText ?? ""
                d = info
            }
        }
        var l: Limits?
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// A tap on the full bar. While roaming, the first tap only shows "Tap to start Claude";
    /// a tap after that opens Claude.
    func tap() {
        wake()
        guard roaming else { openClaude(); return }
        promptStart = CACurrentMediaTime()
        promptUntil = promptStart + 6
        slideFrom = Renderer.roamX
        wasRoaming = false
    }

    /// Brings the app running a Claude session to the front (Terminal, iTerm, VS Code, Claude...).
    /// With no session running, starts a new one in Terminal.
    func openClaude() {
        wake()
        if let s = liveSession {
            bringForward(s.id)
            return
        }
        startSession()
    }

    /// The running session the bar acts on: the one it is about, else the newest.
    var liveSession: Session? {
        let focus = focusSession
        let others = sessions.filter { $0.id != focus?.id }.sorted { $0.updated > $1.updated }
        return ((focus.map { [$0] } ?? []) + others).first { Self.hostApp(of: $0.id) != nil }
    }

    /// Types `/model x` or `/effort x` into a session's Terminal tab. `report` gets a line for the bar.
    func send(_ choice: Choice, _ option: String, to sid: String, report: @escaping (String) -> Void) {
        sessions = Self.readSessions()          // the state must be current before typing anything
        guard let s = sessions.first(where: { $0.id == sid }), let app = Self.hostApp(of: sid),
              let pid = Self.claudePid(of: sid) else { return report("That session has ended") }
        // Only at the prompt: typing into a permission question could answer it.
        guard s.state == "idle" || s.state == "done" else { return report("Claude is busy · try when it's done") }
        guard app.bundleIdentifier == "com.apple.Terminal", let tty = TerminalTyper.tty(of: pid) else {
            return report("Switching only works in Terminal")
        }
        let line = "/\(choice.rawValue) \(option)"
        TerminalTyper.type(line, tty: tty) { error in report(error ?? "Sent \(line)") }
    }

    /// The Claude process of a session, or nil if it has exited. It is the first pid recorded
    /// by the hook; the rest are its ancestors (shell, terminal app).
    private static func claudePid(of sid: String) -> pid_t? {
        let lines = metaLines(sid)
        let first = (lines.count > 3 ? lines[3] : "").split(separator: " ").first.flatMap { pid_t($0) }
        return first.flatMap { kill($0, 0) == 0 ? $0 : nil }
    }

    private static func metaLines(_ sid: String) -> [String] {
        let meta = dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        return (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n") ?? []
    }

    /// The app hosting a session, or nil if that session's process has exited.
    private static func hostApp(of sid: String) -> NSRunningApplication? {
        guard let claude = claudePid(of: sid) else { return nil }
        let lines = metaLines(sid)
        if let app = guiApp(above: claude) { return app }
        guard lines.count > 2, !lines[2].isEmpty else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
    }

    private var lastStart = -Double.infinity

    /// Opens a new Terminal window in the home folder and runs `claude`. Uses a .command
    /// file, so macOS doesn't ask for Automation permission.
    func startSession() {
        // A new session takes a moment to report in; don't open a second window meanwhile.
        let now = CACurrentMediaTime()
        guard now - lastStart >= 5 else { return }
        lastStart = now

        let script = Self.dir.deletingLastPathComponent().appendingPathComponent("new-session.command")
        // Login + interactive shell so `claude` is on PATH; the window stays usable after it exits.
        let body = "#!/bin/zsh -il\ncd ~\nclear\nclaude\(Choice.launchFlags)\nexec /bin/zsh -il\n"
        do {
            try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch {
            NSLog("Touchbar Claude: couldn't write %@: %@", script.path, error.localizedDescription)
            return
        }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("Touchbar Claude: couldn't open Terminal: %@", error.localizedDescription) }
        }
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    func scene() -> Scene { decorate(baseScene()) }

    /// Outfit, buttons, level-ups and short notices on top of the scene.
    private func decorate(_ base: Scene) -> Scene {
        var s = base
        let now = CACurrentMediaTime()
        s.outfit = Outfit.current(mood: s.mood, reading: s.mood == .working && s.tool == .read, napping: s.nap != nil)
        if let start = outfitPreview, preview != nil {
            let looks: [(String, Outfit)] = [
                ("Level 2 · a cap", Outfit(hat: .cap)),
                ("Level 4 · shades", Outfit(hat: .cap, shades: true)),
                ("Level 6 · a bow tie", Outfit(hat: .cap, shades: true, bowTie: true)),
                ("Level 8 · a crown", Outfit(hat: .crown, shades: true, bowTie: true)),
                ("Mornings · coffee", Outfit(mug: true)),
                ("After midnight · a nightcap", Outfit(hat: .nightcap)),
                ("Level-up days · a party hat", Outfit(hat: .party)),
            ]
            let look = looks[Int((now - start) / 1.7) % looks.count]
            s.outfit = look.1
            s.title = "Outfits"; s.subtitle = look.0
        }
        buttonSid = nil
        if preview == nil && !s.roaming && stretchOffer == nil && s.nap == nil {
            if s.mood == .waiting, let f = focusSession, f.state == "waiting", answerable.contains(f.id) {
                s.buttons = [.allow, .deny]
                buttonSid = f.id
                if let ask = extras[f.id]?.askSummary, !ask.isEmpty { s.subtitle = ask }   // what it's asking to do
                s.buddies = Array(s.buddies.prefix(2))                                    // the buttons need the room
            } else if s.mood == .working, s.reaction == nil, let id = mainId,
                      working.contains(where: { $0.id == id }), answerable.contains(id) {
                s.buttons = [.stop]
                buttonSid = id
            }
        }
        if let l = levelUp {
            if now - l.at < 6, s.mood != .waiting {
                s.title = "Level up!"
                s.subtitle = "Level \(l.level)" + (Progress.unlock(at: l.level).map { " · unlocked \($0)" } ?? "")
                s.roaming = false
            } else if now - l.at >= 6 { levelUp = nil }
        }
        if let t = toast {
            if now < t.until { s.subtitle = t.text; s.roaming = false } else { toast = nil }
        }
        return s
    }

    private func baseScene() -> Scene {
        var s = moodScene()
        if !s.roaming { s.buddies = buddies() }
        if preview == nil {
            s.color = color(of: mainId)
            s.pinned = locked && mainId == pinned
        }
        // Stays put (no strolling) while a prompt, a timer or the end-of-timer stretch is on screen.
        if s.mood == .idle && (stretchEnds != nil || stretchOffer != nil || moment?.kind == .stretch) { s.still = true }
        if let start = napStart {
            s.nap = CACurrentMediaTime() - start
            if !s.roaming { s.title = "Napping"; s.subtitle = "Tap to wake Claude" }
            return s
        }
        if let start = petStart {
            s.pet = CACurrentMediaTime() - start
            if !s.roaming { s.title = "Hehe!"; s.subtitle = "Claude loves the pats" }
            return s                   // too happy to be tired or stressed
        }
        if let m = moment {
            let elapsed = CACurrentMediaTime() - m.start
            switch m.kind {
            case .stretch:
                s.stretch = elapsed
                if !s.roaming { s.title = "Stretch break"; s.subtitle = "Rest your eyes and roll your shoulders" }
            case .yawn:
                s.yawn = elapsed
                if !s.roaming { s.title = "Good morning"; s.subtitle = "Yawn... let's get going" }
            }
            return s
        }
        if stretchOffer != nil {
            s.title = "Stretch timer?"; s.subtitle = ""; s.roaming = false
            s.buddies = []             // the buttons need the room
            return s
        }
        if let ends = stretchEnds {
            let left = Self.mmss(ends - CACurrentMediaTime())
            if s.mood == .working { s.subtitle += " · stretch in \(left)" }
            if s.mood == .idle {
                s.title = "Stretch timer"; s.subtitle = "\(left) left"; s.roaming = false
                let phase = CACurrentMediaTime().truncatingRemainder(dividingBy: Self.stretchCycle)
                if phase < stretchDuration { s.stretch = phase }     // a stretch every cycle
            }
        }
        guard let w = warning else { return s }
        s.health = w.health
        switch s.mood {
        case .idle where canJump || preview != nil:
            s.title = w.health == .tired ? "Tired" : "Stressed"
            s.subtitle = w.text
            s.roaming = false
        case .working:
            s.subtitle += " · " + w.short
        default:
            break                      // keep "Needs you", "Done!" and "Tap to start Claude"
        }
        return s
    }

    private func moodScene() -> Scene {
        let t = clock - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        switch mood {
        case .idle:
            if canJump { return Scene(mood: .idle, t: t, title: "Ready", subtitle: "Waiting for your prompt") }
            let prompting = clock < promptUntil
            return Scene(mood: .idle, t: clock - (prompting ? promptStart : roamStart), title: "Ready",
                         subtitle: "Tap to start Claude", roaming: !prompting,
                         slideFrom: prompting ? slideFrom : 0)
        case .waiting:
            let n = waiting.count
            return Scene(mood: .waiting, t: t, title: "Needs you",
                         subtitle: n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission")
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            // The big mascot's own session first.
            let w = working.sorted { ($0.id == mainId ? 1 : 0, $0.updated) > ($1.id == mainId ? 1 : 0, $1.updated) }
            var sub: String
            if let s = w.first, !isPreview {
                // Claude's to-do progress when it keeps a list, else what it's doing.
                sub = "\(extras[s.id]?.todoText ?? Self.label(for: s.tool)) · \(Self.duration(now - s.workStart))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
                if let cost = costText(s) { sub += " · \(cost)" }
            } else {
                sub = "Editing files · \(Self.duration(t))"
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(w.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            var s = Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
            s.tool = previewTool ?? (isPreview ? .build : ToolKind.of(w.first?.tool ?? ""))
            if let p = previewReaction {
                let rt = CACurrentMediaTime() - p.start
                if rt < p.kind.duration { s.reaction = Reaction(kind: p.kind, t: rt) }
            } else if !isPreview, let sid = w.first?.id {
                s.reaction = reaction(of: sid)
            }
            if let r = s.reaction {
                switch r.kind {
                case .commit: s.title = "Committed!"; s.subtitle = "Nice one"
                case .tests: s.title = "Tests passed!"; s.subtitle = "All green"
                case .oops:
                    s.title = "Oops"
                    s.subtitle = Self.failed(isPreview ? "Bash" : w.first?.tool ?? "") + " failed · Claude's on it"
                }
            }
            return s
        case .done:
            var sub = "All finished"
            if let s = done.first(where: { $0.id == mainId }) ?? done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
                if let cost = costText(s) { sub += " · \(cost)" }
                if let diff = extras[s.id]?.diffText { sub += " · \(diff)" }
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    /// What went wrong, for "… failed".
    static func failed(_ tool: String) -> String {
        switch ToolKind.of(tool) {
        case .terminal: return "A command"
        case .read: return "Reading a file"
        case .search: return "A search"
        case .build: return tool.hasPrefix("mcp__") || tool.isEmpty ? "A tool" : "An edit"
        case .think, .subagent: return "A step"
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Sound effects (macOS system sounds, off until turned on in the menu)

enum SoundFX: String, CaseIterable {
    case needsYou, done, win, oops

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "soundEffects") }
        set { UserDefaults.standard.set(newValue, forKey: "soundEffects") }
    }
    private static var playing: NSSound?        // keeps the sound alive until it finishes

    var title: String {
        switch self {
        case .needsYou: return "Needs you"
        case .done: return "Done"
        case .win: return "Commit or tests passed"
        case .oops: return "Oops"
        }
    }

    /// Every macOS system sound, for picking one per event.
    static let systemSounds = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse",
                               "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

    /// Sound packs: a sound and volume for each event (needs you, done, win, oops).
    enum Pack: String, CaseIterable {
        case classic, quiet, retro, silly
        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        var sounds: [SoundFX: (String, Float)] {
            switch self {
            case .classic: return [.needsYou: ("Glass", 0.5), .done: ("Hero", 0.45), .win: ("Pop", 0.6), .oops: ("Funk", 0.35)]
            case .quiet: return [.needsYou: ("Tink", 0.35), .done: ("Purr", 0.3), .win: ("Pop", 0.3), .oops: ("Bottle", 0.25)]
            case .retro: return [.needsYou: ("Morse", 0.45), .done: ("Ping", 0.45), .win: ("Blow", 0.5), .oops: ("Basso", 0.35)]
            case .silly: return [.needsYou: ("Submarine", 0.5), .done: ("Frog", 0.5), .win: ("Sosumi", 0.5), .oops: ("Funk", 0.4)]
            }
        }
    }

    static var pack: Pack {
        get { Pack(rawValue: UserDefaults.standard.string(forKey: "soundPack") ?? "") ?? .classic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "soundPack") }
    }

    /// A sound picked for this event in the menu, else nil (the pack's).
    var override: String? {
        get { UserDefaults.standard.string(forKey: "sound.\(rawValue)") }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "sound.\(rawValue)") }
    }

    var sound: (name: String, volume: Float) {
        let fromPack = Self.pack.sounds[self] ?? ("Pop", 0.5)
        return (override ?? fromPack.0, fromPack.1)
    }

    func play(force: Bool = false) {
        guard Self.enabled || force else { return }
        let (name, volume) = sound
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        sound.volume = volume
        Self.playing?.stop()
        Self.playing = sound
        sound.play()
    }
}

// MARK: - Views

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: ((CGFloat) -> Void)?     // x position of the tap
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// The current finger drag: the furthest point in this direction, and how often it has turned.
    private var stroke = (edge: CGFloat(0), direction: CGFloat(0), turns: 0)
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { picker = nil; notice = nil; detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }
    private var picker: Picker?
    private var notice: (text: String, until: Double)?

    /// A tap in the details view: the model opens the picker, anywhere else goes to Claude.
    func detailsTap(_ x: CGFloat) {
        detailsUntil = CACurrentMediaTime() + 15
        notice = nil
        if var p = picker {
            let hit = p.buttons(in: bounds, details: model.detailInfo().0).first { x >= $0.rect.minX && x < $0.rect.maxX }
            switch hit?.action {
            case .page(let page): p.page = page; picker = p
            case .choose(let option):
                picker = nil
                if let sid = p.sessionId, let option {
                    model.send(p.page, option, to: sid) { [weak self] text in
                        self?.notice = (text, CACurrentMediaTime() + 4)
                    }
                } else {
                    p.page.next = option
                }
            case .close: picker = nil
            case nil: break
            }
            return
        }
        let live = model.liveSession
        let chipEnd: CGFloat = live == nil ? DetailsRenderer.nextChipEnd : DetailsRenderer.modelChipEnd
        if x >= 54 && x < chipEnd { picker = Picker(sessionId: live?.id) } else { model.openClaude() }
    }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
        if !compact {
            let pan = NSPanGestureRecognizer(target: self, action: #selector(stroked(_:)))
            pan.allowedTouchTypes = .direct
            addGestureRecognizer(pan)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Room for a page, leaving space on the right for the page switcher (112). The 15"/16" Touch Bar
    /// has about 660 pt for apps, the 13" one (2008 px, not 2170) about 81 pt less.
    /// Override with `defaults write com.touchbarclaude.app pageWidth -float <pt>`.
    static let fullWidth: CGFloat = {
        if let w = UserDefaults.standard.object(forKey: "pageWidth") as? Double, w >= 300 { return CGFloat(w) }
        return smallTouchBar ? 455 : 540
    }()

    /// 13-inch MacBook Pros with a Touch Bar (2016-2022).
    static var smallTouchBar: Bool {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return ["MacBookPro13,2", "MacBookPro13,1", "MacBookPro14,2", "MacBookPro15,2", "MacBookPro15,4",
                "MacBookPro16,2", "MacBookPro16,3", "MacBookPro17,1", "Mac14,7"].contains(String(cString: buf))
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        onTap?(g.location(in: self).x)
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began, !model.isPetted else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        model.wake()
        let x = g.location(in: self).x
        if !compact && !showingDetails {
            if let sid = Renderer.buddy(at: x) {               // hold a buddy: pin it to the main stage
                if !sid.isEmpty { model.pin(sid) }
                return
            }
            if model.canPin && x < Renderer.mascotZone {       // hold the big mascot: pin or unpin it
                model.togglePinMain()
                return
            }
        }
        onLongPress?()
    }

    /// Petting: drag a finger back and forth over the mascot.
    @objc private func stroked(_ g: NSPanGestureRecognizer) {
        let x = g.location(in: self).x
        switch g.state {
        case .began:
            stroke = (x, 0, 0)
            swallowTap = true              // a stroke is not a tap
        case .changed:
            let moved = x - stroke.edge
            if stroke.direction == 0 {
                if abs(moved) > 5 { stroke = (x, moved > 0 ? 1 : -1, 0) }
            } else if moved * stroke.direction > 0 {
                stroke.edge = x
            } else if abs(moved) > 5 {
                stroke = (x, -stroke.direction, stroke.turns + 1)
            }
            // Two turns (there, back and there again), close to the mascot.
            if stroke.turns >= 2, !showingDetails, abs(x - Renderer.mascotCentre) < 45 { model.pet() }
        case .ended, .cancelled, .failed:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.swallowTap = false }
        default:
            break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            if let n = notice, CACurrentMediaTime() < n.until {
                DetailsRenderer.drawNotice(bounds: bounds, n.text)
            } else if let picker {
                picker.draw(c, bounds: bounds, details: d)
            } else if model.liveSession == nil {
                DetailsRenderer.drawNext(c, bounds: bounds)
            } else {
                DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
            }
        } else {
            picker = nil
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: compact)
            if !compact && model.offeringStretch { StretchPrompt.draw(c, bounds: bounds) }
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    let navId = NSTouchBarItem.Identifier("com.touchbarclaude.nav")
    var bar: NSTouchBar!

    // Pages: the mascot (status), "/" (slash commands) and stats, switched from the right of the bar.
    enum Page: Int { case status, commands, stats }
    private(set) var page: Page = .status
    let pageHost = NSView()
    let commandsPage = CommandsPage(frame: .zero)
    let today = TodayStats()
    var statsView: StatsView!
    var nav: NSSegmentedControl!
    static let navWidth: CGFloat = 112

    /// Press Return after typing a command (off: it's typed and you press Return yourself).
    var runCommands: Bool {
        get { UserDefaults.standard.object(forKey: "runCommands") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "runCommands") }
    }
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let stretchItem = NSMenuItem(title: "Cancel stretch timer", action: nil, keyEquivalent: "")

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the running Claude session, or start one. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] _ in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.setPage(.status)
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] x in
            guard let self else { return }
            if self.fullView.showingDetails {
                self.fullView.detailsTap(x)
            } else if self.model.offeringStretch, let minutes = StretchPrompt.minutes(at: x, in: self.fullView.bounds) {
                self.model.chooseStretch(minutes: minutes)
            } else if let b = BarButtons.button(at: x) {
                self.model.answer(b)                            // Allow / Deny / Stop
            } else if let sid = Renderer.buddy(at: x) {
                if !sid.isEmpty { self.model.jump(to: sid) }   // preview buddies have no session
            } else {
                self.model.tap()
            }
        }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }
        setupPages()

        bar = NSTouchBar()
        bar.delegate = self
        // Flexible space pushes the page buttons to the far right, next to the Control Strip.
        bar.defaultItemIdentifiers = [mainId, .flexibleSpace, navId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
            if m == .waiting { self.setPage(.status) }   // Claude needs you: show that, whatever page is up
        }
        model.onAlert = { [weak self] in self?.showBar(); self?.setPage(.status) }
        model.tick()
        if onlyWithClaude && !ClaudePresence.isRunning() {
            sleep()   // started at login with no Claude around: stay out of sight until one starts
        } else {
            startAnimating()
            showBar()
        }
        watchForClaude()
    }

    // MARK: Only while Claude is running

    /// Show the bar, the Control Strip mascot and the menu bar icon only while the Claude app or
    /// Claude Code (terminal or editor) is running. Otherwise everything is hidden and the animation stops.
    var onlyWithClaude: Bool {
        get { UserDefaults.standard.object(forKey: "onlyWithClaude") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onlyWithClaude") }
    }
    private(set) var asleep = false
    private var goneSince: Double?
    private var presenceTimer: Timer?

    private func watchForClaude() {
        // The Claude app opening or quitting is announced; Claude Code is checked every 2 s.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == CommandCatalog.desktopBundleId { self?.checkForClaude() }
            }
        }
        presenceTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkForClaude() }
        RunLoop.main.add(presenceTimer!, forMode: .common)
    }

    private func checkForClaude() {
        if !onlyWithClaude || ClaudePresence.isRunning() {
            goneSince = nil
            if asleep { wakeUp() }
        } else if !asleep {
            // Wait a moment first, so quitting and restarting Claude doesn't make the bar flicker.
            let now = CACurrentMediaTime()
            if let since = goneSince, now - since >= 3 { sleep() } else if goneSince == nil { goneSince = now }
        }
    }

    private func sleep() {
        asleep = true
        goneSince = nil
        PrivateTouchBar.minimize(bar)
        PrivateTouchBar.setControlStripPresence(trayId, false)
        statusItem.isVisible = false
        timer?.invalidate()
        timer = nil
        setPage(.status)
    }

    private func wakeUp() {
        asleep = false
        PrivateTouchBar.setControlStripPresence(trayId, true)
        statusItem.isVisible = true
        model.tick()
        startAnimating()
        showBar()
    }

    private func startAnimating() {
        guard timer == nil else { return }
        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    @objc private func toggleOnlyWithClaude(_ sender: NSMenuItem) {
        onlyWithClaude.toggle()
        sender.state = onlyWithClaude ? .on : .off
        checkForClaude()
    }

    private func frame() {
        model.tick()
        checkScreenshot()
        switch page {
        case .status: fullView.needsDisplay = true
        case .stats:
            today.refresh(ifOlderThan: 15)
            statsView.needsDisplay = true
        case .commands: break
        }
        trayView.needsDisplay = true
    }

    // MARK: Pages

    private func setupPages() {
        statsView = StatsView(model: model, today: today)
        commandsPage.onPick = { [weak self] cmd in self?.send(cmd) }
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        pageHost.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        pageHost.heightAnchor.constraint(equalToConstant: 30).isActive = true
        fullView.removeConstraints(fullView.constraints)   // sized by the page host instead
        for v in [fullView!, commandsPage, statsView!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                v.topAnchor.constraint(equalTo: pageHost.topAnchor),
                v.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
            ])
        }
        nav = NSSegmentedControl(labels: ["", "/", ""], trackingMode: .selectOne, target: self, action: #selector(navChanged(_:)))
        nav.setImage(Self.menuIcon(), forSegment: 0)
        if let chart = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Stats") {
            nav.setImage(chart, forSegment: 2)
        } else {
            nav.setLabel("Stats", forSegment: 2)
        }
        nav.font = .systemFont(ofSize: 17, weight: .semibold)
        for i in 0..<3 { nav.setWidth((Self.navWidth - 8) / 3, forSegment: i) }
        nav.widthAnchor.constraint(equalToConstant: Self.navWidth).isActive = true
        setPage(.status)
    }

    func setPage(_ p: Page) {
        page = p
        fullView.isHidden = p != .status
        commandsPage.isHidden = p != .commands
        statsView.isHidden = p != .stats
        nav.selectedSegment = p.rawValue
        switch p {
        case .commands: loadCommands()
        case .stats: today.refresh(ifOlderThan: 5)
        case .status: break
        }
    }

    @objc private func navChanged(_ sender: NSSegmentedControl) {
        setPage(Page(rawValue: sender.selectedSegment) ?? .status)
    }

    /// The commands for the session you'd be typing into (its app decides which built-ins apply).
    private func loadCommands() {
        let target = model.commandTarget()
        let desktop = target.app?.bundleIdentifier == CommandCatalog.desktopBundleId
            || (target.meta.count > 2 && target.meta[2] == CommandCatalog.desktopBundleId)
            // No terminal in the VS Code / Cursor extension panel or the Claude app: leave out terminal-only commands.
            || (target.meta.count > 7 && ["claude-vscode", "claude-desktop"].contains(target.meta[7]))
        let project = target.meta.count > 6 ? target.meta[6].split(separator: " ").map(String.init) : []
        commandsPage.setCommands(CommandCatalog.load(desktop: desktop, projectCommands: project))
    }

    /// Types "/name" into the app running Claude (bringing that session forward first), and Return if that's on.
    private func send(_ cmd: SlashCommand) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            commandsPage.toast("Allow Touchbar Claude in Settings → Privacy & Security → Accessibility, then tap again", seconds: 5)
            return
        }
        let target = model.commandTarget()
        guard let sid = target.sid, let app = target.app else {
            model.startSession()
            commandsPage.toast("Opening Terminal with Claude. Tap the command again once it's ready")
            return
        }
        let text = "/" + cmd.name, run = runCommands
        let name = app.localizedName ?? "Claude"
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            model.jump(to: sid)        // its own tab (Terminal, iTerm2) or project window (VS Code)
        }
        // Only type once that app is really in front, so keystrokes never land somewhere else.
        func attempt(_ n: Int) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                DispatchQueue.main.asyncAfter(deadline: .now() + (n == 0 ? 0 : 0.15)) { [weak self] in
                    KeyTyper.type(text, pressReturn: run) {
                        self?.commandsPage.toast(run ? "Ran \(text) in \(name)" : "Typed \(text) in \(name). Press Return to run it")
                    }
                }
            } else if n < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            } else {
                commandsPage.toast("Couldn't bring \(name) to the front. Click it, then tap again")
            }
        }
        attempt(0)
    }

    @objc func showBar() {
        guard !asleep else { return }
        PrivateTouchBar.present(bar, trayId: trayId)
    }

    /// The bar, on the mascot page (for previews and alerts).
    private func showStatus() {
        showBar()
        setPage(.status)
    }
    @objc func hideBar() { PrivateTouchBar.minimize(bar) }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case mainId: item.view = pageHost
        case navId: item.view = nav
        default: return nil
        }
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true   // macOS remembers it hidden from the last time Claude wasn't running
        statusItem.button?.image = Self.menuIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        menu.addItem(keepItem)
        let auto = menu.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        let sounds = menu.addItem(withTitle: "Sounds", action: nil, keyEquivalent: "")
        menu.setSubmenu(soundsMenu(), for: sounds)
        let haptic = menu.addItem(withTitle: "Trackpad tap when Claude needs you", action: #selector(toggleHaptics(_:)), keyEquivalent: "")
        haptic.target = self
        haptic.state = Haptics.enabled ? .on : .off
        let outfits = menu.addItem(withTitle: "Outfits and levels", action: #selector(toggleOutfits(_:)), keyEquivalent: "")
        outfits.target = self
        outfits.state = Progress.outfitsOn ? .on : .off
        let bright = menu.addItem(withTitle: "Brighter display", action: #selector(toggleBright(_:)), keyEquivalent: "")
        bright.target = self
        bright.state = Brightness.on ? .on : .off
        let follow = menu.addItem(withTitle: "Follow the window you're in", action: #selector(toggleFollow(_:)), keyEquivalent: "")
        follow.target = self
        follow.state = StatusModel.followsFocus ? .on : .off
        let run = menu.addItem(withTitle: "Run slash commands right away", action: #selector(toggleRun(_:)), keyEquivalent: "")
        run.target = self
        run.state = runCommands ? .on : .off
        let only = menu.addItem(withTitle: "Only while Claude is running", action: #selector(toggleOnlyWithClaude(_:)), keyEquivalent: "")
        only.target = self
        only.state = onlyWithClaude ? .on : .off
        menu.addItem(.separator())
        stretchItem.action = #selector(cancelStretch)
        stretchItem.target = self
        menu.addItem(stretchItem)
        let previewMenu = NSMenu()
        for (title, m) in [("Idle", Mood.idle), ("Building", .working), ("Needs you", .waiting), ("Done + flag", .done)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
        }
        for (title, w) in [("Tired (context full)", Warning(health: .tired, text: "Context 85% full · try /compact", short: "context 85%")),
                           ("Stressed (limit)", Warning(health: .stressed, text: "5h limit 91% used · resets in 1h 20m", short: "5h limit 91%"))] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(previewWarning(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = w
        }
        previewMenu.addItem(withTitle: "Napping", action: #selector(previewNap), keyEquivalent: "").target = self
        for (title, kind) in [("Stretch break", StatusModel.Moment.stretch), ("Morning yawn", .yawn)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(previewMoment(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = kind == .stretch ? "stretch" : "yawn"
        }
        let offer = previewMenu.addItem(withTitle: "Stretch timer prompt", action: #selector(previewMoment(_:)), keyEquivalent: "")
        offer.target = self
        offer.representedObject = "offer"
        previewMenu.addItem(.separator())
        for (title, key) in [("Reading", "read"), ("Searching", "search"), ("Running a command", "terminal"),
                             ("Thinking", "think"), ("Subagent helper", "subagent"),
                             ("Committed!", "commit"), ("Tests passed!", "tests"), ("Oops", "oops"),
                             ("Several sessions", "buddies")] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(previewReacting(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
        }
        previewMenu.addItem(.separator())
        previewMenu.addItem(withTitle: "Level up", action: #selector(previewLevelUp), keyEquivalent: "").target = self
        previewMenu.addItem(withTitle: "Outfits", action: #selector(previewOutfits), keyEquivalent: "").target = self
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        stretchItem.isHidden = !model.stretchRunning
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
    }

    @objc private func toggleFollow(_ sender: NSMenuItem) {
        StatusModel.followsFocus.toggle()
        sender.state = StatusModel.followsFocus ? .on : .off
    }

    @objc private func toggleRun(_ sender: NSMenuItem) {
        runCommands.toggle()
        sender.state = runCommands ? .on : .off
    }

    @objc private func toggleBright(_ sender: NSMenuItem) {
        Brightness.on.toggle()
        sender.state = Brightness.on ? .on : .off
        model.wake()                    // redraw now, even if the mascot is resting
    }

    @objc private func toggleSound(_ sender: NSMenuItem) {
        SoundFX.enabled.toggle()
        sender.state = SoundFX.enabled ? .on : .off
        SoundFX.done.play()             // a sample, so you know what it sounds like
    }

    /// Sounds ▸ on/off, a pack, and a sound of your own for each moment.
    private func soundsMenu() -> NSMenu {
        let m = NSMenu()
        let on = m.addItem(withTitle: "Sound effects", action: #selector(toggleSound(_:)), keyEquivalent: "")
        on.target = self
        on.state = SoundFX.enabled ? .on : .off
        m.addItem(.separator())
        for pack in SoundFX.Pack.allCases {
            let it = m.addItem(withTitle: "\(pack.title) pack", action: #selector(pickPack(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = pack.rawValue
            it.state = SoundFX.pack == pack ? .on : .off
        }
        m.addItem(.separator())
        for fx in SoundFX.allCases {
            let sub = NSMenu()
            let def = sub.addItem(withTitle: "From the pack", action: #selector(pickSound(_:)), keyEquivalent: "")
            def.target = self
            def.representedObject = [fx.rawValue, ""]
            def.state = fx.override == nil ? .on : .off
            sub.addItem(.separator())
            for name in SoundFX.systemSounds {
                let it = sub.addItem(withTitle: name, action: #selector(pickSound(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = [fx.rawValue, name]
                it.state = fx.override == name ? .on : .off
            }
            let item = m.addItem(withTitle: fx.title, action: nil, keyEquivalent: "")
            m.setSubmenu(sub, for: item)
        }
        return m
    }

    @objc private func pickPack(_ sender: NSMenuItem) {
        guard let pack = SoundFX.Pack(rawValue: sender.representedObject as? String ?? "") else { return }
        SoundFX.pack = pack
        sender.menu?.items.forEach { if $0.action == #selector(pickPack(_:)) { $0.state = $0 === sender ? .on : .off } }
        SoundFX.needsYou.play(force: true)   // a sample
    }

    @objc private func pickSound(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2, let fx = SoundFX(rawValue: pair[0]) else { return }
        fx.override = pair[1].isEmpty ? nil : pair[1]
        sender.menu?.items.forEach { $0.state = $0 === sender ? .on : .off }
        fx.play(force: true)
    }

    @objc private func previewLevelUp() { showStatus(); model.previewLevelUp() }
    @objc private func previewOutfits() { showStatus(); model.previewOutfits() }

    @objc private func toggleHaptics(_ sender: NSMenuItem) {
        Haptics.enabled.toggle()
        sender.state = Haptics.enabled ? .on : .off
        Haptics.nudge()
    }

    @objc private func toggleOutfits(_ sender: NSMenuItem) {
        Progress.outfitsOn.toggle()
        sender.state = Progress.outfitsOn ? .on : .off
        model.wake()
    }

    @objc private func previewReacting(_ sender: NSMenuItem) {
        showStatus()
        switch sender.representedObject as? String {
        case "read": model.previewTool(.read)
        case "search": model.previewTool(.search)
        case "terminal": model.previewTool(.terminal)
        case "think": model.previewTool(.think)
        case "subagent": model.previewTool(.subagent)
        case "commit": model.previewReaction(.commit)
        case "tests": model.previewReaction(.tests)
        case "oops": model.previewReaction(.oops)
        default: model.previewBuddies()
        }
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Mood(rawValue: raw) else { return }
        showStatus()
        model.startPreview(m)
    }

    @objc private func cancelStretch() { model.cancelStretchTimer() }

    @objc private func previewMoment(_ sender: NSMenuItem) {
        showStatus()
        switch sender.representedObject as? String {
        case "offer": model.previewStretchOffer()
        case "yawn": model.previewMoment(.yawn)
        default: model.previewMoment(.stretch)
        }
    }

    @objc private func previewNap() {
        showStatus()
        model.previewNap()
    }

    @objc private func previewWarning(_ sender: NSMenuItem) {
        guard let w = sender.representedObject as? Warning else { return }
        showStatus()
        model.startPreview(.idle, warning: w)
    }

    private static func menuIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            return true
        }
        return img
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

// AgentMenubar — menu bar indicator for running coding-agent sessions.
//
// State lives in ~/.local/state/agent-menubar/sessions/<session-id>.json, written
// atomically (write + rename) by the agent-tmux-notify hook. The rename is what
// makes the directory vnode fire, so the icon reflects a hook write within
// milliseconds without polling. The timer drops entries that have gone stale and,
// the other way round, writes one back for any pane running an agent that has no state
// file at all — see prune and recover.
//
// Build: .local/share/agent-menubar/build.sh

import AppKit
import Carbon.HIToolbox

let appName = "Agent Menubar"
let appVersion = "1.3.0"

// MARK: - Palette

// Wave (dark) colours wash out on a light menu bar or menu, so each one resolves to
// its Lotus (light) counterpart there.
enum Kanagawa {
    static let springGreen = pair(dark: 0x98bb6c, light: 0x6f894e)
    static let roninYellow = pair(dark: 0xff9e3b, light: 0xcc6d00)
    static let carpYellow = pair(dark: 0xe6c384, light: 0x77713f)
    static let crystalBlue = pair(dark: 0x7e9cd8, light: 0x4d699b)
    static let samuraiRed = pair(dark: 0xe82424, light: 0xc84053)

    private static func pair(dark: Int, light: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}

// MARK: - Phase

// Raw values are the `state` strings the hook writes; order of `rank` decides
// which session's colour the menu bar icon takes when several are active.
enum Phase: String, CaseIterable {
    case waiting
    case working
    case bgRunning = "bg-running"
    case doneBg = "done-bg"
    case done
    case idle

    var rank: Int {
        switch self {
        case .waiting: return 0
        case .working: return 1
        case .bgRunning: return 2
        case .doneBg: return 3
        case .done: return 4
        case .idle: return 5
        }
    }

    var symbol: String {
        switch self {
        case .waiting: return "bell.badge.fill"
        case .working: return "arrow.triangle.2.circlepath"
        case .bgRunning: return "hourglass"
        case .doneBg: return "checkmark.circle"
        case .done: return "checkmark.circle.fill"
        case .idle: return "circle.dashed"
        }
    }

    var color: NSColor? {
        switch self {
        case .waiting: return Kanagawa.roninYellow
        case .working: return Kanagawa.crystalBlue
        case .bgRunning: return Kanagawa.carpYellow
        case .doneBg: return Kanagawa.crystalBlue
        case .done: return Kanagawa.springGreen
        case .idle: return nil // template image, follows the menu bar
        }
    }

    var label: String {
        switch self {
        case .waiting: return "needs input"
        case .working: return "working"
        case .bgRunning: return "background task"
        case .doneBg: return "background task done"
        case .done: return "finished"
        case .idle: return "idle"
        }
    }

    // Nothing is going to happen in these on its own, so looking at the pane is
    // all the acknowledgement they need.
    var clearsWhenSeen: Bool { self == .done || self == .doneBg }

    // working and idle follow from something you just did; a toast for them is noise.
    var announces: Bool { self != .working && self != .idle }
}

// The menu bar icon once there is more than one session: a dot per session in a
// fixed 18pt square, so the count and every state stay visible without the item
// getting wider. nil is an idle session, drawn as a hollow ring. Two to four take a
// 2×2 grid with bigger dots; past nine the last cell becomes a plus.
func dotGrid(_ colors: [NSColor?]) -> NSImage {
    let side: CGFloat = 18
    let cols = colors.count <= 4 ? 2 : 3
    let cell = side / CGFloat(cols)
    let dot = cell * (cols == 2 ? 0.72 : 0.78)
    let overflow = colors.count > cols * cols
    let shown = overflow ? Array(colors.prefix(cols * cols - 1)) : colors
    let slots = shown.count + (overflow ? 1 : 0)
    let rows = (slots + cols - 1) / cols
    let top = (side - CGFloat(rows) * cell) / 2

    let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
        func rect(_ i: Int) -> NSRect {
            let x = CGFloat(i % cols) * cell + (cell - dot) / 2
            let y = top + CGFloat(i / cols) * cell + (cell - dot) / 2
            return NSRect(x: x, y: y, width: dot, height: dot)
        }
        for (i, color) in shown.enumerated() {
            if let color {
                color.setFill()
                NSBezierPath(ovalIn: rect(i)).fill()
            } else {
                NSColor.labelColor.withAlphaComponent(0.55).setStroke()
                let ring = NSBezierPath(ovalIn: rect(i).insetBy(dx: 0.6, dy: 0.6))
                ring.lineWidth = 1.2
                ring.stroke()
            }
        }
        if overflow {
            let r = rect(shown.count)
            let plus = NSBezierPath()
            plus.move(to: NSPoint(x: r.minX, y: r.midY))
            plus.line(to: NSPoint(x: r.maxX, y: r.midY))
            plus.move(to: NSPoint(x: r.midX, y: r.minY))
            plus.line(to: NSPoint(x: r.midX, y: r.maxY))
            plus.lineWidth = 1.4
            NSColor.labelColor.setStroke()
            plus.stroke()
        }
        return true
    }
    image.isTemplate = false
    return image
}

// Compact relative age: what turns "needs input" into "needs input, 20 minutes ago".
func shortAge(_ date: Date) -> String {
    let s = max(Int(Date().timeIntervalSince(date)), 0)
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m" }
    if s < 86400 { return "\(s / 3600)h" }
    return "\(s / 86400)d"
}

// The GUI app an agent runs under (Zed, kitty, ...): the first ancestor that is a
// regular app. Walking the tree, rather than having the hook record a bundle id,
// also covers agents whose env does not carry one, such as Zed's ACP children.
func hostApp(of pid: pid_t) -> NSRunningApplication? {
    var pid = pid
    while pid > 1 {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            return app
        }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        pid = info.kp_eproc.e_ppid
    }
    return nil
}

// MARK: - Session

struct Session {
    let file: URL
    let phase: Phase
    let project: String
    let agent: String
    let detail: String
    let tmuxSocket: String
    let tmuxSession: String
    let tmuxWindow: String
    let tmuxPane: String
    let tmuxTty: String
    // A Rex terminal without tmux; set only when the tmux fields are empty.
    let rexBlock: String
    let agentPid: pid_t
    let subagents: Int
    let isRecovered: Bool
    let updatedAt: Date

    init?(file: URL) {
        guard let data = try? Data(contentsOf: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }

        func str(_ key: String) -> String { (obj[key] as? String) ?? "" }

        self.file = file
        phase = Phase(rawValue: str("state")) ?? .idle
        project = str("project").isEmpty ? "unknown" : str("project")
        // Files written before the field existed are Claude Code's.
        agent = str("agent").isEmpty ? "claude" : str("agent")
        detail = str("detail")
        tmuxSocket = str("tmux_socket")
        tmuxSession = str("tmux_session")
        tmuxWindow = str("tmux_window")
        tmuxPane = str("tmux_pane")
        tmuxTty = str("tmux_tty")
        rexBlock = str("rex_block")
        agentPid = (obj["agent_pid"] as? NSNumber)?.int32Value ?? 0
        subagents = (obj["subagents"] as? NSNumber)?.intValue ?? 0
        isRecovered = (obj["recovered"] as? Bool) ?? false
        updatedAt = Date(timeIntervalSince1970: (obj["updated_at"] as? Double) ?? 0)
    }

    // "Home:2", "Rex" for a Rex terminal, empty elsewhere.
    var context: String {
        guard !tmuxSession.isEmpty else { return rexBlock.isEmpty ? "" : "Rex" }
        return tmuxWindow.isEmpty ? tmuxSession : "\(tmuxSession):\(tmuxWindow)"
    }

    var isJumpable: Bool { (!tmuxSocket.isEmpty && !tmuxSession.isEmpty) || !rexBlock.isEmpty }

    var subagentLabel: String {
        switch subagents {
        case 0: return ""
        case 1: return " · 1 subagent"
        default: return " · \(subagents) subagents"
        }
    }

    // ps reports ttys008, the tmux format reports /dev/ttys008.
    var ttyName: String {
        tmuxTty.hasPrefix("/dev/") ? String(tmuxTty.dropFirst(5)) : tmuxTty
    }
}

// MARK: - Toast

// Takes the whole toast as one click target. acceptsFirstMouse because the panel is
// never key: without it the first click would only be spent focusing the window.
private final class ClickView: NSView {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseUp(with event: NSEvent) { onClick?() }

    // activeAlways: the panel is never key, so the default tracking would never fire.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

// A transient HUD under the status item. Non-activating, so it never takes focus
// from whatever you are typing into; clicking it jumps to the session.
final class Toast {
    private let panel: NSPanel
    private let accent = NSView()
    private let icon = NSImageView()
    private let text = NSTextField(labelWithString: "")
    private var hide: DispatchWorkItem?
    private var session: Session?
    private let onClick: (Session) -> Void

    init(onClick: @escaping (Session) -> Void) {
        self.onClick = onClick
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        let background = ClickView()
        let glass = NSGlassEffectView()
        glass.cornerRadius = 14
        glass.translatesAutoresizingMaskIntoConstraints = false

        // Each line truncates instead of wrapping; the cap is what stops a long
        // command from stretching the toast across the screen.
        text.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true

        accent.wantsLayer = true
        accent.layer?.cornerRadius = 1.5

        let stack = NSStackView(views: [accent, icon, text])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.setCustomSpacing(10, after: accent)
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false

        glass.contentView = stack
        background.addSubview(glass)
        NSLayoutConstraint.activate([
            accent.widthAnchor.constraint(equalToConstant: 3),
            accent.heightAnchor.constraint(equalTo: text.heightAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            glass.topAnchor.constraint(equalTo: background.topAnchor),
            glass.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        panel.contentView = background
        background.onClick = { [weak self] in
            guard let self, let session = self.session else { return }
            self.hide?.cancel()
            self.panel.orderOut(nil)
            self.onClick(session)
        }
        background.onHover = { [weak self] inside in
            guard let self else { return }
            if inside {
                self.hide?.cancel()
                // Snaps back a fade already under way; the fade's completion then sees
                // a non-zero alpha and leaves the panel up.
                NSAnimationContext.runAnimationGroup { $0.duration = 0; self.panel.animator().alphaValue = 1 }
            } else {
                self.scheduleHide(after: 1.5)
            }
        }
    }

    func show(_ session: Session, tint: NSColor?, under button: NSStatusBarButton?) {
        guard let anchor = button?.window?.frame,
              let screen = button?.window?.screen ?? NSScreen.main
        else { return }
        self.session = session

        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        var image = NSImage(systemSymbolName: session.phase.symbol, accessibilityDescription: nil)
        if let tint {
            image = image?.withSymbolConfiguration(
                config.applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            )
        } else {
            image = image?.withSymbolConfiguration(config)
        }
        icon.image = image
        // A layer colour does not follow the appearance on its own.
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            accent.layer?.backgroundColor = (tint ?? NSColor.secondaryLabelColor).cgColor
        }

        let oneLine = NSMutableParagraphStyle()
        oneLine.lineBreakMode = .byTruncatingTail
        let title = NSMutableAttributedString(
            string: session.project,
            attributes: [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]
        )
        title.append(NSAttributedString(
            string: "  \(session.agent) · \(session.phase.label)\(session.subagentLabel)",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: tint ?? NSColor.secondaryLabelColor]
        ))
        let detail = session.detail.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        if !detail.isEmpty {
            title.append(NSAttributedString(
                string: "\n\(detail)",
                attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
            ))
        }
        title.addAttribute(.paragraphStyle, value: oneLine, range: NSRange(location: 0, length: title.length))
        text.attributedStringValue = title

        let size = panel.contentView?.fittingSize ?? .zero
        let bounds = screen.visibleFrame
        let x = min(max(anchor.midX - size.width / 2, bounds.minX + 8), bounds.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: anchor.minY - size.height - 6, width: size.width, height: size.height), display: true)

        panel.alphaValue = 1
        panel.orderFrontRegardless()
        // A question goes unanswered until you look; a finish only reports.
        scheduleHide(after: session.phase == .waiting ? 8 : 3)
    }

    private func scheduleHide(after delay: TimeInterval) {
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let panel = self?.panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; panel.animator().alphaValue = 0 }) {
                if panel.alphaValue == 0 { panel.orderOut(nil) }
            }
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

// MARK: - Global hotkey

// ⌃⇧A opens the menu wherever you are — the mouse-free twin of clicking the icon,
// and the only surface that reaches an idle or working session from outside tmux.
// Not in the ⌃⌥ block: Raycast's event tap sees those keys first, and a Raycast
// command there dismisses this menu the instant it opens. ⌃⇧ is Scoot's block and it
// only takes J/K/L.
// Carbon's hotkey API is used because it needs no Accessibility grant, unlike an
// NSEvent global monitor.
let hotKeyCode = UInt32(kVK_ANSI_A)
let hotKeyModifiers = UInt32(controlKey | shiftKey)

// MARK: - Controller

final class Controller: NSObject, NSMenuDelegate {
    private let stateDir: URL
    private let jumpTool: URL
    private let rexFrontTool = NSHomeDirectory() + "/.config/bin/rex-front"
    private let tmuxBin: String?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()

    private var sessions: [Session] = []
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var hotKey: EventHotKeyRef?
    private var menuOpenedAt = Date()
    private lazy var toast = Toast { [weak self] session in self?.reveal(session) }
    // Keyed by state file name; nil until the first reload so startup is silent.
    private var lastPhase: [String: Phase]?
    // Sockets whose list-panes last failed: with no tmux running that is every tick, so
    // only the change is worth a log line. Touched only on pruneQueue.
    private var unreachable = Set<String>()
    // prune shells out to tmux, ps and rex-front; on the main thread the hotkey
    // waited behind them, so it runs here, one pass at a time.
    private let pruneQueue = DispatchQueue(label: "agent-menubar.prune")
    private var pruning = false
    // A request that lands mid-pass may carry news the pass already missed.
    private var pruneAgain = false
    private let rexBin = NSHomeDirectory() + "/.local/bin/rex"
    private var pendingRexPrune: DispatchWorkItem?

    // Fallback only, for entries whose tmux server cannot be reached at all.
    private let maxAge: TimeInterval = 24 * 3600
    // A state file written milliseconds ago must not be judged before its own
    // agent process shows up in the process list.
    private let agentGrace: TimeInterval = 15
    // Waiting longer than this is no longer news: the icon turns red so a forgotten
    // prompt reads differently from one that just arrived.
    private let urgentAfter: TimeInterval = 300
    private let pruneInterval: TimeInterval = 15

    init(stateDir: URL) {
        self.stateDir = stateDir
        jumpTool = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/agent-jump")
        tmuxBin = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        super.init()

        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.imagePosition = .imageLeading
        item.button?.wantsLayer = true

        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        reload()
        prune()
        startWatching()
        watchRex()
        registerHotKey()

        // Switching to the terminal is the moment a finished session gets seen; without
        // this it would linger until the next tick.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.displayed.contains(where: { $0.phase.clearsWhenSeen }) else { return }
            self.prune()
        }

        // reload first: prune walks the sessions list, so pruning ahead of it would
        // always be judging the previous tick's snapshot.
        Timer.scheduledTimer(withTimeInterval: pruneInterval, repeats: true) { [weak self] _ in
            self?.reload()
            self?.prune()
        }
    }

    // MARK: State

    private func startWatching() {
        let fd = open(stateDir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename],
            queue: .main
        )
        src.setEventHandler { [weak self] in self?.scheduleReload() }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    // Several sessions writing at once produce a burst of vnode events; coalesce.
    private func scheduleReload() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    // A tab or session switch in Rex is when a finished Rex session gets seen; the
    // server reports it as it happens, where the timer would wait up to a full tick.
    private func watchRex() {
        guard FileManager.default.isExecutableFile(atPath: rexBin) else { return }
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: rexBin)
        proc.arguments = ["--autostart=false", "events", "--all", "--json"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        var buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            buffer.append(chunk)
            var switched = false
            while let newline = buffer.firstIndex(of: 0x0A) {
                // Substring checks, not JSON: every rex call anywhere is a client_joined
                // and client_left pair on this stream.
                let line = String(decoding: buffer[..<newline], as: UTF8.self)
                buffer.removeSubrange(...newline)
                if line.contains("\"active_window_changed\"") || line.contains("\"size_changed\"") {
                    switched = true
                }
            }
            if switched { DispatchQueue.main.async { self?.rexViewChanged() } }
        }
        // The stream ends when the server goes away, as it does on every Rex update.
        proc.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.watchRex() }
        }
        do { try proc.run() } catch { log("rex events failed to start: \(error)") }
    }

    // One switch arrives as several events; the debounce also lets the app finish
    // showing the new block before rex-front asks which one it is.
    private func rexViewChanged() {
        guard sessions.contains(where: { !$0.rexBlock.isEmpty && $0.phase.clearsWhenSeen }) else { return }
        pendingRexPrune?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.prune() }
        pendingRexPrune = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: stateDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        sessions = files
            .filter { $0.pathExtension == "json" }
            .compactMap(Session.init(file:))
            .sorted {
                $0.phase.rank != $1.phase.rank
                    ? $0.phase.rank < $1.phase.rank
                    : $0.updatedAt > $1.updatedAt
            }

        let previous = lastPhase
        lastPhase = Dictionary(sessions.map { ($0.file.lastPathComponent, $0.phase) }) { a, _ in a }
        // Recovered entries are this app's own reconstruction, not news. sessions is
        // rank-sorted, so a burst shows the change that matters most.
        if let previous, let changed = displayed.first(where: {
            !$0.isRecovered && $0.phase.announces && previous[$0.file.lastPathComponent] != $0.phase
        }) {
            toast.show(changed, tint: tint(changed), under: item.button)
        }

        updateIcon()
    }

    // What tmux still knows about one pane. @agent_state / @agent_last are the
    // hook's other output and they outlive a missing state file, which is what makes
    // recovery possible.
    private struct PaneInfo {
        let id: String
        let tty: String
        let visible: Bool
        let session: String
        let window: String
        let path: String
        let glyph: String
        let last: String

        // ps reports ttys008, tmux reports /dev/ttys008.
        var ttyName: String { tty.hasPrefix("/dev/") ? String(tty.dropFirst(5)) : tty }
    }

    // The hook's state glyph, read back the other way. Keep in sync with
    // set_window_state in agent-tmux-notify.
    private static let phaseByGlyph: [String: Phase] = [
        "󰓦": .working,
        "󰛐": .waiting,
        "󱎫": .bgRunning,
        "": .doneBg,
        "": .done
    ]

    // One query per server per tick, answering liveness, visibility and everything
    // recovery needs. The separator is "|" and not a tab: with no UTF-8 locale in the
    // environment tmux rewrites a tab in format output to "_", which silently broke
    // every split and made every pane look gone. Only the last field can contain the
    // separator, so maxSplits keeps it whole.
    private func paneInfo(socket: String?) -> (socket: String, panes: [PaneInfo])? {
        guard let tmux = tmuxBin else { return nil }

        var args = socket.map { ["-S", $0] } ?? []
        args += ["list-panes", "-a", "-F", [
            "#{socket_path}", "#{pane_id}", "#{pane_tty}",
            "#{pane_active}#{window_active}#{?#{session_attached},1,0}",
            "#{session_name}", "#{window_index}", "#{pane_current_path}",
            "#{@agent_state}", "#{@agent_last}",
        ].joined(separator: "|")]

        let name = socket ?? "the default socket"
        guard let out = capture(tmux, args) else {
            if unreachable.insert(name).inserted { log("list-panes failed on \(name)") }
            return nil
        }
        if unreachable.remove(name) != nil { log("list-panes works again on \(name)") }

        var socketPath = socket ?? ""
        var panes: [PaneInfo] = []
        for line in out.split(separator: "\n") {
            let f = line.split(separator: "|", maxSplits: 8, omittingEmptySubsequences: false)
            guard f.count >= 8 else { continue }
            socketPath = String(f[0])
            panes.append(PaneInfo(
                id: String(f[1]),
                tty: String(f[2]),
                visible: f[3] == "111",
                session: String(f[4]),
                window: String(f[5]),
                path: String(f[6]),
                glyph: String(f[7]),
                last: f.count > 8 ? String(f[8]) : ""
            ))
        }

        // A live server always has panes, so an empty parse means the answer was
        // unparsable — treat that as "cannot tell" rather than "everything is gone".
        guard !panes.isEmpty else {
            log("list-panes parsed no panes from \(out.count) bytes")
            return nil
        }
        return (socketPath, panes)
    }

    // Process names that count as a coding agent. `ps` reports opencode as
    // `opencode` even though tmux calls the pane command `opencode.exe` (a Bun
    // single-file build); the ps name is what has to match here.
    private static let agentComms = ["claude", "opencode", "kilo"]

    // tty → the agent running on it. tmux reports the pane's foreground command as the
    // shell even while the agent is running, so the tty is the only cheap link
    // between a state file and the process that wrote it. The name rides along so a
    // recovered entry can say which agent it belongs to. nil when ps fails.
    private func agentTtys() -> [String: String]? {
        guard let out = capture("/bin/ps", ["-ax", "-o", "tty=,comm="]) else { return nil }
        var ttys: [String: String] = [:]
        for line in out.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 2, fields[0] != "??" else { continue }
            let comm = fields[1]
            if let agent = Self.agentComms.first(where: { comm.hasSuffix($0) }) {
                ttys[String(fields[0])] = agent
            }
        }
        return ttys
    }

    // Ways an entry stops being worth showing:
    //   the pane is gone                          → the session went with it
    //   the agent is gone but the pane lives      → a crash or ctrl-C fires no SessionEnd
    //   finished and the pane is on screen        → you have seen it; a green icon that
    //   in the frontmost app                        never clears is the pile-up this app exists to avoid
    //   a placeholder the real session has replaced
    // An unreachable tmux server falls back to age, so a tmux restart mid-session does
    // not wipe the list.
    private func prune() {
        guard !pruning else {
            pruneAgain = true
            return
        }
        pruning = true
        let snapshot = sessions
        let front = NSWorkspace.shared.frontmostApplication
        let frontPid = front?.processIdentifier
        let rexInFront = front?.bundleIdentifier == "com.superlogical.rex"
        pruneQueue.async { [weak self] in
            guard let self else { return }
            let removed = self.prune(snapshot, front: frontPid, rexInFront: rexInFront)
            DispatchQueue.main.async {
                self.pruning = false
                if removed { self.reload() }
                if self.pruneAgain {
                    self.pruneAgain = false
                    self.prune()
                }
            }
        }
    }

    private func prune(_ sessions: [Session], front: pid_t?, rexInFront: Bool) -> Bool {
        var probes: [String: (socket: String, panes: [PaneInfo])?] = [:]
        func probe(_ socket: String?) -> (socket: String, panes: [PaneInfo])? {
            let key = socket ?? ""
            if let cached = probes[key] { return cached }
            let fresh = paneInfo(socket: socket)
            probes[key] = fresh
            return fresh
        }

        // An attached session counts as seen only while the app showing it is in front:
        // tmux calls a pane active even when kitty sits behind Slack.
        var frontSessions: [String: Set<String>] = [:]
        func shownInFront(_ socket: String) -> Set<String> {
            if let cached = frontSessions[socket] { return cached }
            var shown = Set<String>()
            if let front, let tmux = tmuxBin,
               let out = capture(tmux, ["-S", socket, "list-clients", "-F", "#{client_pid}|#{client_session}"]) {
                for line in out.split(separator: "\n") {
                    let f = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                    guard f.count == 2, let pid = pid_t(f[0]) else { continue }
                    if hostApp(of: pid)?.processIdentifier == front { shown.insert(String(f[1])) }
                }
            }
            frontSessions[socket] = shown
            return shown
        }

        // The block the Rex app shows, asked once per tick and only while Rex is in front:
        // rex-front costs about half a second.
        var rexFront: String??
        func rexFrontBlock() -> String? {
            if let cached = rexFront { return cached }
            var block: String?
            if rexInFront,
               let out = capture(rexFrontTool, []),
               let obj = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] {
                block = obj["block_id"] as? String
            }
            rexFront = .some(block)
            return block
        }

        let ttys = agentTtys()
        let realPanes = Set(sessions.filter { !$0.isRecovered }.map(\.tmuxPane))
        var removed = false
        var kept: [Session] = []
        let now = Date()

        for session in sessions {
            var reason: String?

            if !session.tmuxPane.isEmpty, !session.tmuxSocket.isEmpty {
                if let found = probe(session.tmuxSocket) {
                    if let pane = found.panes.first(where: { $0.id == session.tmuxPane }) {
                        // Headless runs (`claude -p`, `kilo debug`) inherit the launching pane,
                        // which outlives them; only the pid says they are gone.
                        if session.agentPid > 0,
                           now.timeIntervalSince(session.updatedAt) > agentGrace,
                           kill(session.agentPid, 0) != 0, errno == ESRCH {
                            reason = "agent pid \(session.agentPid) gone"
                        } else if session.phase.clearsWhenSeen, pane.visible,
                           shownInFront(session.tmuxSocket).contains(pane.session) {
                            reason = "seen in \(pane.id)"
                            acknowledge(session)
                        }
                    } else {
                        reason = "pane \(session.tmuxPane) gone"
                    }
                } else if now.timeIntervalSince(session.updatedAt) > maxAge {
                    reason = "tmux server unreachable, aged out"
                }
            } else if !session.rexBlock.isEmpty, session.phase.clearsWhenSeen,
                      rexFrontBlock() == session.rexBlock {
                reason = "seen in Rex"
            } else if session.agentPid > 0,
                      now.timeIntervalSince(session.updatedAt) > agentGrace,
                      kill(session.agentPid, 0) != 0, errno == ESRCH {
                reason = "agent pid \(session.agentPid) gone"
            } else if now.timeIntervalSince(session.updatedAt) > maxAge {
                reason = "no tmux coordinates, aged out"
            }

            if reason == nil, session.isRecovered, realPanes.contains(session.tmuxPane) {
                reason = "superseded by the session's own state file"
            }

            if reason == nil, let ttys, !session.tmuxTty.isEmpty,
               now.timeIntervalSince(session.updatedAt) > agentGrace,
               ttys[session.ttyName] == nil {
                reason = "no agent on \(session.ttyName)"
            }

            if let reason {
                try? FileManager.default.removeItem(at: session.file)
                log("dropped \(session.project) [\(session.phase.rawValue)]: \(reason)")
                removed = true
            } else {
                kept.append(session)
            }
        }

        if let ttys, let found = probe(nil) {
            recover(from: found, ttys: ttys, claimed: Set(kept.map(\.tmuxPane)))
        }
        return removed
    }

    // Clearing a finished entry is an acknowledgement, and it has to outlive this
    // process: without a durable record, recovery below would resurrect the entry on
    // the next tick straight from the window glyph. Unsetting @agent_state is that
    // record — it also drops the glyph from the window name wherever tmux renders the
    // name itself. @agent_last is left alone: recovery still wants the message.
    private func acknowledge(_ session: Session) {
        guard let tmux = tmuxBin, !session.tmuxSocket.isEmpty, !session.tmuxPane.isEmpty
        else { return }
        let server = ["-S", session.tmuxSocket]

        // Read the name before clearing. With automatic-rename off — which is how a
        // window whose title the agent owns arrives — the format that renders
        // @agent_state never runs, so the glyph is baked into the name and unsetting
        // the option alone would leave it sitting there until the next hook event.
        let info = capture(tmux, server + [
            "display-message", "-p", "-t", session.tmuxPane, "#{automatic-rename}|#{window_name}",
        ])

        _ = capture(tmux, server + [
            "set-option", "-uw", "-t", session.tmuxPane, "@agent_state",
        ])

        guard let info else { return }
        let parts = info.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "0" else { return }

        // Idempotent, and only the five state glyphs: a window can also carry a
        // permanent icon of its own, which is not a state and must survive.
        var name = String(parts[1])
        var changed = false
        while let first = name.first, Self.phaseByGlyph.keys.contains(String(first)) {
            name.removeFirst()
            while name.first == " " { name.removeFirst() }
            changed = true
        }

        guard changed else { return }
        _ = capture(tmux, server + ["rename-window", "-t", session.tmuxPane, name])
        log("cleared state glyph from \(session.tmuxSession):\(session.tmuxWindow)")
    }

    // An agent that was already waiting when its state file went missing would never
    // announce itself again: the next hook event is exactly the thing that is not
    // coming. So a pane running an agent with no state file gets one written from what
    // tmux still knows. The hook stays the primary writer; this only fills gaps.
    //
    private func recover(
        from probe: (socket: String, panes: [PaneInfo]), ttys: [String: String], claimed: Set<String>
    ) {

        for pane in probe.panes
        where ttys[pane.ttyName] != nil && !claimed.contains(pane.id) {
            // No glyph means either nothing has happened yet or the entry was
            // acknowledged; either way idle is the honest answer.
            let phase = Self.phaseByGlyph[pane.glyph] ?? .idle

            let payload: [String: Any] = [
                "session_id": "recovered-\(pane.ttyName)",
                "state": phase.rawValue,
                "project": (pane.path as NSString).lastPathComponent,
                "agent": ttys[pane.ttyName] ?? "",
                "cwd": pane.path,
                "detail": pane.last,
                "tmux_socket": probe.socket,
                "tmux_session": pane.session,
                "tmux_window": pane.window,
                "tmux_pane": pane.id,
                "tmux_tty": pane.tty,
                "recovered": true,
                "updated_at": Date().timeIntervalSince1970.rounded(),
            ]
            // Without .withoutEscapingSlashes every path lands as \\/private\\/tmp, which the
            // bash reader would hand to tmux -S verbatim.
            guard let data = try? JSONSerialization.data(
                withJSONObject: payload, options: [.withoutEscapingSlashes]
            ) else { continue }

            let target = stateDir.appendingPathComponent("recovered-\(pane.ttyName).json")
            let tmp = target.appendingPathExtension("tmp")
            guard (try? data.write(to: tmp)) != nil else { continue }
            try? FileManager.default.removeItem(at: target)
            guard (try? FileManager.default.moveItem(at: tmp, to: target)) != nil else {
                try? FileManager.default.removeItem(at: tmp)
                continue
            }
            log("recovered \(pane.session):\(pane.window) [\(phase.rawValue)] from tmux")
        }
    }

    // launchd captures stderr to the path in the plist; a background app that drops
    // and re-adds entries on its own needs to be able to say why.
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    func log(_ message: String) {
        FileHandle.standardError.write(Data("\(Self.stamp.string(from: Date())) agent-menubar: \(message)\n".utf8))
    }

    private func capture(_ path: String, _ args: [String]) -> String? {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Icon

    // A placeholder is hidden the moment the real session writes its own file. It stays
    // in `sessions` so prune still sees it and deletes the leftover file — dropping it
    // here instead would leave the file behind forever, and agent-next.sh reads the
    // files directly, so prefix + j would keep landing on a session that is no longer
    // waiting.
    private var displayed: [Session] {
        let real = Set(sessions.filter { !$0.isRecovered }.map(\.tmuxPane))
        return sessions.filter { !($0.isRecovered && real.contains($0.tmuxPane)) }
    }

    private var active: [Session] { displayed.filter { $0.phase != .idle } }

    // A prompt that has gone unanswered for a while gets its own colour; everything
    // else keeps the colour of its phase.
    private func tint(_ session: Session) -> NSColor? {
        isUrgent(session) ? Kanagawa.samuraiRed : session.phase.color
    }

    private func isUrgent(_ session: Session) -> Bool {
        session.phase == .waiting && Date().timeIntervalSince(session.updatedAt) > urgentAfter
    }

    private func updateIcon() {
        let rows = displayed
        let top = active.first

        if rows.count > 1 {
            // Forgotten prompts first, so the top-left dot is always the one to answer.
            let ordered = rows.filter(isUrgent) + rows.filter { !isUrgent($0) }
            let image = dotGrid(ordered.map(tint))
            image.accessibilityDescription = "\(rows.count) agent sessions"
            item.button?.image = image
        } else {
            let phase = top?.phase ?? .idle
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            var image = NSImage(systemSymbolName: phase.symbol, accessibilityDescription: phase.label)
                ?? NSImage(systemSymbolName: "circle.fill", accessibilityDescription: phase.label)

            if let color = top.flatMap(tint) ?? phase.color {
                image = image?.withSymbolConfiguration(
                    config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
                )
                image?.isTemplate = false
            } else {
                image = image?.withSymbolConfiguration(config)
                image?.isTemplate = true
            }
            item.button?.image = image
        }
        // Dimmed rather than hidden: ⌃⇧A opens the menu by clicking this button.
        item.button?.appearsDisabled = top == nil

        // Only a prompt forgotten past urgentAfter moves; anything fresher stays still.
        let urgent = rows.contains(where: isUrgent)
        if let layer = item.button?.layer {
            if urgent, layer.animation(forKey: "pulse") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1
                pulse.toValue = 0.35
                pulse.duration = 0.9
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(pulse, forKey: "pulse")
            } else if !urgent {
                layer.removeAnimation(forKey: "pulse")
            }
        }

        item.button?.toolTip = rows.isEmpty
            ? "Coding agents — no sessions"
            : rows
                .map { "\($0.project) · \($0.agent) — \($0.phase.label), \(shortAge($0.updatedAt))" }
                .joined(separator: "\n")
    }

    // MARK: Hotkey

    private func registerHotKey() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        // A C callback captures nothing, so the controller travels as userData.
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue()
            // Opening the menu starts a nested tracking loop; let the Carbon handler
            // return first instead of blocking inside it.
            DispatchQueue.main.async { controller.log("hotkey"); controller.openMenu() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)

        let id = EventHotKeyID(signature: OSType(0x41_47_4e_54), id: 1) // 'AGNT'
        let status = RegisterEventHotKey(
            hotKeyCode, hotKeyModifiers, id, GetApplicationEventTarget(), 0, &hotKey
        )
        // A key another app already holds fails silently otherwise: the shortcut is
        // simply dead, with nothing anywhere saying why.
        if status != noErr { log("hotkey unavailable (status \(status))") }
    }

    // performClick, not menu.popUp: a status item menu opened through its own button
    // takes keyboard control without the app having to activate, so escaping the menu
    // leaves focus where it was.
    private func openMenu() {
        item.button?.performClick(nil)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        log("menu open")
        menuOpenedAt = Date()
        reload()
        menu.removeAllItems()

        let rows = displayed
        let summary = Phase.allCases.compactMap { phase -> String? in
            let n = rows.filter { $0.phase == phase }.count
            return n == 0 ? nil : "\(n) \(phase.label)"
        }
        let header = NSMenuItem.sectionHeader(title: summary.isEmpty ? "Agents" : summary.joined(separator: " · "))
        header.toolTip = "\(appName) \(appVersion)"
        menu.addItem(header)

        if rows.isEmpty {
            let empty = NSMenuItem(title: "No agent sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let items = rows.enumerated().map { row(for: $1, index: $0) }
            alignAges(items)
            items.forEach(menu.addItem)
        }

        menu.addItem(.separator())

        if rows.contains(where: { $0.phase.clearsWhenSeen }) {
            let clear = NSMenuItem(title: "Clear finished", action: #selector(clearFinished), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }

        let refresh = NSMenuItem(title: "Refresh", action: #selector(refresh), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)

        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    func menuDidClose(_ menu: NSMenu) {
        log("menu closed after \(Int(Date().timeIntervalSince(menuOpenedAt) * 1000))ms")
    }

    private func row(for session: Session, index: Int) -> NSMenuItem {
        let row = NSMenuItem(title: session.project, action: nil, keyEquivalent: "")
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let accent = tint(session)
        let host = session.isJumpable ? nil : hostApp(of: session.agentPid)
        var icon = NSImage(systemSymbolName: session.phase.symbol, accessibilityDescription: nil)
        if let color = accent {
            icon = icon?.withSymbolConfiguration(
                config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            )
            icon?.isTemplate = false
        } else {
            icon = icon?.withSymbolConfiguration(config)
            icon?.isTemplate = true
        }
        row.image = icon

        let title = NSMutableAttributedString(
            string: session.project,
            attributes: [
                .font: NSFont.menuFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor,
            ]
        )
        var context = "\(session.agent) · "
        if !session.context.isEmpty { context += "\(session.context) · " }
        if let name = host?.localizedName { context += "\(name) · " }
        context += session.phase.label + session.subagentLabel
        title.append(NSAttributedString(
            string: "  \(context)",
            attributes: [
                .font: NSFont.menuFont(ofSize: 11),
                .foregroundColor: accent ?? NSColor.secondaryLabelColor,
            ]
        ))
        if !session.isRecovered {
            title.append(NSAttributedString(
                string: "\t\(shortAge(session.updatedAt))",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            ))
        }
        if !session.detail.isEmpty {
            title.append(NSAttributedString(
                string: "\n\(session.detail)",
                attributes: [
                    .font: NSFont.menuFont(ofSize: 11),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            ))
        }
        row.attributedTitle = title

        if session.isJumpable || host != nil {
            row.action = session.isJumpable ? #selector(jump(_:)) : #selector(activateHost(_:))
            row.target = self
            row.representedObject = session.isJumpable ? session : host
            row.isEnabled = true
            // Numbered by position, so ⌃⇧A then a digit is the whole jump. The digits
            // stay aligned with what is on screen: a row nobody can jump to burns its
            // own number rather than shifting the ones below it.
            if index < 9 {
                row.keyEquivalent = String(index + 1)
                row.keyEquivalentModifierMask = []
            }
        } else {
            row.isEnabled = false
        }
        return row
    }

    // One right-aligned tab stop shared by every row, just past its widest line, puts
    // each age in the same column at the menu's right edge.
    private func alignAges(_ items: [NSMenuItem]) {
        let gap: CGFloat = 24
        var stop: CGFloat = 0
        for item in items {
            guard let title = item.attributedTitle else { continue }
            let text = title.string as NSString
            text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { _, range, _, _ in
                let tab = text.range(of: "\t", range: range)
                let width: CGFloat
                if tab.location == NSNotFound {
                    width = title.attributedSubstring(from: range).size().width
                } else {
                    let head = NSRange(location: range.location, length: tab.location - range.location)
                    let age = NSRange(location: tab.location + 1, length: NSMaxRange(range) - tab.location - 1)
                    width = title.attributedSubstring(from: head).size().width + gap
                        + title.attributedSubstring(from: age).size().width
                }
                stop = max(stop, width)
            }
        }
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: stop)]
        for item in items {
            guard let title = item.attributedTitle?.mutableCopy() as? NSMutableAttributedString else { continue }
            title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
            item.attributedTitle = title
        }
    }

    // The toast's click: whatever the session's menu row would have done.
    private func reveal(_ session: Session) {
        if session.isJumpable {
            jump(to: session)
        } else if let host = hostApp(of: session.agentPid) {
            activate(host)
        }
    }

    @objc private func jump(_ sender: NSMenuItem) {
        guard let session = sender.representedObject as? Session else { return }
        jump(to: session)
    }

    private func jump(to session: Session) {
        guard FileManager.default.isExecutableFile(atPath: jumpTool.path) else { return }
        // Not waited on: raising the terminal takes a moment and this runs on the main thread.
        let proc = Process()
        proc.executableURL = jumpTool
        proc.arguments = session.rexBlock.isEmpty
            ? [session.tmuxSocket, session.tmuxSession, session.tmuxWindow, session.tmuxPane]
            : ["--rex", session.rexBlock]
        proc.standardOutput = FileHandle.nullDevice
        log("jump argv=\(proc.arguments ?? [])")
        proc.terminationHandler = { [weak self] p in self?.log("jump exit=\(p.terminationStatus)") }
        do { try proc.run() } catch { log("jump spawn failed: \(error)") }
    }

    // openApplication rather than NSRunningApplication.activate: since macOS 14 an
    // accessory app asking another app to activate itself is routinely ignored.
    @objc private func activateHost(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        activate(app)
    }

    private func activate(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else { return }
        log("activate \(app.bundleIdentifier ?? url.path)")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    @objc private func clearFinished() {
        for session in displayed where session.phase.clearsWhenSeen {
            acknowledge(session)
            try? FileManager.default.removeItem(at: session.file)
        }
        reload()
    }

    @objc private func refresh() {
        reload()
        prune()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

// MARK: - Entry point

let home = URL(fileURLWithPath: NSHomeDirectory())
let root = home.appendingPathComponent(".local/state/agent-menubar")
try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

// Same override the hook honours. A test instance points at its own directory, so it
// also skips the single-instance lock — a second menu bar item is the point there.
let override = ProcessInfo.processInfo.environment["AGENT_MENUBAR_STATE_DIR"]
if override == nil {
    // One menu bar item per user, even if launchd and a manual run race.
    let lock = open(root.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o644)
    if lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0 { exit(0) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller(
    stateDir: override.map { URL(fileURLWithPath: $0) }
        ?? root.appendingPathComponent("sessions")
)
app.run()

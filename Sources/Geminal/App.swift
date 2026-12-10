import AppKit
import SwiftTerm

/// Settings. Test runs (GEMINAL_SNAPSHOT) use their own store so they never touch the user's choices.
let testMode = ProcessInfo.processInfo.environment["GEMINAL_SNAPSHOT"] != nil || ProcessInfo.processInfo.environment["GEMINAL_DEMO"] != nil
let prefs: UserDefaults = testMode ? UserDefaults(suiteName: "local.geminal.test")! : .standard

extension NSPasteboard.PasteboardType {
    /// A terminal being dragged between the sidebar and the grid.
    static let gridPane = NSPasteboard.PasteboardType("local.geminal.pane")
}

func iconButton(_ symbol: String, _ tip: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!
    let b = NSButton(image: image, target: target, action: action)
    b.isBordered = false
    b.toolTip = tip
    return b
}

/// Starts dragging a terminal, shown as a small pill with its title.
func beginPaneDrag(from view: NSView & NSDraggingSource, event: NSEvent, pane: Pane) {
    let item = NSPasteboardItem()
    item.setString(pane.id, forType: .gridPane)
    let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    let text = pane.titleText as NSString
    let size = NSSize(width: min(220, text.size(withAttributes: [.font: font]).width + 24), height: 24)
    let theme = pane.theme
    let image = NSImage(size: size, flipped: false) { r in
        theme.accent.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
        text.draw(in: r.insetBy(dx: 12, dy: 4), withAttributes: [.font: font, .foregroundColor: NSColor.white])
        return true
    }
    let p = view.convert(event.locationInWindow, from: nil)
    let drag = NSDraggingItem(pasteboardWriter: item)
    drag.setDraggingFrame(NSRect(x: p.x - 12, y: p.y - 12, width: size.width, height: size.height), contents: image)
    view.beginDraggingSession(with: [drag], event: event, source: view)
}

// MARK: - Pane

/// One terminal: a thin header and a real shell underneath. Lives in the sidebar, and in the grid when tiled.
final class Pane: NSView, LocalProcessTerminalViewDelegate, NSDraggingSource {
    let id = UUID().uuidString
    let terminal = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    private let title = NSTextField(labelWithString: "zsh")
    private var buttons: [NSButton] = []
    private(set) var theme = BuiltInThemes.standard
    private var dragStart: NSPoint?
    var onClose: ((Pane) -> Void)?
    var onZoom: ((Pane) -> Void)?
    var onUntile: ((Pane) -> Void)?
    var onTitle: (() -> Void)?
    var active = false { didSet { updateBorder() } }
    var titleText: String { title.stringValue }
    private(set) var cwd: String
    private var running: String?   // the command being run, from the shell integration

    // Autocomplete
    private var channel: ShellChannel?
    private var line: ShellLine?
    private let completionMenu = CompletionMenu()
    private var word = ""
    private var dismissedAt: String?   // line up to the word where Esc closed the menu
    private var navigated = false      // arrows used, so Return picks instead of running

    init(directory: String, theme: Theme) {
        cwd = directory
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        layer?.masksToBounds = true

        title.font = .systemFont(ofSize: 11)
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let untile = iconButton("minus.square", "Remove from Grid ⌥⌘-", self, #selector(untileTapped))
        let zoom = iconButton("arrow.up.left.and.arrow.down.right", "Zoom ⌘↩", self, #selector(zoomTapped))
        let close = iconButton("xmark", "Close Terminal ⌘W", self, #selector(closeTapped))
        buttons = [untile, zoom, close]

        for v in [title, untile, zoom, close, terminal] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            title.centerYAnchor.constraint(equalTo: topAnchor, constant: 12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: untile.leadingAnchor, constant: -8),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            close.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            zoom.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -8),
            zoom.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            untile.trailingAnchor.constraint(equalTo: zoom.leadingAnchor, constant: -8),
            untile.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            terminal.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            terminal.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            terminal.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            terminal.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
        ])

        terminal.font = Settings.font
        terminal.processDelegate = self
        addSubview(completionMenu)
        completionMenu.onPick = { [weak self] in self?.accept($0) }
        apply(theme)

        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        env["LANGUAGE"] = "en"
        let shell = env["SHELL"] ?? "/bin/zsh"
        if let demo = env["GEMINAL_DEMO_ZDOTDIR"] { env["ZDOTDIR"] = demo }   // README recordings: a neutral prompt and history
        if let channel = ShellChannel(id: id) {
            self.channel = channel
            channel.onMessage = { [weak self] in self?.receive($0) }
            env.merge(ShellIntegration.environment(shell: shell, fifo: channel.path, base: env)) { $1 }
        }
        terminal.startProcess(executable: shell, args: [], environment: env.map { "\($0.key)=\($0.value)" },
                              execName: "-" + (shell as NSString).lastPathComponent, currentDirectory: directory)
    }
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ t: Theme) {
        theme = t
        layer?.backgroundColor = t.background.cgColor
        title.textColor = t.muted
        buttons.forEach { $0.contentTintColor = t.muted }
        terminal.installColors(t.ansi.map(t.termColor))
        terminal.nativeBackgroundColor = t.background
        terminal.nativeForegroundColor = t.foreground
        terminal.caretColor = t.cursor
        terminal.selectedTextBackgroundColor = t.selection
        updateBorder()
        terminal.needsDisplay = true
    }

    private func updateBorder() {
        layer?.borderColor = (active ? theme.accent : theme.foreground.withAlphaComponent(0.12)).cgColor
    }

    // Drag the header to move the tile, or onto the sidebar to take it out of the grid.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        dragStart = p.y > bounds.height - 24 ? p : nil
        window?.makeFirstResponder(terminal)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = convert(event.locationInWindow, from: nil)
        if hypot(p.x - start.x, p.y - start.y) > 4 {
            dragStart = nil
            beginPaneDrag(from: self, event: event, pane: self)
        }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }

    // MARK: autocomplete

    /// A message from the shell integration (see ShellIntegration).
    func receive(_ message: String) {
        let f = message.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
        switch f.first {
        case "P" where f.count >= 2:   // back at the prompt
            cwd = f[1]
            running = nil
            updateTitle()
        case "X" where f.count >= 2:   // a command started
            running = f[1].trimmingCharacters(in: .whitespaces)
            updateTitle()
        case "L" where f.count >= 4:
            line = ShellLine(buffer: f[3...].joined(separator: "\u{1f}").replacingOccurrences(of: "\u{1e}", with: "\n"),
                             cursor: Int(f[1]) ?? 0, pwd: f[2])
            refreshCompletions()
        case "F" where f.count >= 2:
            HistoryIndex.shared.add(f[1])
            line = nil
            hideCompletions()
        case "I" where f.count >= 6:
            let list = { (s: String) in s.split(separator: "\u{1e}").map(String.init) }
            CommandIndex.shared.update(path: f[2], aliases: list(f[3]), functions: list(f[4]), builtins: list(f[5]))
            HistoryIndex.shared.load(file: f[1])
            if f.count >= 7 { ZshCompletions.fpath = f[6] }
        default: break
        }
    }

    func refreshCompletions() {
        guard Autocomplete.enabled, let line, window?.firstResponder === terminal,
              let (word, items) = CompletionEngine.suggest(line) else { return hideCompletions() }
        let anchor = String(line.buffer.prefix(line.cursor - word.count))
        if dismissedAt == anchor { return hideCompletions() }
        dismissedAt = nil
        if word != self.word { completionMenu.resetSelection(); navigated = false }
        self.word = word
        completionMenu.show(items, theme: theme)
        placeMenu()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in self?.placeMenu() }   // the caret may move a frame later
    }

    func hideCompletions() {
        completionMenu.hide()
        navigated = false
    }

    /// Redraws after descriptions arrive.
    func redrawCompletions() { if !completionMenu.isHidden { placeMenu(); completionMenu.needsDisplay = true } }

    private func placeMenu() {
        guard !completionMenu.isHidden else { return }
        var size = completionMenu.preferredSize
        size.width = min(size.width, bounds.width - 8)   // never wider than the tile
        let caret = convert(terminal.caretFrame, from: terminal)
        let cell = ("M" as NSString).size(withAttributes: [.font: terminal.font]).width
        var x = caret.minX - CGFloat(word.count) * cell - 34   // names line up with the word
        x = max(4, min(x, bounds.width - size.width - 4))
        var y = caret.minY - 2 - size.height                    // below the cursor
        if y < 2 { y = caret.maxY + 2 }                         // no room: above it
        completionMenu.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Keys while the completionMenu is open: ↑ ↓ move, Tab picks, Return picks after moving, Esc closes.
    func handleKey(_ event: NSEvent) -> Bool {
        guard !completionMenu.isHidden, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case 125: completionMenu.move(1); navigated = true; return true
        case 126: completionMenu.move(-1); navigated = true; return true
        case 48: accept(completionMenu.selected); return true
        case 36, 76:
            if navigated { accept(completionMenu.selected); return true }
            hideCompletions(); return false
        case 53:
            if let line { dismissedAt = String(line.buffer.prefix(line.cursor - word.count)) }
            hideCompletions(); return true
        default: return false
        }
    }

    private func accept(_ index: Int) {
        guard completionMenu.items.indices.contains(index) else { return }
        let item = completionMenu.items[index]
        terminal.send(data: CompletionEngine.keystrokes(for: item, replacing: word)[...])
        navigated = false
        completionMenu.resetSelection()
        if item.replacesLine { hideCompletions() }
        window?.makeFirstResponder(terminal)
    }

    /// The folder name (~ for home), or the command while one runs.
    private func updateTitle() {
        let home = NSHomeDirectory()
        let folder = cwd == home ? "~" : cwd == "/" ? "/" : (cwd as NSString).lastPathComponent
        let text = running.flatMap { $0.isEmpty ? nil : $0 } ?? folder
        guard text != title.stringValue else { return }
        title.stringValue = text
        title.toolTip = cwd
        onTitle?()
    }

    /// ⌘K: drop the scrollback, and clear the screen when the shell is at its prompt.
    func clear() {
        terminal.clearScrollback()
        if running == nil { terminal.send(data: [0x0c][...]) }
    }

    func setFont(_ font: NSFont) {
        terminal.font = font
        needsLayout = true
    }

    // Used by the README recordings (Demo.swift).
    func demoType(_ s: String) { terminal.send(data: Array(s.utf8)[...]) }
    func demoAccept() { accept(completionMenu.selected) }
    func demoMove(_ step: Int) { completionMenu.move(step); navigated = true }
    func demoPick(_ text: String) {
        if let i = completionMenu.items.firstIndex(where: { $0.display == text || $0.text == text }) { accept(i) }
    }

    func shutdown() {
        channel?.close()
        channel = nil
    }

    @objc private func closeTapped() { onClose?(self) }
    @objc private func zoomTapped() { onZoom?(self) }
    @objc private func untileTapped() { onUntile?(self) }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard channel == nil else { return }   // the shell integration names the tab
        self.title.stringValue = title.isEmpty ? "zsh" : title
        onTitle?()
    }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async { self.shutdown(); self.onClose?(self) }
    }
}

// MARK: - Sidebar

/// The tab list. Every terminal is here; a filled dot means it is in the grid.
final class Sidebar: NSView {
    var onSelect: ((Pane) -> Void)?
    var onClose: ((Pane) -> Void)?
    var onNew: (() -> Void)?
    var onDropFromGrid: ((String) -> Void)?
    private let stack = NSStackView()
    private let scroll = NSScrollView()
    private var theme = BuiltInThemes.standard
    private var dropHighlight = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 6, right: 6)
        let doc = FlippedView()
        doc.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor),
        ])
        scroll.documentView = doc
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        addSubview(scroll)
        registerForDraggedTypes([.gridPane])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        scroll.documentView?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, stack.fittingSize.height))
    }

    func reload(sessions: [Pane], tiled: [Pane], active: Pane?, theme: Theme) {
        self.theme = theme
        layer?.backgroundColor = theme.chrome.cgColor
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, pane) in sessions.enumerated() {
            let row = SidebarRow(pane: pane, index: i, tiled: tiled.contains { $0 === pane }, active: pane === active, theme: theme)
            row.onSelect = { [weak self] in self?.onSelect?(pane) }
            row.onClose = { [weak self] in self?.onClose?(pane) }
            add(row)
        }
        let new = SidebarRow(newWith: theme)
        new.onSelect = { [weak self] in self?.onNew?() }
        add(new)
        needsLayout = true
    }

    private func add(_ row: NSView) {
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard dropHighlight else { return }
        theme.accent.withAlphaComponent(0.15).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 6, yRadius: 6).fill()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource is Pane else { return [] }   // only tiles leave the grid
        dropHighlight = true
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropHighlight = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHighlight = false
        guard let id = sender.draggingPasteboard.string(forType: .gridPane) else { return false }
        onDropFromGrid?(id)
        return true
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class SidebarRow: NSView, NSDraggingSource {
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    private var pane: Pane?
    private var dragStart: NSPoint?
    private var closeButton: NSButton?

    init(pane: Pane, index: Int, tiled: Bool, active: Bool, theme: Theme) {
        self.pane = pane
        super.init(frame: .zero)
        let dot = NSImageView(image: NSImage(systemSymbolName: tiled ? "circle.fill" : "circle", accessibilityDescription: nil)!)
        dot.contentTintColor = tiled ? theme.accent : theme.muted
        dot.symbolConfiguration = .init(pointSize: 7, weight: .semibold)
        let label = NSTextField(labelWithString: pane.titleText)
        label.font = .systemFont(ofSize: 12, weight: active ? .semibold : .regular)
        label.textColor = tiled ? theme.foreground : theme.muted
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let number = NSTextField(labelWithString: index < 9 ? "⌘\(index + 1)" : "")
        number.font = .systemFont(ofSize: 10)
        number.textColor = theme.muted
        let close = iconButton("xmark", "Close Terminal", self, #selector(closeTapped))
        close.contentTintColor = theme.muted
        close.isHidden = true
        closeButton = close
        build([dot, label, number, close], height: 28)
        wantsLayer = true
        layer?.cornerRadius = 6
        if active { layer?.backgroundColor = theme.accent.withAlphaComponent(0.22).cgColor }
        toolTip = tiled ? "In the grid — drag a tile here to remove it" : "Click or drag into the grid"
    }

    init(newWith theme: Theme) {
        super.init(frame: .zero)
        let plus = NSImageView(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New Terminal")!)
        plus.contentTintColor = theme.muted
        plus.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        let label = NSTextField(labelWithString: "New Terminal")
        label.font = .systemFont(ofSize: 12)
        label.textColor = theme.muted
        build([plus, label], height: 28)
        toolTip = "New Terminal ⌘T"
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build(_ views: [NSView], height: CGFloat) {
        let row = NSStackView(views: views)
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 6)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: height),
        ])
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { closeButton?.isHidden = false }
    override func mouseExited(with event: NSEvent) { closeButton?.isHidden = true }

    override func mouseDown(with event: NSEvent) { dragStart = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let pane else { return }
        let p = convert(event.locationInWindow, from: nil)
        if hypot(p.x - start.x, p.y - start.y) > 4 {
            dragStart = nil
            beginPaneDrag(from: self, event: event, pane: pane)
        }
    }
    override func mouseUp(with event: NSEvent) {
        if dragStart != nil { onSelect?() }
        dragStart = nil
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }

    @objc private func closeTapped() { onClose?() }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let container = TileView()
    private let sidebar = Sidebar()
    private var root: RootView!
    private var sessions: [Pane] = []   // every terminal, in sidebar order
    private var tiled: [Pane] = []      // the ones in the grid, in grid order
    private let layoutBar = LayoutBar()
    private var barButtons: [NSButton] = []
    private var zoomed: Pane?
    private var focus: NSKeyValueObservation?
    private var library = ThemeLibrary.load()
    private var theme = BuiltInThemes.standard
    private let themeMenu = NSMenu(title: "Theme")
    private var keyMonitor: Any?
    private var autocompleteItem: NSMenuItem?
    private lazy var settingsWindow = SettingsWindow()
    private var terminating = false
    private let snapshotMode = testMode

    func applicationDidFinishLaunching(_ notification: Notification) {
        ShellIntegration.install()
        CommandIndex.shared.update(path: ProcessInfo.processInfo.environment["PATH"] ?? "", aliases: [], functions: [], builtins: [])
        ManDescriptions.shared.onUpdate = { [weak self] in self?.activePane?.redrawCompletions() }
        Generators.onUpdate = { [weak self] in self?.activePane?.refreshCompletions() }
        ManOptions.onUpdate = { [weak self] in self?.activePane?.refreshCompletions() }
        ZshCompletions.onUpdate = { [weak self] in self?.activePane?.refreshCompletions() }
        HelpOptions.onUpdate = { [weak self] in self?.activePane?.refreshCompletions() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let pane = self?.activePane, pane.window?.firstResponder === pane.terminal else { return event }
            return pane.handleKey(event) ? nil : event
        }
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Geminal"
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true

        let toggle = iconButton("sidebar.left", "Toggle Sidebar ⌘\\", self, #selector(toggleSidebar))
        layoutBar.onPick = { [weak self] in self?.choose($0) }
        let add = iconButton("plus", "New Terminal ⌘T", self, #selector(addPane))

        barButtons = [toggle, add]
        root = RootView(toggle: toggle, center: layoutBar, trailing: add, sidebar: sidebar, tiles: container)
        root.sidebarVisible = prefs.object(forKey: "sidebar") as? Bool ?? true
        window.contentView = root
        window.setContentSize(NSSize(width: 1200, height: 760))
        window.center()

        sidebar.onSelect = { [weak self] in self?.show($0) }
        sidebar.onClose = { [weak self] in self?.close($0) }
        sidebar.onNew = { [weak self] in self?.addPane() }
        sidebar.onDropFromGrid = { [weak self] id in if let self, let p = self.pane(id) { self.untile(p) } }
        container.onDrop = { [weak self] id, index in if let self, let p = self.pane(id) { self.tile(p, at: index) } }

        let env = ProcessInfo.processInfo.environment
        let saved = env["GEMINAL_THEME"] ?? prefs.string(forKey: "theme")
        applyTheme(library.all.first { $0.id == saved || $0.name == saved } ?? theme)

        window.makeKeyAndOrderFront(nil)
        focus = window.observe(\.firstResponder) { [weak self] _, _ in self?.markActive() }
        if let dir = env["GEMINAL_DEMO_DIR"] {
            tile(makePane(directory: dir), at: nil)
        } else if !snapshotMode || env["GEMINAL_RESTORE"] != nil, Settings.restoreSession, restoreSession() {} else { addPane() }
        if let scenario = env["GEMINAL_DEMO"], let out = env["GEMINAL_DEMO_OUT"] { runDemo(scenario, to: URL(fileURLWithPath: out)) }
        NSApp.activate(ignoringOtherApps: true)
        AppVersion.announceIfUpdated()

        // Test hook: GEMINAL_SNAPSHOT=/path.png saves a picture of the window after launch.
        if let path = env["GEMINAL_SNAPSHOT"] {
            let tabs = Int(env["GEMINAL_TABS"] ?? "") ?? 4, inGrid = Int(env["GEMINAL_TILED"] ?? "") ?? 2
            for _ in 1..<tabs { _ = makePane() }
            tiled = Array(sessions.prefix(inGrid))
            if let id = env["GEMINAL_LAYOUT"] { prefs.set(id, forKey: "layout.\(inGrid)") }
            relayout(focus: tiled.first)
            if let fake = env["GEMINAL_FAKE_LINE"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    self.tiled.first?.receive("L\u{1f}\(fake.count)\u{1f}\(NSHomeDirectory())\u{1f}\(fake)")
                }
            }
            if env["GEMINAL_SETTINGS"] != nil { showSettings() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                let shown = env["GEMINAL_SETTINGS"] != nil ? self.settingsWindow.window! : self.window!
                let v = shown.contentView!.superview!
                let scale = shown.backingScaleFactor
                _ = scale
                if let rep = Capture.image(of: v) { try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        saveSession()
        terminating = true
        sessions.forEach { $0.shutdown() }
    }

    // MARK: session restore

    /// Tabs (by folder), which are in the grid, and the focused one. Layouts per count are saved separately.
    private func saveSession() {
        guard !snapshotMode, !terminating else { return }
        let tiledIndexes = tiled.compactMap { p in sessions.firstIndex { $0 === p } }
        let active = activePane.flatMap { p in sessions.firstIndex { $0 === p } } ?? 0
        prefs.set(["tabs": sessions.map(\.cwd), "tiled": tiledIndexes, "active": active], forKey: "session")
    }

    private func restoreSession() -> Bool {
        guard let s = prefs.dictionary(forKey: "session"), let tabs = s["tabs"] as? [String], !tabs.isEmpty else { return false }
        var isDir: ObjCBool = false
        for dir in tabs {
            let ok = FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) && isDir.boolValue
            _ = makePane(directory: ok ? dir : NSHomeDirectory())
        }
        tiled = ((s["tiled"] as? [Int]) ?? []).filter { sessions.indices.contains($0) }.map { sessions[$0] }
        if tiled.isEmpty { tiled = [sessions[0]] }
        let active = (s["active"] as? Int).flatMap { sessions.indices.contains($0) ? sessions[$0] : nil }
        relayout(focus: active.flatMap { a in tiled.contains { $0 === a } ? a : nil } ?? tiled.first)
        return true
    }

    // MARK: sessions

    private func pane(_ id: String) -> Pane? { sessions.first { $0.id == id } }

    private var activePane: Pane? {
        guard let view = window.firstResponder as? NSView else { return tiled.last }
        return tiled.first { view.isDescendant(of: $0) } ?? tiled.last
    }

    private func markActive() {
        let current = activePane
        sessions.forEach { $0.active = $0 === current && tiled.count > 1 }
        sessions.filter { $0 !== current }.forEach { $0.hideCompletions() }
        sidebar.reload(sessions: sessions, tiled: tiled, active: current, theme: theme)
        saveSession()
    }

    private func makePane(directory: String? = nil) -> Pane {
        let here = Settings.newTabsInCurrentFolder ? activePane?.cwd : nil
        let pane = Pane(directory: directory ?? here ?? NSHomeDirectory(), theme: theme)
        pane.onClose = { [weak self] in self?.close($0) }
        pane.onZoom = { [weak self] in self?.toggleZoom($0) }
        pane.onUntile = { [weak self] in self?.untile($0) }
        pane.onTitle = { [weak self] in self?.markActive() }
        sessions.append(pane)
        return pane
    }

    /// Clicking a tab: focus it, putting it in the grid if it isn't there.
    private func show(_ pane: Pane) {
        if tiled.contains(where: { $0 === pane }) {
            if zoomed != nil && zoomed !== pane { zoomed = pane }
            relayout(focus: pane)
        } else {
            tile(pane, at: nil)
        }
    }

    /// Puts a terminal in the grid at `index`, or swaps two tiles when it is already there.
    private func tile(_ pane: Pane, at index: Int?) {
        if let from = tiled.firstIndex(where: { $0 === pane }) {
            if let index, index != from, index < tiled.count { tiled.swapAt(from, index) }
        } else {
            tiled.insert(pane, at: min(index ?? tiled.count, tiled.count))
        }
        zoomed = nil
        relayout(focus: pane)
    }

    /// Takes a terminal out of the grid. It keeps running in the sidebar.
    private func untile(_ pane: Pane) {
        tiled.removeAll { $0 === pane }
        if zoomed === pane { zoomed = nil }
        pane.removeFromSuperview()
        relayout(focus: activePane)
    }

    private func close(_ pane: Pane) {
        pane.onClose = nil
        pane.shutdown()
        pane.terminal.terminate()
        pane.removeFromSuperview()
        let wasActive = pane === activePane
        sessions.removeAll { $0 === pane }
        tiled.removeAll { $0 === pane }
        if zoomed === pane { zoomed = nil }
        relayout(focus: wasActive ? tiled.last : activePane)
    }

    private func toggleZoom(_ pane: Pane) {
        zoomed = zoomed == nil ? pane : nil
        relayout(focus: pane)
    }

    // MARK: layout

    private func relayout(focus pane: Pane?) {
        let shown = zoomed.map { [$0] } ?? tiled
        let layout = layout(for: shown.count)
        var rest = shown[...]
        let lines: [[NSView]] = layout.lines.map { k in defer { rest = rest.dropFirst(k) }; return Array(rest.prefix(k)) }
        container.setLines(shown.isEmpty ? [] : lines, transposed: layout.transposed)
        updateLayoutPicker(count: shown.count, current: layout)
        if let pane, shown.contains(where: { $0 === pane }) { window.makeFirstResponder(pane.terminal) }
        markActive()
    }

    // MARK: themes

    private func applyTheme(_ t: Theme) {
        theme = t
        prefs.set(t.id, forKey: "theme")
        window.appearance = NSAppearance(named: t.isDark ? .darkAqua : .aqua)
        window.backgroundColor = t.chrome
        root.wantsLayer = true
        root.layer?.backgroundColor = t.chrome.cgColor
        root.divider = t.foreground.withAlphaComponent(0.1)
        container.theme = t
        layoutBar.theme = t
        barButtons.forEach { $0.contentTintColor = t.muted }
        sessions.forEach { $0.apply(t) }
        markActive()
        buildThemeMenu()
        settingsWindow.match(t)
    }

    private func buildThemeMenu() {
        themeMenu.removeAllItems()
        for (i, (source, themes)) in library.groups.enumerated() {
            if i > 0 { themeMenu.addItem(.separator()) }
            let header = NSMenuItem(title: source.rawValue, action: nil, keyEquivalent: "")
            header.isEnabled = false
            themeMenu.addItem(header)
            for t in themes {
                let item = themeMenu.addItem(withTitle: t.name, action: #selector(themePicked), keyEquivalent: "")
                item.target = self
                item.representedObject = t.id
                item.state = t.id == theme.id ? .on : .off
                item.image = swatch(t)
            }
        }
        themeMenu.addItem(.separator())
        themeMenu.addItem(withTitle: "Open Themes Folder", action: #selector(openThemesFolder), keyEquivalent: "").target = self
        themeMenu.addItem(withTitle: "Reload Themes", action: #selector(reloadThemes), keyEquivalent: "r").target = self
    }

    /// Small preview: background with the accent and three ANSI colors.
    private func swatch(_ t: Theme) -> NSImage {
        NSImage(size: NSSize(width: 30, height: 14), flipped: false) { r in
            t.background.setFill(); NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
            for (i, c) in [t.ansi[1], t.ansi[2], t.ansi[4], t.accent].enumerated() {
                c.setFill(); NSBezierPath(ovalIn: NSRect(x: 3 + CGFloat(i) * 6.5, y: 4, width: 6, height: 6)).fill()
            }
            t.foreground.withAlphaComponent(0.3).setStroke(); NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
            return true
        }
    }

    @objc private func themePicked(_ item: NSMenuItem) {
        if let id = item.representedObject as? String, let t = library.all.first(where: { $0.id == id }) { applyTheme(t) }
    }
    @objc private func openThemesFolder() { NSWorkspace.shared.open(ThemeLibrary.folder) }
    @objc private func reloadThemes() {
        SpecLibrary.reload()
        library = ThemeLibrary.load()
        applyTheme(library.all.first { $0.id == theme.id } ?? theme)
    }

    // MARK: actions

    // MARK: rows and columns

    /// The layout chosen for this many tiles, or the standard grid.
    private func layout(for n: Int) -> TileLayout {
        if let id = prefs.string(forKey: "layout.\(n)"), let l = TileLayout(id: id), l.count == n { return l }
        return TileLayout.standard(for: n)
    }

    private func choose(_ l: TileLayout) {
        prefs.set(l.id, forKey: "layout.\(l.count)")
        relayout(focus: activePane)
    }

    /// Shows every arrangement possible for the current number of tiles.
    private func updateLayoutPicker(count n: Int, current: TileLayout) {
        layoutBar.set(TileLayout.options(for: n), current: current)
        layoutBar.isHidden = n < 2
        root?.needsLayout = true
    }

    @objc private func cycleLayout(_ item: NSMenuItem) {
        let n = zoomed == nil ? tiled.count : 1
        let all = TileLayout.options(for: n)
        guard all.count > 1, let i = all.firstIndex(of: layout(for: n)) else { return }
        choose(all[(i + (item.tag == 1 ? 1 : all.count - 1)) % all.count])
    }
    @objc private func addPane() { tile(makePane(), at: nil) }
    @objc private func closeActive() { if let p = activePane { close(p) } }
    @objc private func zoomActive() { if let p = activePane { toggleZoom(p) } }
    @objc private func untileActive() { if let p = activePane { untile(p) } }
    @objc private func showTab(_ item: NSMenuItem) { if item.tag < sessions.count { show(sessions[item.tag]) } }
    @objc private func showAbout() { AppVersion.showAbout() }
    @objc private func clearActive() { activePane?.clear() }
    @objc private func showSettings() {
        settingsWindow.onFont = { [weak self] in self?.applyFont() }
        settingsWindow.onTheme = { [weak self] in self?.applyTheme($0) }
        settingsWindow.onAutocomplete = { [weak self] in self?.syncAutocomplete() }
        settingsWindow.show(themes: library.all, current: theme)
    }
    @objc private func biggerText() { Settings.fontSize += 1; applyFont() }
    @objc private func smallerText() { Settings.fontSize -= 1; applyFont() }
    @objc private func actualSize() { Settings.fontSize = 13; applyFont() }
    private func applyFont() {
        let font = Settings.font
        sessions.forEach { $0.setFont(font) }
        settingsWindow.reload()
    }
    private func syncAutocomplete() {
        autocompleteItem?.state = Autocomplete.enabled ? .on : .off
        if !Autocomplete.enabled { sessions.forEach { $0.hideCompletions() } }
    }
    @objc private func toggleAutocomplete() {
        Autocomplete.enabled.toggle()
        syncAutocomplete()
        settingsWindow.reload()
    }
    @objc private func toggleSidebar() {
        root.sidebarVisible.toggle()
        prefs.set(root.sidebarVisible, forKey: "sidebar")
    }

    private func buildMenu() {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let m = NSMenu(title: title)
            item.submenu = m
            main.addItem(item)
            return m
        }
        let appMenu = menu("Geminal")
        appMenu.addItem(withTitle: "About Geminal", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Geminal", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let edit = menu("Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        // SwiftTerm's own find bar answers these.
        for (title, tag, key, mods) in [("Find…", NSFindPanelAction.showFindPanel, "f", NSEvent.ModifierFlags.command),
                                        ("Find Next", .next, "g", .command),
                                        ("Find Previous", .previous, "g", [.command, .shift]),
                                        ("Use Selection for Find", .setFindString, "e", .command)] {
            let item = edit.addItem(withTitle: title, action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: key)
            item.tag = Int(tag.rawValue)
            item.keyEquivalentModifierMask = mods
        }
        let view = menu("View")
        for (title, action, key) in [("New Terminal", #selector(addPane), "t"),
                                     ("Close Terminal", #selector(closeActive), "w"),
                                     ("Zoom Terminal", #selector(zoomActive), "\r"),
                                     ("Clear", #selector(clearActive), "k"),
                                     ("Toggle Sidebar", #selector(toggleSidebar), "\\")] {
            view.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        let untileItem = view.addItem(withTitle: "Remove from Grid", action: #selector(untileActive), keyEquivalent: "-")
        untileItem.target = self
        untileItem.keyEquivalentModifierMask = [.command, .option]
        view.addItem(.separator())
        for (title, action, key) in [("Bigger Text", #selector(biggerText), "+"),
                                     ("Smaller Text", #selector(smallerText), "-"),
                                     ("Actual Size", #selector(actualSize), "0")] {
            view.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        let equals = view.addItem(withTitle: "Bigger Text", action: #selector(biggerText), keyEquivalent: "=")   // ⌘= without Shift
        equals.target = self
        equals.isHidden = true
        equals.allowsKeyEquivalentWhenHidden = true
        view.addItem(.separator())
        let auto = view.addItem(withTitle: "Autocomplete", action: #selector(toggleAutocomplete), keyEquivalent: ";")
        auto.target = self
        auto.state = Autocomplete.enabled ? .on : .off
        autocompleteItem = auto
        view.addItem(.separator())
        let next = view.addItem(withTitle: "Next Layout", action: #selector(cycleLayout), keyEquivalent: "l")
        next.target = self; next.tag = 1
        let prev = view.addItem(withTitle: "Previous Layout", action: #selector(cycleLayout), keyEquivalent: "L")
        prev.target = self; prev.tag = -1
        view.addItem(.separator())
        for n in 1...9 {
            let item = view.addItem(withTitle: "Show Tab \(n)", action: #selector(showTab), keyEquivalent: "\(n)")
            item.target = self
            item.tag = n - 1
        }
        let themeItem = NSMenuItem()
        themeItem.submenu = themeMenu
        main.addItem(themeItem)
        NSApp.mainMenu = main
    }
}

// MARK: - Layout views

/// Top bar, a collapsible sidebar on the left and the tiles. Laid out by hand so nothing can drift.
final class RootView: NSView {
    let toggle: NSView, center: NSView, trailing: NSView, sidebar: NSView, tiles: NSView
    var sidebarVisible = true { didSet { sidebar.isHidden = !sidebarVisible; needsLayout = true; needsDisplay = true } }
    var divider = NSColor.separatorColor { didSet { needsDisplay = true } }
    private let sidebarWidth: CGFloat = 200

    init(toggle: NSView, center: NSView, trailing: NSView, sidebar: NSView, tiles: NSView) {
        self.toggle = toggle; self.center = center; self.trailing = trailing; self.sidebar = sidebar; self.tiles = tiles
        super.init(frame: .zero)
        [sidebar, tiles, toggle, center, trailing].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let c = center.fittingSize, t = toggle.fittingSize, a = trailing.fittingSize
        let barHeight = max(c.height, 22) + 12
        toggle.frame = NSRect(x: 12, y: (barHeight - t.height) / 2, width: t.width, height: t.height)
        let room = max(0, bounds.width - 2 * (max(t.width, a.width) + 36))
        let cw = min(c.width, room)
        center.frame = NSRect(x: (bounds.width - cw) / 2, y: (barHeight - c.height) / 2, width: cw, height: c.height)
        trailing.frame = NSRect(x: bounds.width - a.width - 12, y: (barHeight - a.height) / 2, width: a.width, height: a.height)
        let side = sidebarVisible ? sidebarWidth : 0
        sidebar.frame = NSRect(x: 0, y: barHeight, width: side, height: bounds.height - barHeight)
        tiles.frame = NSRect(x: side + 6, y: barHeight, width: max(0, bounds.width - side - 12), height: max(0, bounds.height - barHeight - 6))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard sidebarVisible else { return }
        divider.setFill()
        NSRect(x: sidebarWidth, y: sidebar.frame.minY, width: 1, height: sidebar.frame.height).fill()
    }
}

/// Grid of tiles: rows of panes, with gaps you can drag to resize. Accepts terminals dropped from the sidebar.
final class TileView: NSView {
    var onDrop: ((String, Int?) -> Void)?
    var theme = BuiltInThemes.standard { didSet { styleChrome() } }
    private var rows: [[NSView]] = []      // "lines": rows, or columns when transposed
    private var rowShare: [CGFloat] = []
    private var colShare: [[CGFloat]] = []
    private var transposed = false
    private var mainLength: CGFloat { transposed ? bounds.width : bounds.height }
    private var crossLength: CGFloat { transposed ? bounds.height : bounds.width }
    private func frame(line: (CGFloat, CGFloat), item: (CGFloat, CGFloat)) -> NSRect {
        transposed ? NSRect(x: line.0, y: item.0, width: line.1, height: item.1)
                   : NSRect(x: item.0, y: line.0, width: item.1, height: line.1)
    }
    private func split(_ p: NSPoint) -> (main: CGFloat, cross: CGFloat) { transposed ? (p.x, p.y) : (p.y, p.x) }
    private let gap: CGFloat = 6
    private enum Drag { case row(Int), col(Int, Int) }
    private var drag: Drag?
    private let indicator = NSView()
    private let placeholder = NSTextField(labelWithString: "Drag a tab here, or click it in the sidebar")

    override init(frame: NSRect) {
        super.init(frame: frame)
        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = 6
        indicator.layer?.borderWidth = 2
        placeholder.font = .systemFont(ofSize: 13)
        placeholder.alignment = .center
        registerForDraggedTypes([.gridPane])
        styleChrome()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func styleChrome() {
        indicator.layer?.backgroundColor = theme.accent.withAlphaComponent(0.18).cgColor
        indicator.layer?.borderColor = theme.accent.cgColor
        placeholder.textColor = theme.muted
    }

    private var tiles: [NSView] { Array(rows.joined()) }

    func setLines(_ newRows: [[NSView]], transposed: Bool) {
        subviews.filter { $0 !== indicator }.forEach { $0.removeFromSuperview() }
        self.transposed = transposed
        rows = newRows
        rowShare = Array(repeating: 1, count: rows.count)
        colShare = rows.map { Array(repeating: 1, count: $0.count) }
        tiles.forEach { addSubview($0) }
        if rows.isEmpty { addSubview(placeholder) }
        needsLayout = true
    }

    private func spans(_ shares: [CGFloat], _ length: CGFloat) -> [(CGFloat, CGFloat)] {
        let usable = max(0, length - gap * CGFloat(shares.count - 1))
        let total = shares.reduce(0, +)
        var pos: CGFloat = 0
        return shares.map { share in
            let size = (usable * share / total).rounded()
            defer { pos += size + gap }
            return (pos, size)
        }
    }

    override func layout() {
        super.layout()
        for (r, line) in spans(rowShare, mainLength).enumerated() {
            for (c, item) in spans(colShare[r], crossLength).enumerated() {
                rows[r][c].frame = frame(line: line, item: item)
            }
        }
        let p = placeholder.fittingSize
        placeholder.frame = NSRect(x: (bounds.width - p.width) / 2, y: (bounds.height - p.height) / 2, width: p.width, height: p.height)
    }

    // MARK: drop from the sidebar, or move a tile

    private func tileIndex(at p: NSPoint) -> Int? { tiles.firstIndex { $0.frame.contains(p) } }

    private func showIndicator(_ sender: NSDraggingInfo) {
        let p = convert(sender.draggingLocation, from: nil)
        indicator.frame = tileIndex(at: p).map { tiles[$0].frame } ?? bounds.insetBy(dx: 2, dy: 2)
        if indicator.superview == nil { addSubview(indicator) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { showIndicator(sender); return .move }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { showIndicator(sender); return .move }
    override func draggingExited(_ sender: NSDraggingInfo?) { indicator.removeFromSuperview() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        indicator.removeFromSuperview()
        guard let id = sender.draggingPasteboard.string(forType: .gridPane) else { return false }
        onDrop?(id, tileIndex(at: convert(sender.draggingLocation, from: nil)))
        return true
    }

    // MARK: resizing by dragging the gaps

    override func resetCursorRects() {
        let lineCursor: NSCursor = transposed ? .resizeLeftRight : .resizeUpDown
        let itemCursor: NSCursor = transposed ? .resizeUpDown : .resizeLeftRight
        let ys = spans(rowShare, mainLength)
        for (y, h) in ys.dropLast() {
            addCursorRect(frame(line: (y + h, gap), item: (0, crossLength)), cursor: lineCursor)
        }
        for (r, line) in ys.enumerated() {
            for (x, w) in spans(colShare[r], crossLength).dropLast() {
                addCursorRect(frame(line: line, item: (x + w, gap)), cursor: itemCursor)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let (m, x0) = split(convert(event.locationInWindow, from: nil))
        drag = nil
        let ys = spans(rowShare, mainLength)
        for (r, (y, h)) in ys.enumerated() {
            if r < ys.count - 1, m >= y + h, m <= y + h + gap { drag = .row(r); return }
            guard m >= y, m <= y + h else { continue }
            for (c, (x, w)) in spans(colShare[r], crossLength).enumerated().dropLast() where x0 >= x + w && x0 <= x + w + gap {
                drag = .col(r, c); return
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let (m, x0) = split(convert(event.locationInWindow, from: nil))
        func move(_ shares: inout [CGFloat], _ i: Int, _ length: CGFloat, _ at: CGFloat) {
            let s = spans(shares, length)
            let start = s[i].0, end = s[i + 1].0 + s[i + 1].1
            let pair = shares[i] + shares[i + 1]
            let f = min(max((at - start) / max(1, end - start), 0.1), 0.9)
            shares[i] = pair * f
            shares[i + 1] = pair * (1 - f)
        }
        switch drag {
        case .row(let r): move(&rowShare, r, mainLength, m)
        case .col(let r, let c): move(&colShare[r], c, crossLength, x0)
        }
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    override func mouseUp(with event: NSEvent) { drag = nil }
}

/// Every layout for the current tile count as a row of small icons in the theme's text color.
/// When the window is too narrow the least balanced ones are left out, never the selected one.
final class LayoutBar: NSView {
    var onPick: ((TileLayout) -> Void)?
    var theme = BuiltInThemes.standard { didSet { restyle() } }
    private var options: [TileLayout] = []
    private var current: TileLayout?
    private var buttons: [NSButton] = []
    private let cell: CGFloat = 30, gap: CGFloat = 2, height: CGFloat = 24

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: max(0, CGFloat(options.count) * (cell + gap) - gap), height: height)
    }
    override var fittingSize: NSSize { intrinsicContentSize }

    func set(_ newOptions: [TileLayout], current: TileLayout) {
        if newOptions != options {
            options = newOptions
            buttons.forEach { $0.removeFromSuperview() }
            buttons = options.enumerated().map { i, l in
                let b = NSButton(image: l.icon(), target: self, action: #selector(picked))
                b.isBordered = false
                b.imageScaling = .scaleNone
                b.toolTip = l.label
                b.tag = i
                b.wantsLayer = true
                b.layer?.cornerRadius = 5
                addSubview(b)
                return b
            }
            invalidateIntrinsicContentSize()
        }
        self.current = current
        restyle()
        needsLayout = true
    }

    private func restyle() {
        for (i, b) in buttons.enumerated() {
            let selected = options[i] == current
            b.contentTintColor = selected ? theme.foreground : theme.muted
            b.layer?.backgroundColor = selected ? theme.foreground.withAlphaComponent(0.12).cgColor : nil
        }
    }

    override func layout() {
        super.layout()
        let fit = max(1, Int((bounds.width + gap) / (cell + gap)))
        var visible = Array(0..<min(fit, options.count))
        if let c = current, let ci = options.firstIndex(of: c), !visible.contains(ci), !visible.isEmpty { visible[visible.count - 1] = ci }
        buttons.forEach { $0.isHidden = true }
        for (slot, i) in visible.sorted().enumerated() {
            buttons[i].isHidden = false
            buttons[i].frame = NSRect(x: CGFloat(slot) * (cell + gap), y: 0, width: cell, height: height)
        }
    }

    @objc private func picked(_ b: NSButton) { onPick?(options[b.tag]) }
}

/// Autocomplete on or off (View ▸ Autocomplete, ⌘;).
enum Autocomplete {
    static var enabled: Bool {
        get { prefs.object(forKey: "autocomplete") as? Bool ?? true }
        set { prefs.set(newValue, forKey: "autocomplete") }
    }
}

/// Pictures of a view, terminals included (they draw with Core Graphics, which layer.render misses).
enum Capture {
    static func image(of v: NSView) -> NSBitmapImageRep? {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return rep }
        let scale = CGFloat(rep.pixelsWide) / max(v.bounds.width, 1)
        func walk(_ view: NSView) {
            for sub in view.subviews where !sub.isHidden {
                if let term = sub as? TerminalView {
                    let r = sub.convert(sub.bounds, to: v)
                    let rect = NSRect(x: r.minX, y: v.isFlipped ? v.bounds.height - r.maxY : r.minY, width: r.width, height: r.height)
                    guard let off = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(r.width * scale), pixelsHigh: Int(r.height * scale),
                                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                          let offCtx = NSGraphicsContext(bitmapImageRep: off) else { continue }
                    off.size = r.size
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = offCtx
                    let t = NSAffineTransform()   // the bitmap context counts pixels: draw at the screen's scale
                    if sub.isFlipped {
                        t.translateX(by: 0, yBy: r.height * scale)
                        t.scaleX(by: scale, yBy: -scale)
                    } else {
                        t.scaleX(by: scale, yBy: scale)
                    }
                    t.concat()
                    sub.draw(sub.bounds)
                    NSGraphicsContext.restoreGraphicsState()
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = ctx
                    term.nativeBackgroundColor.setFill()
                    rect.fill()
                    off.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                    NSGraphicsContext.restoreGraphicsState()
                }
                walk(sub)
            }
        }
        walk(v)
        // Views drawn over terminals (the completion menu) go on top again.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        func overlays(_ view: NSView) {
            for sub in view.subviews where !sub.isHidden {
                if sub is CompletionMenu, let m = sub.bitmapImageRepForCachingDisplay(in: sub.bounds) {
                    sub.cacheDisplay(in: sub.bounds, to: m)
                    let r = sub.convert(sub.bounds, to: v)
                    let rect = NSRect(x: r.minX, y: v.isFlipped ? v.bounds.height - r.maxY : r.minY, width: r.width, height: r.height)
                    m.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                }
                overlays(sub)
            }
        }
        overlays(v)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}

// MARK: - README recordings

/// Scripted tours recorded to GIF: GEMINAL_DEMO=grid|autocomplete|themes GEMINAL_DEMO_OUT=file.gif (see demo/record.sh).
extension AppDelegate {
    func runDemo(_ scenario: String, to url: URL) {
        let recorder = GifRecorder(view: window.contentView!.superview!, width: 1100, fps: 10)
        var t = 0.0
        func at(_ dt: Double, _ f: @escaping () -> Void) { t += dt; DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
        func type(_ p: @escaping () -> Pane?, _ s: String, speed: Double = 0.07) { for ch in s { at(speed) { p()?.demoType(String(ch)) } } }
        func cycle() { let item = NSMenuItem(); item.tag = 1; cycleLayout(item) }
        let first = { self.sessions.first }
        let nth = { (i: Int) in { self.sessions.indices.contains(i) ? self.sessions[i] : nil } }

        at(1.5) { recorder.start() }
        switch scenario {
        case "grid":
            at(0.6) {}
            type(first, "git log --oneline -5\r")
            at(1.2) { self.addPane() }
            at(1.3) {}
            type(nth(1), "ls -lhgo\r")
            at(1.0) { self.addPane() }
            at(1.3) {}
            type(nth(2), "cal\r")
            at(1.0) { self.addPane() }
            at(1.3) {}
            type(nth(3), "sw_vers\r")
            at(1.6) { cycle() }
            at(1.3) { cycle() }
            at(1.3) { cycle() }
            at(1.3) { cycle() }
            at(1.4) { if let p = nth(1)() { self.toggleZoom(p) } }
            at(1.6) { if let p = nth(1)() { self.toggleZoom(p) } }
            at(1.2) { if let p = nth(3)() { self.untile(p) } }
            at(1.4) { if let p = nth(3)() { self.show(p) } }
            at(1.6) {}
        case "autocomplete":
            at(0.6) {}
            type(first, "gi", speed: 0.15)
            at(1.4) {}
            type(first, "t ", speed: 0.15)
            at(1.8) {}
            type(first, "ch", speed: 0.15)
            at(1.2) { first()?.demoPick("checkout") }
            at(1.6) { first()?.demoMove(1) }
            at(0.8) { first()?.demoAccept() }
            at(1.0) { first()?.demoType("\r") }
            at(1.2) {}
            type(first, "npm run ", speed: 0.1)
            at(1.4) { first()?.demoMove(1) }
            at(0.5) { first()?.demoMove(1) }
            at(0.6) { first()?.demoAccept() }
            at(1.0) { first()?.demoType("\u{15}") }
            type(first, "ls -", speed: 0.15)
            at(2.2) { first()?.demoType("\u{15}") }
            type(first, "cd sr", speed: 0.15)
            at(1.3) { first()?.demoPick("src/") }
            at(0.6) { first()?.demoType("\r") }
            at(1.2) {}
        case "themes":
            at(0.4) {}
            type(first, "git log --oneline -5\r", speed: 0.06)
            at(0.8) { self.addPane() }
            at(1.0) {}
            type(nth(1), "ls -lhgo\r", speed: 0.06)
            at(0.8) { self.addPane() }
            at(1.0) {}
            type(nth(2), "cal\r", speed: 0.06)
            at(0.8) { self.addPane() }
            at(1.0) {}
            type(nth(3), "sw_vers\r", speed: 0.06)
            for name in ["Dracula", "Catppuccin Mocha", "GitHub Light", "Nord", "One Dark Pro", "Tokyo Night"] {
                at(1.5) { if let th = self.library.all.first(where: { $0.name == name }) { self.applyTheme(th) } }
            }
            at(1.5) {}
        default: break
        }
        at(0.1) {
            recorder.finish(to: url)
            NSApp.terminate(nil)
        }
    }
}

/// Grabs the window a few times a second and writes an animated GIF; repeated frames just lengthen the previous one.
final class GifRecorder {
    private let view: NSView, width: CGFloat, fps: Double
    private var frames: [(image: CGImage, delay: Double)] = []
    private var last: Data?
    private var timer: Timer?

    init(view: NSView, width: CGFloat, fps: Double) { self.view = view; self.width = width; self.fps = fps }

    func start() {
        grab()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / fps, repeats: true) { [weak self] _ in self?.grab() }
    }

    private func grab() {
        guard let rep = Capture.image(of: view), let full = rep.cgImage else { return }
        let h = (CGFloat(full.height) * width / CGFloat(full.width)).rounded()
        guard let ctx = CGContext(data: nil, width: Int(width), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(full, in: CGRect(x: 0, y: 0, width: width, height: h))
        guard let image = ctx.makeImage(), let data = image.dataProvider?.data as Data? else { return }
        if data == last, !frames.isEmpty { frames[frames.count - 1].delay += 1 / fps; return }
        last = data
        frames.append((image, 1 / fps))
    }

    func finish(to url: URL) {
        timer?.invalidate()
        grab()
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames.count, nil) else { return }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (i, f) in frames.enumerated() {
            let delay = i == frames.count - 1 ? max(f.delay, 2.5) : f.delay   // rest on the last frame
            CGImageDestinationAddImage(dest, f.image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                                                    kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
        }
        CGImageDestinationFinalize(dest)
    }
}

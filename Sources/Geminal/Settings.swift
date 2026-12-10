import AppKit

/// Stored preferences. Theme and autocomplete keep their own keys ("theme", "autocomplete").
enum Settings {
    static var fontName: String {
        get { prefs.string(forKey: "font.name") ?? "" }
        set { prefs.set(newValue, forKey: "font.name") }
    }
    static var fontSize: CGFloat {
        get { CGFloat(prefs.object(forKey: "font.size") as? Double ?? 13) }
        set { prefs.set(Double(min(max(newValue.rounded(), 8), 36)), forKey: "font.size") }
    }
    static var restoreSession: Bool {
        get { prefs.object(forKey: "restore") as? Bool ?? true }
        set { prefs.set(newValue, forKey: "restore") }
    }
    static var newTabsInCurrentFolder: Bool {
        get { prefs.object(forKey: "newtab.current") as? Bool ?? true }
        set { prefs.set(newValue, forKey: "newtab.current") }
    }

    /// The terminal font; an empty name means the system monospaced font (SF Mono).
    static var font: NSFont {
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: fontSize) { return f }
        return .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    /// Installed fixed-width families → the PostScript name of their regular face.
    static let monospacedFamilies: [(family: String, face: String)] = {
        let fm = NSFontManager.shared
        return fm.availableFontFamilies.compactMap { family in
            guard let members = fm.availableMembers(ofFontFamily: family), !family.hasPrefix(".") else { return nil }
            let faces = members.compactMap { $0.first as? String }
            let regular = members.first { ($0[1] as? String) == "Regular" }?.first as? String ?? faces.first
            guard let regular, NSFont(name: regular, size: 12)?.isFixedPitch == true else { return nil }
            return (family, regular)
        }
    }()
}

/// Geminal ▸ Settings… (⌘,). Every change applies at once.
final class SettingsWindow: NSWindowController {
    var onFont: (() -> Void)?
    var onTheme: ((Theme) -> Void)?
    var onAutocomplete: (() -> Void)?

    private let fontPopup = NSPopUpButton()
    private let sizeField = NSTextField()
    private let sizeStepper = NSStepper()
    private let themePopup = NSPopUpButton()
    private let autoBox = NSButton(checkboxWithTitle: "Suggest commands, flags and paths while typing", target: nil, action: nil)
    private let restoreBox = NSButton(checkboxWithTitle: "Reopen tabs and the grid from last time", target: nil, action: nil)
    private let newTabPopup = NSPopUpButton()
    private var themes: [Theme] = []

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 260),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        fontPopup.addItem(withTitle: "SF Mono (System)")
        fontPopup.menu?.addItem(.separator())
        for f in Settings.monospacedFamilies { fontPopup.addItem(withTitle: f.family) }
        sizeStepper.minValue = 8; sizeStepper.maxValue = 36; sizeStepper.increment = 1
        sizeField.alignment = .right
        sizeField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        newTabPopup.addItems(withTitles: ["Current terminal's folder", "Home folder"])

        for (control, action) in [(fontPopup, #selector(fontChanged)), (sizeField, #selector(sizeTyped)),
                                  (sizeStepper, #selector(sizeStepped)), (themePopup, #selector(themeChanged)),
                                  (autoBox, #selector(autoChanged)), (restoreBox, #selector(restoreChanged)),
                                  (newTabPopup, #selector(newTabChanged))] as [(NSControl, Selector)] {
            control.target = self
            control.action = action
        }

        let size = NSStackView(views: [sizeField, sizeStepper, NSTextField(labelWithString: "pt   ⌘+  ⌘−  ⌘0")])
        size.spacing = 6
        size.alignment = .centerY
        size.setHuggingPriority(.required, for: .vertical)
        size.views.forEach { $0.setContentHuggingPriority(.required, for: .vertical) }
        (size.views.last as? NSTextField)?.textColor = .secondaryLabelColor
        func label(_ s: String) -> NSTextField {
            let l = NSTextField(labelWithString: s)
            l.alignment = .right
            return l
        }
        let grid = NSGridView(views: [
            [label("Font:"), fontPopup],
            [label("Size:"), size],
            [label("Theme:"), themePopup],
            [label("New terminals open in:"), newTabPopup],
            [label("Autocomplete:"), autoBox],
            [label("On launch:"), restoreBox],
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .none
        grid.yPlacement = .center
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            fontPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
        ])
        window.contentView = content
        window.initialFirstResponder = fontPopup
        content.layoutSubtreeIfNeeded()
        window.setContentSize(content.fittingSize)   // rows at their natural height
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(themes: [Theme], current: Theme) {
        self.themes = themes
        themePopup.removeAllItems()
        themePopup.addItems(withTitles: themes.map(\.name))
        if let i = themes.firstIndex(where: { $0.id == current.id }) { themePopup.selectItem(at: i) }
        reload()
        match(current)
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Light or dark, like the theme.
    func match(_ theme: Theme) {
        window?.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        if let i = themes.firstIndex(where: { $0.id == theme.id }) { themePopup.selectItem(at: i) }
    }

    /// Picks up changes made elsewhere (menus, ⌘+).
    func reload() {
        let face = Settings.fontName
        if let i = Settings.monospacedFamilies.firstIndex(where: { $0.face == face }) { fontPopup.selectItem(at: i + 2) }
        else { fontPopup.selectItem(at: 0) }
        sizeField.integerValue = Int(Settings.fontSize)
        sizeStepper.integerValue = Int(Settings.fontSize)
        autoBox.state = Autocomplete.enabled ? .on : .off
        restoreBox.state = Settings.restoreSession ? .on : .off
        newTabPopup.selectItem(at: Settings.newTabsInCurrentFolder ? 0 : 1)
    }

    @objc private func fontChanged() {
        let i = fontPopup.indexOfSelectedItem
        Settings.fontName = i >= 2 ? Settings.monospacedFamilies[i - 2].face : ""
        onFont?()
    }
    @objc private func sizeTyped() { Settings.fontSize = CGFloat(sizeField.integerValue); reload(); onFont?() }
    @objc private func sizeStepped() { Settings.fontSize = CGFloat(sizeStepper.integerValue); reload(); onFont?() }
    @objc private func themeChanged() {
        let i = themePopup.indexOfSelectedItem
        if themes.indices.contains(i) { onTheme?(themes[i]) }
    }
    @objc private func autoChanged() { Autocomplete.enabled = autoBox.state == .on; onAutocomplete?() }
    @objc private func restoreChanged() { Settings.restoreSession = restoreBox.state == .on }
    @objc private func newTabChanged() { Settings.newTabsInCurrentFolder = newTabPopup.indexOfSelectedItem == 0 }
}

/// Geminal was called GridTerm: carry over its settings, saved tabs and theme/completion folders once.
enum Migration {
    static func fromGridTerm() {
        let d = UserDefaults.standard
        guard ProcessInfo.processInfo.environment["GEMINAL_SNAPSHOT"] == nil, !d.bool(forKey: "migrated.gridterm") else { return }
        if let old = d.persistentDomain(forName: "local.gridterm") {
            for (key, value) in old where d.object(forKey: key) == nil {
                if key == "theme", let id = value as? String {
                    d.set(id.replacingOccurrences(of: "GridTerm Dark", with: "Geminal Dark"), forKey: key)
                } else {
                    d.set(value, forKey: key)
                }
            }
        }
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let oldConfig = home.appendingPathComponent(".config/gridterm"), newConfig = home.appendingPathComponent(".config/geminal")
        if fm.fileExists(atPath: oldConfig.path), !fm.fileExists(atPath: newConfig.path) {
            try? fm.moveItem(at: oldConfig, to: newConfig)
        }
        d.set(true, forKey: "migrated.gridterm")
    }
}

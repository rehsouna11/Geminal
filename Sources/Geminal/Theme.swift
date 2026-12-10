import AppKit
import SwiftTerm

/// A terminal theme. Its file format is a VS Code color theme (.json), so any VS Code
/// theme works: Geminal reads `terminal.*` colors and falls back to editor colors.
struct Theme {
    var id: String
    var name: String
    var background: NSColor
    var foreground: NSColor
    var cursor: NSColor
    var selection: NSColor
    var accent: NSColor
    var ansi: [NSColor]   // 16 colors: black red green yellow blue magenta cyan white, then bright

    var isDark: Bool { background.luminance < 0.5 }
    /// Window colour around the tiles: a step darker than the terminals.
    var chrome: NSColor { background.blended(withFraction: isDark ? 0.3 : 0.06, of: .black) ?? background }
    var muted: NSColor { foreground.withAlphaComponent(0.55) }

    static let ansiKeys = ["Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]
    static let defaultAnsi = ["#000000", "#cd3131", "#0dbc79", "#e5e510", "#2472c8", "#bc3fbc", "#11a8cd", "#e5e5e5",
                              "#666666", "#f14c4c", "#23d18b", "#f5f543", "#3b8eea", "#d670d6", "#29b8db", "#e5e5e5"]

    /// Builds a theme from a VS Code `colors` dictionary.
    init(id: String, name: String, colors c: [String: String]) {
        func color(_ keys: String...) -> NSColor? {
            for k in keys { if let v = c[k], let col = NSColor(hex: v) { return col } }
            return nil
        }
        self.id = id
        self.name = name
        background = color("terminal.background", "editor.background", "panel.background") ?? NSColor(white: 0.09, alpha: 1)
        foreground = color("terminal.foreground", "editor.foreground", "foreground") ?? NSColor(white: 0.9, alpha: 1)
        let names = Theme.ansiKeys.map { "terminal.ansi" + $0 } + Theme.ansiKeys.map { "terminal.ansiBright" + $0 }
        ansi = names.enumerated().map { i, key in color(key) ?? NSColor(hex: Theme.defaultAnsi[i])! }
        cursor = color("terminalCursor.foreground", "editorCursor.foreground") ?? foreground
        selection = color("terminal.selectionBackground", "editor.selectionBackground") ?? foreground.withAlphaComponent(0.25)
        accent = color("focusBorder", "button.background", "activityBarBadge.background") ?? ansi[4]
        // Some themes leave the background transparent: lay it over black or white.
        if background.alphaComponent < 1 {
            background = (isDark ? NSColor.black : .white).blended(withFraction: background.alphaComponent, of: background.withAlphaComponent(1))!
        }
    }

    func termColor(_ c: NSColor) -> SwiftTerm.Color {
        let s = c.usingColorSpace(.sRGB) ?? c
        return SwiftTerm.Color(red: UInt16(s.redComponent * 65535), green: UInt16(s.greenComponent * 65535), blue: UInt16(s.blueComponent * 65535))
    }
}

// MARK: loading

enum ThemeSource: String { case builtIn = "Built-in", vscode = "VS Code Extensions", user = "My Themes" }

struct ThemeLibrary {
    static let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/geminal/themes")
    static let extensionFolders = [".vscode/extensions", ".cursor/extensions", ".antigravity/extensions",
                                   ".windsurf/extensions", ".vscode-oss/extensions"]
        .map { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent($0) }

    var groups: [(ThemeSource, [Theme])] = []
    var all: [Theme] { groups.flatMap { $0.1 } }

    static func load() -> ThemeLibrary {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var lib = ThemeLibrary()
        lib.groups.append((.builtIn, BuiltInThemes.all))
        let ext = loadExtensions()
        if !ext.isEmpty { lib.groups.append((.vscode, ext)) }
        let user = loadFolder()
        if !user.isEmpty { lib.groups.append((.user, user)) }
        return lib
    }

    /// Any VS Code theme .json dropped in ~/.config/geminal/themes.
    private static func loadFolder() -> [Theme] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { ["json", "jsonc"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let colors = readColors(url) else { return nil }
                let name = (readJSON(url)?["name"] as? String) ?? url.deletingPathExtension().lastPathComponent
                return Theme(id: "user:" + url.lastPathComponent, name: name, colors: colors)
            }
    }

    /// Color themes contributed by installed VS Code-family extensions.
    private static func loadExtensions() -> [Theme] {
        var out: [Theme] = []
        for root in extensionFolders {
            let exts = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for ext in exts {
                guard let pkg = readJSON(ext.appendingPathComponent("package.json")),
                      let contributes = pkg["contributes"] as? [String: Any],
                      let themes = contributes["themes"] as? [[String: Any]] else { continue }
                for t in themes {
                    guard let path = t["path"] as? String else { continue }
                    let url = ext.appendingPathComponent(path).standardizedFileURL
                    guard let colors = readColors(url) else { continue }
                    let label = (t["label"] as? String) ?? (t["id"] as? String) ?? url.deletingPathExtension().lastPathComponent
                    out.append(Theme(id: "vscode:" + url.path, name: label, colors: colors))
                }
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.name).inserted }.sorted { $0.name < $1.name }
    }

    /// The `colors` of a theme file, following `include` to a parent theme.
    private static func readColors(_ url: URL, depth: Int = 0) -> [String: String]? {
        guard depth < 4, let json = readJSON(url) else { return nil }
        var colors: [String: String] = [:]
        if let include = json["include"] as? String,
           let parent = readColors(url.deletingLastPathComponent().appendingPathComponent(include), depth: depth + 1) {
            colors = parent
        }
        for (k, v) in (json["colors"] as? [String: Any]) ?? [:] { if let s = v as? String { colors[k] = s } }
        return colors.isEmpty ? nil : colors
    }

    /// Reads JSON with comments and trailing commas, as VS Code allows.
    static func readJSON(_ url: URL) -> [String: Any]? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var out = "", inString = false, escaped = false
        var chars = Array(text.unicodeScalars)[...]
        while let ch = chars.first {
            chars = chars.dropFirst()
            if inString {
                out.unicodeScalars.append(ch)
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; out.unicodeScalars.append(ch); continue }
            if ch == "/", let next = chars.first {
                if next == "/" { while let c = chars.first, c != "\n" { chars = chars.dropFirst() }; continue }
                if next == "*" {
                    chars = chars.dropFirst()
                    while let c = chars.first { chars = chars.dropFirst(); if c == "*", chars.first == "/" { chars = chars.dropFirst(); break } }
                    continue
                }
            }
            out.unicodeScalars.append(ch)
        }
        let cleaned = out.replacingOccurrences(of: #",(\s*[}\]])"#, with: "$1", options: .regularExpression)
        guard let data = cleaned.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

// MARK: helpers

extension NSColor {
    /// #rgb, #rgba, #rrggbb or #rrggbbaa.
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("#") else { return nil }
        s.removeFirst()
        if s.count == 3 || s.count == 4 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let r = CGFloat((v >> (hasAlpha ? 24 : 16)) & 0xff) / 255
        let g = CGFloat((v >> (hasAlpha ? 16 : 8)) & 0xff) / 255
        let b = CGFloat((v >> (hasAlpha ? 8 : 0)) & 0xff) / 255
        let a = hasAlpha ? CGFloat(v & 0xff) / 255 : 1
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }

    var luminance: CGFloat {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }
}

// MARK: built-in community themes (terminal palettes as published by each theme)

enum BuiltInThemes {
    /// Used until the user picks a theme.
    static var standard: Theme { all.first { $0.name == "Tokyo Night" } ?? all[0] }
    private static func make(_ name: String, bg: String, fg: String, cursor: String, selection: String, accent: String,
                             _ ansi: [String]) -> Theme {
        var c: [String: String] = ["terminal.background": bg, "terminal.foreground": fg, "terminalCursor.foreground": cursor,
                                   "terminal.selectionBackground": selection, "focusBorder": accent]
        let keys = Theme.ansiKeys.map { "terminal.ansi" + $0 } + Theme.ansiKeys.map { "terminal.ansiBright" + $0 }
        for (k, v) in zip(keys, ansi) { c[k] = v }
        return Theme(id: "builtin:" + name, name: name, colors: c)
    }

    static let all: [Theme] = [
        make("Geminal Dark", bg: "#171717", fg: "#e6e6e6", cursor: "#e6e6e6", selection: "#3a3d41", accent: "#0a84ff", Theme.defaultAnsi),
        make("Dracula", bg: "#282a36", fg: "#f8f8f2", cursor: "#f8f8f2", selection: "#44475a", accent: "#bd93f9",
             ["#21222c", "#ff5555", "#50fa7b", "#f1fa8c", "#bd93f9", "#ff79c6", "#8be9fd", "#f8f8f2",
              "#6272a4", "#ff6e6e", "#69ff94", "#ffffa5", "#d6acff", "#ff92df", "#a4ffff", "#ffffff"]),
        make("One Dark Pro", bg: "#282c34", fg: "#abb2bf", cursor: "#528bff", selection: "#3e4451", accent: "#61afef",
             ["#3f4451", "#e05561", "#8cc265", "#d18f52", "#4aa5f0", "#c162de", "#42b3c2", "#d7dae0",
              "#4f5666", "#ff616e", "#a5e075", "#f0a45d", "#4dc4ff", "#de73ff", "#4cd1e0", "#e6e6e6"]),
        make("Tokyo Night", bg: "#1a1b26", fg: "#c0caf5", cursor: "#c0caf5", selection: "#283457", accent: "#7aa2f7",
             ["#363b54", "#f7768e", "#73daca", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#787c99",
              "#414868", "#f7768e", "#73daca", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#acb0d0"]),
        make("Catppuccin Mocha", bg: "#1e1e2e", fg: "#cdd6f4", cursor: "#f5e0dc", selection: "#45475a", accent: "#cba6f7",
             ["#45475a", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de",
              "#585b70", "#f37799", "#89d88b", "#ebd391", "#74a8fc", "#f2aede", "#6bd7ca", "#a6adc8"]),
        make("Nord", bg: "#2e3440", fg: "#d8dee9", cursor: "#d8dee9", selection: "#434c5e", accent: "#88c0d0",
             ["#3b4252", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#88c0d0", "#e5e9f0",
              "#4c566a", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#8fbcbb", "#eceff4"]),
        make("Gruvbox Dark", bg: "#282828", fg: "#ebdbb2", cursor: "#ebdbb2", selection: "#504945", accent: "#fabd2f",
             ["#282828", "#cc241d", "#98971a", "#d79921", "#458588", "#b16286", "#689d6a", "#a89984",
              "#928374", "#fb4934", "#b8bb26", "#fabd2f", "#83a598", "#d3869b", "#8ec07c", "#ebdbb2"]),
        make("Solarized Dark", bg: "#002b36", fg: "#839496", cursor: "#839496", selection: "#073642", accent: "#268bd2",
             ["#073642", "#dc322f", "#859900", "#b58900", "#268bd2", "#d33682", "#2aa198", "#eee8d5",
              "#002b36", "#cb4b16", "#586e75", "#657b83", "#839496", "#6c71c4", "#93a1a1", "#fdf6e3"]),
        make("GitHub Dark", bg: "#0d1117", fg: "#e6edf3", cursor: "#2f81f7", selection: "#264f78", accent: "#1f6feb",
             ["#484f58", "#ff7b72", "#3fb950", "#d29922", "#58a6ff", "#bc8cff", "#39c5cf", "#b1bac4",
              "#6e7681", "#ffa198", "#56d364", "#e3b341", "#79c0ff", "#d2a8ff", "#56d4dd", "#ffffff"]),
        make("Monokai", bg: "#272822", fg: "#f8f8f2", cursor: "#f8f8f0", selection: "#49483e", accent: "#a6e22e",
             ["#333333", "#c4265e", "#86b42b", "#b3b42b", "#6a7ec8", "#8c6bc8", "#56adbc", "#e3e3dd",
              "#666666", "#f92672", "#a6e22e", "#e2e22e", "#819aff", "#ae81ff", "#66d9ef", "#f8f8f2"]),
        make("Night Owl", bg: "#011627", fg: "#d6deeb", cursor: "#80a4c2", selection: "#1d3b53", accent: "#7e57c2",
             ["#011627", "#ef5350", "#22da6e", "#c5e478", "#82aaff", "#c792ea", "#21c7a8", "#ffffff",
              "#575656", "#ef5350", "#22da6e", "#ffeb95", "#82aaff", "#c792ea", "#7fdbca", "#ffffff"]),
        make("GitHub Light", bg: "#ffffff", fg: "#1f2328", cursor: "#0969da", selection: "#b6e3ff", accent: "#0969da",
             ["#24292f", "#cf222e", "#116329", "#4d2d00", "#0969da", "#8250df", "#1b7c83", "#6e7781",
              "#57606a", "#a40e26", "#1a7f37", "#633c01", "#218bff", "#a475f9", "#3192aa", "#8c959f"]),
    ]
}

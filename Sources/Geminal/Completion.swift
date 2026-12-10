import AppKit

// MARK: - Model

enum CompletionKind: Equatable {
    case command, alias, function, builtin, history, folder, file, subcommand, option
    case value(String)   // from a generator, e.g. "git-branches"

    var symbol: String {
        switch self {
        case .command: "terminal"
        case .alias: "arrow.turn.down.right"
        case .function: "function"
        case .builtin: "shippingbox"
        case .history: "clock.arrow.circlepath"
        case .folder: "folder"
        case .file: "doc"
        case .subcommand: "chevron.right"
        case .option: "flag"
        case .value(let g): Generators.symbol(g)
        }
    }
}

struct Completion {
    var text: String            // what ends up on the command line
    var display: String         // what the menu shows
    var kind: CompletionKind
    var replacesLine = false    // history entries replace the whole line
    var note: String? = nil     // a description known up front
    var detail: String? {
        if let note { return note }
        switch kind {
        case .command, .builtin: return ManDescriptions.shared.description(for: text)
        case .alias: return "alias"
        case .function: return "function"
        default: return nil
        }
    }
}

/// What the shell reported about the line being edited.
struct ShellLine {
    var buffer: String
    var cursor: Int
    var pwd: String
}

// MARK: - Commands

/// Every command the shell can run: executables on its PATH, plus its aliases, functions and builtins.
final class CommandIndex {
    static let shared = CommandIndex()
    private(set) var kinds: [String: CompletionKind] = [:]
    private var executables = Set<String>()
    private var shell: [String: CompletionKind] = [:]
    private var indexedPath: String?
    var path: String { indexedPath ?? ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin" }

    func update(path: String, aliases: [String], functions: [String], builtins: [String]) {
        shell = [:]
        for b in builtins { shell[b] = .builtin }
        for f in functions { shell[f] = .function }
        for a in aliases { shell[a] = .alias }
        merge()
        guard path != indexedPath else { return }
        indexedPath = path
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.scan(path)
            DispatchQueue.main.async { self.executables = found; self.merge() }
        }
    }

    /// Indexes a PATH right away (used by the test hook).
    func indexNow(path: String) { indexedPath = path; executables = Self.scan(path); merge() }

    private func merge() {
        var all: [String: CompletionKind] = [:]
        for e in executables { all[e] = .command }
        for (k, v) in shell { all[k] = v }
        kinds = all
    }

    private static func scan(_ path: String) -> Set<String> {
        var out = Set<String>()
        let fm = FileManager.default
        for dir in path.split(separator: ":").map(String.init) where !dir.isEmpty {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") {
                if fm.isExecutableFile(atPath: dir + "/" + name) { out.insert(name) }
            }
        }
        return out
    }
}

// MARK: - History

/// The user's zsh history: how often each line and each command was run.
final class HistoryIndex {
    static let shared = HistoryIndex()
    private(set) var commandCount: [String: Int] = [:]
    private(set) var pairCount: [String: Int] = [:]   // "git commit" → times run
    private var lineCount: [String: Int] = [:]
    private var lastUse: [String: Int] = [:]
    private var tick = 0
    private var loaded: String?

    func load(file: String) {
        guard !file.isEmpty, file != loaded else { return }
        loaded = file
        DispatchQueue.global(qos: .utility).async {
            guard let data = FileManager.default.contents(atPath: file) else { return }
            let lines = Self.parse(data)
            DispatchQueue.main.async { lines.forEach { self.add($0) } }
        }
    }

    func add(_ line: String) {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, !line.contains("\u{1e}") else { return }
        tick += 1
        lineCount[line, default: 0] += 1
        lastUse[line] = tick
        let words = line.split(separator: " ", maxSplits: 2)
        if let first = words.first { commandCount[String(first), default: 0] += 1 }
        if words.count > 1 { pairCount[words[0] + " " + words[1], default: 0] += 1 }
    }

    /// Past lines that start with what is typed, most used first.
    func lines(prefix: String, limit: Int) -> [String] {
        lineCount.keys.filter { $0.count > prefix.count && $0.hasPrefix(prefix) }
            .sorted { (lineCount[$0]!, lastUse[$0]!) > (lineCount[$1]!, lastUse[$1]!) }
            .prefix(limit).map { $0 }
    }

    /// zsh history: ": <time>:<duration>;<command>" lines, with zsh's byte escaping (0x83 marks a changed byte).
    private static func parse(_ data: Data) -> [String] {
        var bytes = [UInt8]()
        bytes.reserveCapacity(data.count)
        var meta = false
        for b in data {
            if meta { bytes.append(b ^ 32); meta = false } else if b == 0x83 { meta = true } else { bytes.append(b) }
        }
        var out: [String] = []
        var continued = false
        for raw in String(decoding: bytes, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
            var line = Substring(raw)
            if continued { continued = line.hasSuffix("\\"); continue }   // multi-line commands are skipped
            if line.hasPrefix(": "), let semi = line.firstIndex(of: ";") { line = line[line.index(after: semi)...] }
            if line.hasSuffix("\\") { continued = true; continue }
            out.append(String(line))
        }
        return out
    }
}

// MARK: - Descriptions

/// One-line descriptions from the man pages on this Mac, read lazily and cached.
final class ManDescriptions {
    static let shared = ManDescriptions()
    var onUpdate: (() -> Void)?
    private var pages: [String: String]?
    private var cache: [String: String] = [:]
    private var missing = Set<String>()
    private var pending = Set<String>()
    private let queue = DispatchQueue(label: "geminal.man", qos: .utility)

    private static let builtins: [String: String] = [
        "cd": "Change the current directory", "pwd": "Print the current directory", "echo": "Write arguments to the output",
        "print": "Write arguments to the output", "printf": "Format and print data", "export": "Set an environment variable",
        "source": "Run commands from a file in this shell", ".": "Run commands from a file in this shell",
        "alias": "Define or list aliases", "unalias": "Remove aliases", "exit": "Exit the shell", "history": "List past commands",
        "type": "Show how a name would be interpreted", "which": "Locate a command", "where": "Show every place a command is found",
        "unset": "Remove variables or functions", "set": "Set shell options or positional parameters", "read": "Read a line of input",
        "eval": "Run arguments as a command", "exec": "Replace the shell with a command", "jobs": "List background jobs",
        "fg": "Bring a job to the foreground", "bg": "Resume a job in the background", "kill": "Send a signal to a process",
        "wait": "Wait for jobs to finish", "test": "Evaluate a condition", "true": "Do nothing, successfully", "false": "Do nothing, unsuccessfully",
        "time": "Time a command", "ulimit": "Show or set resource limits", "umask": "Show or set the file mode mask",
        "setopt": "Turn shell options on", "unsetopt": "Turn shell options off", "autoload": "Load a function when first used",
        "bindkey": "Show or change key bindings", "rehash": "Refresh the command table", "hash": "Remember command locations",
        "dirs": "List the directory stack", "pushd": "Push a directory onto the stack", "popd": "Pop a directory from the stack",
        "disown": "Detach a job from the shell", "local": "Declare a local variable", "typeset": "Declare variables",
        "declare": "Declare variables", "functions": "List functions", "fc": "Edit or rerun past commands", "r": "Rerun the last command",
        "noglob": "Run a command without filename expansion", "zle": "Use the line editor", "zmodload": "Load zsh modules",
        "emulate": "Emulate another shell", "let": "Evaluate arithmetic", "shift": "Shift positional parameters",
        "return": "Return from a function", "break": "Leave a loop", "continue": "Skip to the next loop", "trap": "Run a command on a signal",
        "compdef": "Define completion for a command", "builtin": "Run a shell builtin", "command": "Run a command, not a function",
    ]

    func description(for name: String) -> String? {
        if let d = Self.builtins[name] { return d }
        if let d = cache[name] { return d }
        if missing.contains(name) || pending.contains(name) { return nil }
        pending.insert(name)
        queue.async {
            if self.pages == nil { self.pages = Self.indexPages() }
            let text = self.pages?[name].flatMap(Self.read)
            DispatchQueue.main.async {
                self.pending.remove(name)
                if let text { self.cache[name] = text } else { self.missing.insert(name) }
                self.onUpdate?()
            }
        }
        return nil
    }

    /// Name → file for sections 1 and 8 of every man directory.
    private static func indexPages() -> [String: String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/manpath")
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        let dirs = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").map(String.init)
        var out: [String: String] = [:]
        for dir in dirs.reversed() {   // earlier directories win
            for section in ["man8", "man1"] {
                let d = dir + "/" + section
                for file in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] {
                    var name = file.hasSuffix(".gz") ? String(file.dropLast(3)) : file
                    if let dot = name.lastIndex(of: ".") { name = String(name[..<dot]) }
                    out[name] = d + "/" + file
                }
            }
        }
        return out
    }

    /// The source of a command's man page (for its option list).
    func pageText(_ name: String) -> String? {
        let path = queue.sync { () -> String? in
            if pages == nil { pages = Self.indexPages() }
            return pages?[name]
        }
        return path.flatMap(Self.rawText)
    }

    private static func rawText(_ path: String) -> String? {
        var data: Data?
        if path.hasSuffix(".gz") {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            p.arguments = ["-dc", path]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            try? p.run()
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
        } else {
            data = FileManager.default.contents(atPath: path)
        }
        return data.map { String(decoding: $0, as: UTF8.self) }
    }

    private static func read(_ path: String) -> String? {
        guard let text = rawText(path) else { return nil }
        let lines = String(text.prefix(20000)).split(separator: "\n").map(String.init)
        // mdoc pages: ".Nd description"
        if let nd = lines.first(where: { $0.hasPrefix(".Nd ") }) { return clean(String(nd.dropFirst(4))) }
        // man pages: ".SH NAME" then "name \- description"
        guard let i = lines.firstIndex(where: { $0.uppercased().hasPrefix(".SH") && $0.uppercased().contains("NAME") }) else { return nil }
        for line in lines[(i + 1)...].prefix(6) where !line.hasPrefix(".") && !line.isEmpty {
            for sep in ["\\-", " - ", "\\(em"] {
                if let r = line.range(of: sep) { return clean(String(line[r.upperBound...])) }
            }
        }
        return nil
    }

    static func clean(_ s: String) -> String? {
        var t = s
        for (a, b) in [("\\fB", ""), ("\\fI", ""), ("\\fR", ""), ("\\fP", ""), ("\\-", "-"), ("\\(em", "—"), ("\\(en", "–"),
                       ("\\&", ""), ("\\e", "\\"), ("\\ ", " "), ("\"", "")] { t = t.replacingOccurrences(of: a, with: b) }
        t = t.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

// MARK: - Engine

enum CompletionEngine {
    /// Words after which the next word is a command again.
    private static let commandStarters: Set<String> = ["|", "||", "&&", ";", "&", "sudo", "time", "nohup", "exec", "command",
                                                       "builtin", "then", "do", "else", "xargs", "!", "env", "watch"]
    private static let dirsOnly: Set<String> = ["cd", "pushd", "rmdir"]

    /// Suggestions for the word at the cursor. `word` is what the suggestions replace.
    static func suggest(_ line: ShellLine, limit: Int = 10) -> (word: String, items: [Completion])? {
        let chars = Array(line.buffer)
        guard line.cursor <= chars.count else { return nil }
        if line.cursor < chars.count, !chars[line.cursor].isWhitespace { return nil }   // cursor inside a word
        let before = String(chars[..<line.cursor])

        // The word being typed: from the last unescaped space.
        var start = before.endIndex
        while start > before.startIndex {
            let prev = before.index(before: start)
            if before[prev].isWhitespace, prev == before.startIndex || before[before.index(before: prev)] != "\\" { break }
            start = prev
        }
        let word = String(before[start...])
        let tokens = before[..<start].split(whereSeparator: \.isWhitespace).map(String.init)
        let segment = Array(tokens.split(whereSeparator: { ["|", "||", "&&", ";", "&"].contains($0) }).last ?? [])
        let isCommand = tokens.isEmpty || commandStarters.contains(tokens.last!) || tokens.last!.hasSuffix(";")
        let program = segment.first(where: { !commandStarters.contains($0) }) ?? ""

        var items: [Completion] = []

        // Lines run before that begin the same way.
        if line.cursor == chars.count, before.trimmingCharacters(in: .whitespaces).count >= 2 {
            items += HistoryIndex.shared.lines(prefix: before, limit: 3)
                .map { Completion(text: $0, display: $0, kind: .history, replacesLine: true) }
        }

        let args = Array(segment.drop(while: { commandStarters.contains($0) }))
        if isCommand && !word.isEmpty && !word.contains("/") {
            items += commands(prefix: word, limit: limit)
        } else if !isCommand, !word.contains("/"), let first = args.first {
            // A spec first, then zsh's own completion, then flags from man or --help.
            let spec = SpecLibrary.specs[first]
            var found = spec.map { fromSpec($0, args: args, word: word, pwd: line.pwd, limit: limit) } ?? []
            var zshKnows = false   // zsh answered and offered no files: don't list files either
            if found.isEmpty {
                (found, zshKnows) = fromZsh(lineBefore: String(before[..<start]), word: word, pwd: line.pwd, limit: limit)
            }
            if found.isEmpty, word.hasPrefix("-") { found = options([:], page: first, program: first, word: word, limit: limit) }
            items += found
            if spec == nil, !zshKnows, !word.hasPrefix("-"), !word.isEmpty || dirsOnly.contains(program) {
                items += paths(word: word, pwd: line.pwd, dirsOnly: dirsOnly.contains(program), limit: limit)
            }
        } else if word.contains("/") || !isCommand && (!word.isEmpty || dirsOnly.contains(program)) {
            items += paths(word: word, pwd: line.pwd, dirsOnly: !isCommand && dirsOnly.contains(program), limit: limit)
        }
        items = Array(items.prefix(limit))
        return items.isEmpty ? nil : (word, items)
    }

    /// Subcommands, options and argument values from a command's spec.
    private static func fromSpec(_ root: CommandSpec, args: [String], word: String, pwd: String, limit: Int) -> [Completion] {
        var node = root
        var path = [args[0]]
        for t in args.dropFirst() where !t.hasPrefix("-") {
            guard let next = node.subcommands[t] else { break }
            node = next
            path.append(t)
        }
        if word.hasPrefix("-") { return options(node.options, page: path.joined(separator: "-"), program: path[0], word: word, limit: limit) }

        var out: [Completion] = []
        let lower = word.lowercased()
        let used = HistoryIndex.shared.pairCount
        let key = path.joined(separator: " ")
        out += node.subcommands.keys.filter { $0 != word && $0.lowercased().hasPrefix(lower) }
            .sorted { (used[key + " " + $0] ?? 0, $1) > (used[key + " " + $1] ?? 0, $0) }
            .map { Completion(text: $0, display: $0, kind: .subcommand, note: node.subcommands[$0]?.description) }
        for kind in node.argKinds where out.count < limit {
            switch kind {
            case "none": break
            case "commands": if !word.isEmpty { out += commands(prefix: word, limit: limit) }
            case "files", "folders":
                if !word.isEmpty || kind == "folders" {
                    out += paths(word: word, pwd: pwd, dirsOnly: kind == "folders", limit: limit)
                }
            case let g where Generators.known.contains(g):
                out += Generators.values(g, pwd: pwd).filter { $0 != word && $0.lowercased().hasPrefix(lower) }.prefix(limit)
                    .map { Completion(text: escape($0), display: $0, kind: .value(g), note: valueLabel(g)) }
            default: break
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.text).inserted }
    }

    /// What zsh's own completion system offers here (files and folders are left to `paths`).
    private static func fromZsh(lineBefore: String, word: String, pwd: String, limit: Int) -> ([Completion], noFiles: Bool) {
        let query = lineBefore + (word.hasPrefix("-") ? "-" : "")
        guard let results = ZshCompletions.results(line: query, pwd: pwd) else { return ([], false) }
        let fm = FileManager.default
        func isFile(_ m: String) -> Bool {
            let plain = m.hasSuffix("/") ? String(m.dropLast()) : m
            return !m.hasPrefix("-") && fm.fileExists(atPath: plain.hasPrefix("/") ? plain : pwd + "/" + plain)
        }
        let sawFile = results.contains { isFile($0.0) }
        var out: [Completion] = []
        var seen = Set<String>()
        for (match, desc) in results where match != word && match.hasPrefix(word) && seen.insert(match).inserted {
            if isFile(match) { continue }
            out.append(Completion(text: escape(match), display: match, kind: match.hasPrefix("-") ? .option : .subcommand,
                                  note: desc.isEmpty ? nil : desc))
            if out.count >= limit { break }
        }
        return (out, !results.isEmpty && !sawFile)
    }

    private static func valueLabel(_ g: String) -> String {
        switch g {
        case "git-branches": "branch"
        case "git-remotes": "remote"
        case "git-tags": "tag"
        case "git-changed": "changed"
        case "npm-scripts": "script"
        case "make-targets": "target"
        case "ssh-hosts": "host"
        case "brew-installed": "installed"
        case "docker-containers": "container"
        case "docker-images": "image"
        default: ""
        }
    }

    /// Flags from the spec, then from the man page (`page` is like "git-commit").
    private static func options(_ spec: [String: String], page: String, program: String, word: String, limit: Int) -> [Completion] {
        var all = spec.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
        var known = Set(all.map(\.0))
        let man = ManOptions.options(for: page)
        all += (man ?? []).filter { !known.contains($0.0) }
        known.formUnion(all.map(\.0))
        if spec.isEmpty, page == program, let man, man.isEmpty {   // no man page: ask the tool itself
            all += (HelpOptions.options(for: program) ?? []).filter { !known.contains($0.0) }
        }
        let long = word.hasPrefix("--")
        let matches = all.filter { $0.0 != word && $0.0.hasPrefix(word) && (long || word.count > 1 || !$0.0.hasPrefix("--")) }
        return matches.prefix(limit).map {
            Completion(text: $0.0, display: $0.0, kind: .option, note: $0.1.isEmpty ? nil : $0.1)
        }
    }

    private static func commands(prefix: String, limit: Int) -> [Completion] {
        let kinds = CommandIndex.shared.kinds
        let used = HistoryIndex.shared.commandCount
        let lower = prefix.lowercased()
        let starts = kinds.keys.filter { $0 != prefix && $0.lowercased().hasPrefix(lower) }
        let ranked = starts.sorted {
            let (a, b) = (used[$0] ?? 0, used[$1] ?? 0)
            if a != b { return a > b }
            if $0.hasPrefix(prefix) != $1.hasPrefix(prefix) { return $0.hasPrefix(prefix) }
            return $0.count != $1.count ? $0.count < $1.count : $0 < $1
        }
        var names = Array(ranked.prefix(limit))
        if names.count < limit, prefix.count >= 2 {   // then names that contain it
            names += kinds.keys.filter { !$0.lowercased().hasPrefix(lower) && $0.lowercased().contains(lower) }
                .sorted { ($0.count, $0) < ($1.count, $1) }.prefix(limit - names.count)
        }
        return names.map { Completion(text: $0, display: $0, kind: kinds[$0] ?? .command) }
    }

    private static func paths(word: String, pwd: String, dirsOnly: Bool, limit: Int) -> [Completion] {
        let slash = word.lastIndex(of: "/")
        let dirPart = slash.map { String(word[...$0]) } ?? ""
        let namePrefix = (slash.map { String(word[word.index(after: $0)...]) } ?? word).replacingOccurrences(of: "\\", with: "")
        var dir = dirPart.replacingOccurrences(of: "\\", with: "")
        if dir.hasPrefix("~") { dir = NSHomeDirectory() + dir.dropFirst() }
        if !dir.hasPrefix("/") { dir = pwd + "/" + dir }
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        let lower = namePrefix.lowercased()
        let entries: [(String, Bool)] = names.compactMap { name in
            guard name.lowercased().hasPrefix(lower), namePrefix.hasPrefix(".") || !name.hasPrefix(".") else { return nil }
            var isDir: ObjCBool = false
            fm.fileExists(atPath: dir + "/" + name, isDirectory: &isDir)
            if dirsOnly && !isDir.boolValue { return nil }
            return (name, isDir.boolValue)
        }
        let sorted = entries.sorted { $0.1 != $1.1 ? $0.1 : $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        return sorted.prefix(limit).compactMap { name, isDir in
            let text = dirPart + escape(name) + (isDir ? "/" : "")
            guard text != word else { return nil }
            return Completion(text: text, display: name + (isDir ? "/" : ""), kind: isDir ? .folder : .file)
        }
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        for c in s { if " '\"()&;|<>$`!*?[]#~{}\\".contains(c) { out.append("\\") }; out.append(c) }
        return out
    }

    /// Bytes to type so the word becomes the completion.
    static func keystrokes(for c: Completion, replacing word: String) -> [UInt8] {
        var out: [UInt8] = []
        if c.replacesLine {
            out = [0x15] + Array(c.text.utf8)   // ^U clears the line
            return out
        }
        if c.text.hasPrefix(word) {
            out = Array(c.text.dropFirst(word.count).utf8)
        } else {
            out = Array(repeating: 0x7f, count: word.count) + Array(c.text.utf8)
        }
        if c.kind != .folder { out.append(0x20) }
        return out
    }
}

// MARK: - Menu

/// The drop-down under the cursor.
final class CompletionMenu: NSView {
    var onPick: ((Int) -> Void)?
    private(set) var items: [Completion] = []
    private(set) var selected = 0
    private var theme = BuiltInThemes.standard
    private let rowHeight: CGFloat = 22, pad: CGFloat = 4
    private let nameFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private let detailFont = NSFont.systemFont(ofSize: 11)

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ items: [Completion], theme: Theme) {
        self.items = items
        self.theme = theme
        selected = min(selected, items.count - 1)
        isHidden = false
        needsDisplay = true
    }

    func hide() { isHidden = true; items = []; selected = 0 }
    func move(_ step: Int) { guard !items.isEmpty else { return }; selected = (selected + step + items.count) % items.count; needsDisplay = true }
    func resetSelection() { selected = 0 }

    var preferredSize: NSSize {
        let nameWidth = items.map { ($0.display as NSString).size(withAttributes: [.font: nameFont]).width }.max() ?? 0
        let detailWidth = items.compactMap { $0.detail.map { ($0 as NSString).size(withAttributes: [.font: detailFont]).width } }.max() ?? 0
        let width = 30 + min(nameWidth, 360) + (detailWidth > 0 ? 20 + min(detailWidth, 280) : 0) + 12
        return NSSize(width: max(220, width), height: CGFloat(items.count) * rowHeight + pad * 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 0.5, dy: 0.5)
        let bg = theme.background.blended(withFraction: theme.isDark ? 0.08 : 0.04, of: theme.isDark ? .white : .black) ?? theme.background
        bg.setFill()
        NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
        theme.foreground.withAlphaComponent(0.15).setStroke()
        NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).stroke()

        for (i, item) in items.enumerated() {
            let row = NSRect(x: pad, y: pad + CGFloat(i) * rowHeight, width: bounds.width - pad * 2, height: rowHeight)
            let isSelected = i == selected
            if isSelected {
                theme.accent.withAlphaComponent(0.28).setFill()
                NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill()
            }
            if let icon = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .regular)) {
                let tinted = icon.tinted(isSelected ? theme.foreground : theme.muted)
                let s = tinted.size
                tinted.draw(in: NSRect(x: row.minX + 8 + (14 - s.width) / 2, y: row.midY - s.height / 2, width: s.width, height: s.height))
            }
            let nameAttrs: [NSAttributedString.Key: Any] = [.font: nameFont, .foregroundColor: theme.foreground]
            let nameSize = (item.display as NSString).size(withAttributes: nameAttrs)
            let nameRect = NSRect(x: row.minX + 30, y: row.midY - nameSize.height / 2, width: min(nameSize.width, 360), height: nameSize.height)
            (item.display as NSString).draw(with: nameRect, options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: nameAttrs)
            if let detail = item.detail {
                let attrs: [NSAttributedString.Key: Any] = [.font: detailFont, .foregroundColor: theme.muted]
                let size = (detail as NSString).size(withAttributes: attrs)
                let x = nameRect.maxX + 20
                let rect = NSRect(x: x, y: row.midY - size.height / 2, width: max(0, row.maxX - 8 - x), height: size.height)
                (detail as NSString).draw(with: rect, options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: attrs)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = Int((p.y - pad) / rowHeight)
        if items.indices.contains(i) { onPick?(i) }
    }
}

extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { r in
            self.draw(in: r)
            color.set()
            r.fill(using: .sourceAtop)
            return true
        }
    }
}

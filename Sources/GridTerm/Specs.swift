import Foundation

// MARK: - Command specs

/// What a command (or subcommand) accepts. Loaded from completions.json in the app,
/// then ~/.config/gridterm/completions/*.json, which win.
final class CommandSpec {
    var description: String?
    var subcommands: [String: CommandSpec] = [:]
    var options: [String: String] = [:]
    var args: [String]?   // nil: none when there are subcommands, files otherwise

    init(_ json: [String: Any]) {
        description = json["description"] as? String
        for (k, v) in (json["subcommands"] as? [String: Any]) ?? [:] {
            subcommands[k] = CommandSpec((v as? [String: Any]) ?? [:])
        }
        options = (json["options"] as? [String: String]) ?? [:]
        if let s = json["args"] as? String { args = [s] } else if let a = json["args"] as? [String] { args = a }
    }

    var argKinds: [String] { args ?? (subcommands.isEmpty ? ["files"] : ["none"]) }
}

enum SpecLibrary {
    static let userFolder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/gridterm/completions")
    private(set) static var specs: [String: CommandSpec] = load()

    static func reload() { specs = load() }

    private static func load() -> [String: CommandSpec] {
        var out: [String: CommandSpec] = [:]
        var files: [URL] = []
        if let bundled = Bundle.main.url(forResource: "completions", withExtension: "json") { files.append(bundled) }
        let user = (try? FileManager.default.contentsOfDirectory(at: userFolder, includingPropertiesForKeys: nil)) ?? []
        files += user.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            guard let json = ThemeLibrary.readJSON(file) else { continue }
            for (name, value) in json where !name.hasPrefix("_") {
                if let node = value as? [String: Any] { out[name] = CommandSpec(node) }
            }
        }
        return out
    }
}

// MARK: - Generators

/// Suggestions that depend on where you are: git branches, package.json scripts, Makefile targets…
/// They run in the background and are cached briefly; `onUpdate` fires when new ones arrive.
enum Generators {
    static var onUpdate: (() -> Void)?
    private static var cache: [String: (time: Date, values: [String])] = [:]
    private static var running = Set<String>()
    private static let queue = DispatchQueue(label: "gridterm.generators", qos: .userInitiated, attributes: .concurrent)

    static let known: Set<String> = ["git-branches", "git-remotes", "git-tags", "git-changed", "npm-scripts", "make-targets",
                                     "ssh-hosts", "brew-installed", "docker-containers", "docker-images"]

    static func symbol(_ name: String) -> String {
        switch name {
        case "git-branches": "arrow.triangle.branch"
        case "git-remotes": "network"
        case "git-tags": "tag"
        case "git-changed": "pencil"
        case "npm-scripts": "play"
        case "make-targets": "target"
        case "ssh-hosts": "server.rack"
        case "brew-installed": "shippingbox"
        default: "cube"
        }
    }

    /// Cached values now; starts a refresh when they are missing or stale.
    static func values(_ name: String, pwd: String) -> [String] {
        let key = name + "|" + pwd
        let ttl: TimeInterval = name.hasPrefix("brew") ? 120 : 4
        let cached = cache[key]
        if (cached == nil || Date().timeIntervalSince(cached!.time) > ttl), !running.contains(key) {
            running.insert(key)
            queue.async {
                let values = compute(name, pwd: pwd)
                DispatchQueue.main.async {
                    running.remove(key)
                    let changed = cache[key]?.values != values
                    cache[key] = (Date(), values)
                    if changed { onUpdate?() }
                }
            }
        }
        return cached?.values ?? []
    }

    private static func compute(_ name: String, pwd: String) -> [String] {
        switch name {
        case "git-branches": return lines(run("git", ["branch", "-a", "--format=%(refname:short)"], in: pwd))
                .filter { !$0.hasSuffix("/HEAD") && $0 != "origin" }
        case "git-remotes": return lines(run("git", ["remote"], in: pwd))
        case "git-tags": return lines(run("git", ["tag", "--sort=-creatordate"], in: pwd))
        case "git-changed": return lines(run("git", ["status", "--porcelain"], in: pwd)).compactMap { l in
                l.count > 3 ? String(l.dropFirst(3)).components(separatedBy: " -> ").last : nil }
        case "npm-scripts":
            guard let json = ThemeLibrary.readJSON(URL(fileURLWithPath: pwd + "/package.json")),
                  let scripts = json["scripts"] as? [String: Any] else { return [] }
            return scripts.keys.sorted()
        case "make-targets":
            guard let text = try? String(contentsOfFile: pwd + "/Makefile", encoding: .utf8) else { return [] }
            return text.split(separator: "\n").compactMap { line -> String? in
                guard let colon = line.firstIndex(of: ":"), !line.hasPrefix("\t"), !line.hasPrefix("."),
                      line[line.index(after: colon)...].first != "=" else { return nil }
                let name = line[..<colon].trimmingCharacters(in: .whitespaces)
                return name.range(of: #"^[A-Za-z0-9_./-]+$"#, options: .regularExpression) != nil ? name : nil
            }
        case "ssh-hosts":
            let text = (try? String(contentsOfFile: NSHomeDirectory() + "/.ssh/config", encoding: .utf8)) ?? ""
            return text.split(separator: "\n").flatMap { line -> [String] in
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard parts.first?.lowercased() == "host" else { return [] }
                return parts.dropFirst().map(String.init).filter { !$0.contains("*") && !$0.contains("?") }
            }
        case "brew-installed": return lines(run("brew", ["list", "-1"], in: pwd))
        case "docker-containers": return lines(run("docker", ["ps", "--format", "{{.Names}}"], in: pwd))
        case "docker-images": return lines(run("docker", ["images", "--format", "{{.Repository}}:{{.Tag}}"], in: pwd))
                .filter { !$0.contains("<none>") }
        default: return []
        }
    }

    private static func lines(_ s: String) -> [String] {
        s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Runs a tool from the shell's PATH in `dir`, giving up after two seconds.
    private static func run(_ tool: String, _ args: [String], in dir: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = [tool] + args
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = CommandIndex.shared.path
        env["GIT_OPTIONAL_LOCKS"] = "0"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: timer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : ""
    }
}

// MARK: - Options from man pages

/// Flags and their descriptions read from a man page's option list, for commands without a spec.
enum ManOptions {
    static var onUpdate: (() -> Void)?
    private static var cache: [String: [(String, String)]] = [:]
    private static var pending = Set<String>()
    private static let queue = DispatchQueue(label: "gridterm.manoptions", qos: .userInitiated)

    static func options(for page: String) -> [(String, String)]? {
        if let c = cache[page] { return c }
        guard !pending.contains(page) else { return nil }
        pending.insert(page)
        queue.async {
            let found = ManDescriptions.shared.pageText(page).map(parse) ?? []
            DispatchQueue.main.async {
                pending.remove(page)
                cache[page] = found
                if !found.isEmpty { onUpdate?() }
            }
        }
        return nil
    }

    static func parse(_ text: String) -> [(String, String)] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var out: [(String, String)] = []
        var seen = Set<String>()
        func add(_ flags: [String], _ desc: String) {
            for f in flags where seen.insert(f).inserted { out.append((f, desc)) }
        }
        /// The text under a flag, up to its first sentence. Inline macros (".Fl l", ".Ar file") are kept as words.
        func description(after i: Int) -> String {
            var words: [String] = []
            for line in lines[(i + 1)...].prefix(8) {
                if line.hasPrefix(".It") || line.hasPrefix(".TP") || line.hasPrefix(".IP") || line.hasPrefix(".Sh")
                    || line.hasPrefix(".SH") || line.hasPrefix(".El") || line.hasPrefix(".PP") || line.hasPrefix(".Pp") { break }
                if line.isEmpty || line.hasPrefix(".\\\"") { continue }
                var text = line
                if line.hasPrefix(".") {
                    let macro = line.split(separator: " ", maxSplits: 1)
                    guard macro.count == 2 else { continue }
                    text = String(macro[1]).replacingOccurrences(of: "Fl ", with: "-")
                        .replacingOccurrences(of: #" ?\b(Ar|Ql|Dq|Pq|Sq|Ns|No|Cm|Ev|Pa|Xr|Em|Li|Va|Op|Oo|Oc|Ic|Sy|Nm)\b ?"#,
                                              with: " ", options: .regularExpression)
                        .trimmingCharacters(in: .whitespaces)
                }
                if let c = ManDescriptions.clean(text) { words.append(words.isEmpty ? c : text) }
                if words.joined(separator: " ").count > 120 { break }
            }
            var all = words.joined(separator: " ")
            for (a, b) in [("\\fB", ""), ("\\fI", ""), ("\\fR", ""), ("\\fP", ""), ("\\-", "-"), ("\\&", "")] {
                all = all.replacingOccurrences(of: a, with: b)
            }
            if let dot = all.range(of: #"\.(\s|$)"#, options: .regularExpression) { all = String(all[..<dot.lowerBound]) }
            all = all.replacingOccurrences(of: #"\s+([,;:)])"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            return all.count > 90 ? String(all.prefix(88)) + "…" : all
        }
        for (i, line) in lines.enumerated() {
            if line.hasPrefix(".It Fl ") {
                // mdoc: ".It Fl l" is -l, ".It Fl \-color" or ".It Fl -color" is --color; "Fl a , Fl b" lists several
                let norm = line.replacingOccurrences(of: "Fl Fl ", with: "Fl -")
                let parts = norm.components(separatedBy: "Fl ").dropFirst().compactMap { part -> String? in
                    var name = part.split(separator: " ").first.map(String.init)?.replacingOccurrences(of: "\\", with: "") ?? ""
                    name = name.trimmingCharacters(in: CharacterSet(charactersIn: ",|"))
                    if let eq = name.firstIndex(of: "=") { name = String(name[..<eq]) }
                    return name.isEmpty ? nil : "-" + name
                }
                add(parts, description(after: i))
            } else if line.hasPrefix(".TP") || line.hasPrefix(".IP") && line.contains("\\-") {
                // man(7): the flag line follows .TP; for .IP it may be on the same line
                let flagLine = line.hasPrefix(".TP") ? (i + 1 < lines.count ? lines[i + 1] : "") : line
                let plain = flagLine.replacingOccurrences(of: "\\-", with: "-").replacingOccurrences(of: "\\fB", with: "")
                    .replacingOccurrences(of: "\\fR", with: "").replacingOccurrences(of: "\\fI", with: "").replacingOccurrences(of: "\\fP", with: "")
                let flags = plain.matches(of: #/(?:^|[\s,"])(--?[A-Za-z0-9][A-Za-z0-9-]*)/#).map { String($0.1) }
                if !flags.isEmpty { add(flags, description(after: line.hasPrefix(".TP") ? i + 1 : i)) }
            }
        }
        return out
    }
}

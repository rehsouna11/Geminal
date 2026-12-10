import AppKit

// English, left-to-right UI regardless of the system language.
UserDefaults.standard.set(["en"], forKey: "AppleLanguages")
UserDefaults.standard.set("en_US", forKey: "AppleLocale")

// Test hook: GEMINAL_SUGGEST="git ch" prints the suggestions for that line and exits.
if let typed = ProcessInfo.processInfo.environment["GEMINAL_SUGGEST"] {
    ShellIntegration.install()
    CommandIndex.shared.indexNow(path: ProcessInfo.processInfo.environment["PATH"] ?? "")
    let pwd = FileManager.default.currentDirectoryPath
    func show() {
        guard let (word, items) = CompletionEngine.suggest(ShellLine(buffer: typed, cursor: typed.count, pwd: pwd)) else { return print("(none)") }
        print("word: \"\(word)\"")
        for i in items { print("  \(i.kind)  \(i.display)  —  \(i.detail ?? "")") }
    }
    _ = CompletionEngine.suggest(ShellLine(buffer: typed, cursor: typed.count, pwd: pwd)).map { $0.items.map(\.detail) }
    for _ in 0..<4 {   // let background sources (man, zsh, --help) answer
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        _ = CompletionEngine.suggest(ShellLine(buffer: typed, cursor: typed.count, pwd: pwd)).map { $0.items.map(\.detail) }
    }
    show()
    exit(0)
}

Migration.fromGridTerm()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

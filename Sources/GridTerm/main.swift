import AppKit

// English, left-to-right UI regardless of the system language.
UserDefaults.standard.set(["en"], forKey: "AppleLanguages")
UserDefaults.standard.set("en_US", forKey: "AppleLocale")

// Test hook: GRIDTERM_SUGGEST="git ch" prints the suggestions for that line and exits.
if let typed = ProcessInfo.processInfo.environment["GRIDTERM_SUGGEST"] {
    CommandIndex.shared.indexNow(path: ProcessInfo.processInfo.environment["PATH"] ?? "")
    let pwd = FileManager.default.currentDirectoryPath
    func show() {
        guard let (word, items) = CompletionEngine.suggest(ShellLine(buffer: typed, cursor: typed.count, pwd: pwd)) else { return print("(none)") }
        print("word: \"\(word)\"")
        for i in items { print("  \(i.kind)  \(i.display)  —  \(i.detail ?? "")") }
    }
    _ = CompletionEngine.suggest(ShellLine(buffer: typed, cursor: typed.count, pwd: pwd)).map { $0.items.map(\.detail) }
    RunLoop.main.run(until: Date().addingTimeInterval(2))   // let man page descriptions load
    show()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

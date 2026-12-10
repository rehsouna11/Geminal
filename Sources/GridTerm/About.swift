import AppKit

/// Version shown in About, read from the app bundle that build.sh stamps.
enum AppVersion {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }

    /// CHANGELOG.md as styled text: version headings in bold, notes as bullets.
    static func changelog() -> NSAttributedString {
        let out = NSMutableAttributedString()
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return out }
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        let head: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.labelColor]
        var skipping = false   // notes under "Unreleased" are not in this build's version yet
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") { skipping = line == "## Unreleased" }
            if skipping { continue }
            if line.hasPrefix("## ") {
                if out.length > 0 { out.append(NSAttributedString(string: "\n", attributes: body)) }
                out.append(NSAttributedString(string: line.dropFirst(3) + "\n", attributes: head))
            } else if line.hasPrefix("- "), line.count > 2 {
                out.append(NSAttributedString(string: "•  " + line.dropFirst(2) + "\n", attributes: body))
            }
        }
        return out
    }

    static func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "GridTerm",
            .applicationVersion: version,
            .version: "Build \(build)",
            .credits: changelog(),
        ])
    }

    /// Opens About once after an update, so the new notes are seen.
    static func announceIfUpdated() {
        guard version != "dev", prefs.string(forKey: "lastVersion") != version else { return }
        let firstRun = prefs.string(forKey: "lastVersion") == nil
        prefs.set(version, forKey: "lastVersion")
        if !firstRun { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showAbout() } }
    }
}

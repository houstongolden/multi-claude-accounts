import AppKit
import Darwin

// Web link routing, shared by the controller and the background helper "Claude Accounts Links".
//
// An app cannot choose which browser its links open in: macOS sends every web link to the one
// default browser. So the helper can be made the default browser. It looks at which program opened
// the link. If that program is one of the accounts and the account has a browser of its own, the link
// goes there. Every other link goes straight to the browser that was the default before.

enum Routing {
    static let helperName = "Claude Accounts Links"
    static let ourBundlePrefix = "local.claudeaccounts"
    static let webProbe = URL(string: "https://example.com")!

    /// Folder (under ~/Library/Application Support) where each Chrome-family browser keeps its profiles.
    static let chromiumFolders: [String: String] = [
        "com.google.Chrome": "Google/Chrome",
        "com.google.Chrome.canary": "Google/Chrome Canary",
        "com.brave.Browser": "BraveSoftware/Brave-Browser",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.vivaldi.Vivaldi": "Vivaldi",
        "company.thebrowser.Browser": "Arc/User Data",
    ]

    struct Decision {
        var browser: URL
        var profileDir: String?
        var account: String?
        var opener: String
    }

    static func isOurs(_ app: URL) -> Bool {
        (Bundle(url: app)?.bundleIdentifier ?? "").hasPrefix(ourBundlePrefix)
    }

    static func loadSettings() -> LinkSettings? {
        guard let data = try? Data(contentsOf: Core.linksFile) else { return nil }
        return try? JSONDecoder().decode(LinkSettings.self, from: data)
    }

    static func save(_ settings: LinkSettings) throws {
        try FileManager.default.createDirectory(at: Core.supportDir, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: Core.linksFile, options: .atomic)
    }

    static func loadProfiles() -> [Profile] {
        guard let data = try? Data(contentsOf: Core.profilesFile) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Profile].self, from: data)) ?? []
    }

    /// The browser for links that do not belong to an account. Never one of our own apps.
    static func fallbackBrowser() -> URL {
        if let saved = loadSettings()?.fallbackBrowser, FileManager.default.fileExists(atPath: saved) {
            let url = URL(fileURLWithPath: saved)
            if !isOurs(url) { return url }
        }
        if let other = NSWorkspace.shared.urlsForApplications(toOpen: webProbe).first(where: { !isOurs($0) }) {
            return other
        }
        return URL(fileURLWithPath: "/Applications/Safari.app")
    }

    static func executablePath(ofPID pid: pid_t) -> String {
        guard pid > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    /// Works out where a link opened by process `pid` should go.
    static func decide(pid: pid_t) -> Decision {
        let opener = executablePath(ofPID: pid)
        for profile in loadProfiles() {
            // Any process inside the account's app counts, its helper processes included.
            let root = Core.appURL(forName: profile.name).resolvingSymlinksInPath().path + "/"
            guard !opener.isEmpty, opener.hasPrefix(root) else { continue }
            if let app = profile.browserApp, FileManager.default.fileExists(atPath: app) {
                return Decision(browser: URL(fileURLWithPath: app), profileDir: profile.browserProfile,
                                account: Core.displayName(for: profile.name), opener: opener)
            }
            return Decision(browser: fallbackBrowser(), profileDir: nil, account: Core.displayName(for: profile.name), opener: opener)
        }
        // The original Claude: a Chrome-family browser would open the link in whichever profile window
        // was used last, which may be an account's. Send it to links.json mainProfile, else the first profile.
        let usual = fallbackBrowser()
        if opener.hasPrefix(Core.sourceAppPath + "/"),
           let bundleID = Bundle(url: usual)?.bundleIdentifier, bundleID != "company.thebrowser.Browser",
           chromiumFolders[bundleID] != nil {
            return Decision(browser: usual, profileDir: loadSettings()?.mainProfile ?? "Default", account: "Claude", opener: opener)
        }
        return Decision(browser: usual, profileDir: nil, account: nil, opener: opener)
    }

    static func open(_ url: URL, with decision: Decision) {
        // Dedicated Canary receives an ordinary URL-open event even when already running.
        if let profileDir = decision.profileDir, Bundle(url: decision.browser)?.bundleIdentifier != "com.google.Chrome.canary" {
            // Chrome-family browsers pick the profile from this argument, also when already running.
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = ["-n", "-a", decision.browser.path, "--args", "--profile-directory=\(profileDir)", url.absoluteString]
            do {
                try task.run()
                return
            } catch {
                log("could not start \(decision.browser.lastPathComponent) with a profile: \(error.localizedDescription)")
            }
        }
        NSWorkspace.shared.open([url], withApplicationAt: decision.browser, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            log("could not open in \(decision.browser.lastPathComponent): \(error.localizedDescription)")
            // Last resort so a link is never swallowed.
            let safari = URL(fileURLWithPath: "/Applications/Safari.app")
            NSWorkspace.shared.open([url], withApplicationAt: safari, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }

    /// One line per routed link in ~/Library/Logs/Claude Accounts/links.log. Records the site, not the full address.
    static func log(_ line: String) {
        let dir = Core.home.appendingPathComponent("Library/Logs/Claude Accounts")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("links.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let data = "\(stamp) \(line)\n".data(using: .utf8) else { return }
        if let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size > 512_000 {
            try? FileManager.default.removeItem(at: file)
        }
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }

    /// Profiles of a Chrome-family browser as (folder, name shown in the browser). Empty for other browsers.
    static func chromiumProfiles(bundleID: String) -> [(dir: String, name: String)] {
        guard let folder = chromiumFolders[bundleID],
              let data = try? Data(contentsOf: Core.home.appendingPathComponent("Library/Application Support/\(folder)/Local State")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (root["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] else { return [] }
        return cache.map { (dir: $0.key, name: ($0.value["name"] as? String) ?? $0.key) }
            .sorted { $0.dir.localizedStandardCompare($1.dir) == .orderedAscending }
    }
}

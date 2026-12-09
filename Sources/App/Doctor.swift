import AppKit

/// `ClaudeAccounts --doctor`: prints the state of the install and of every account, for troubleshooting.
/// Read-only. Exits 0 when nothing looks wrong, 1 otherwise.
enum Doctor {
    static func run() -> Int32 {
        var problems = 0
        func problem(_ text: String) {
            problems += 1
            print("  PROBLEM: \(text)")
        }

        let fm = FileManager.default
        let installed = Core.version(ofApp: Core.sourceApp)
        print("Claude: \(installed.map { "version \($0) at \(Core.sourceAppPath)" } ?? "not found")")
        if installed == nil { problem("Claude Desktop is not installed at \(Core.sourceAppPath).") }

        let probe = URL(string: "claude://x")!
        let handlers = NSWorkspace.shared.urlsForApplications(toOpen: probe).map { $0.standardizedFileURL.path }
        print("claude:// links go to: \(NSWorkspace.shared.urlForApplication(toOpen: probe)?.path ?? "no app")")

        let webDefault = NSWorkspace.shared.urlForApplication(toOpen: Routing.webProbe)
        let routed = webDefault.map(Routing.isOurs) ?? false
        print("web links: \(routed ? "routed by Claude Accounts; links not from an account go to \(Routing.fallbackBrowser().path)" : "not routed (default browser is \(webDefault?.path ?? "none"))")")
        if routed, let webDefault, !fm.fileExists(atPath: webDefault.path) {
            problem("The link helper is the default browser but is missing. Reinstall Claude Accounts, or pick a default browser in System Settings.")
        }

        var profiles: [Profile] = []
        if let data = try? Data(contentsOf: Core.profilesFile) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode([Profile].self, from: data) {
                profiles = decoded
            } else {
                problem("The account list at \(Core.profilesFile.path) can't be read.")
            }
        }
        print("Accounts: \(profiles.count)")

        for profile in profiles {
            let wrapper = Core.appURL(forName: profile.name)
            let payload = Core.runtimeApp(in: wrapper)
            print("- \(Core.displayName(for: profile.name))  (id \(profile.id), color \(profile.colorHex))")
            guard fm.fileExists(atPath: wrapper.path) else {
                problem("Its app is missing: \(wrapper.path). Rename or recolor it in Claude Accounts to rebuild it.")
                continue
            }
            print("  app: \(wrapper.path)")
            print("  web links open in: \(Browsers.label(for: profile))\(routed ? "" : " (not in effect: link routing is off)")")
            if let browser = profile.browserApp, !fm.fileExists(atPath: browser) {
                problem("Its browser is no longer installed: \(browser). Pick another under Edit.")
            }
            if !fm.isExecutableFile(atPath: wrapper.appendingPathComponent("Contents/MacOS/launcher").path) {
                problem("The launcher inside the app is missing.")
            }
            if !fm.isExecutableFile(atPath: wrapper.appendingPathComponent("Contents/MacOS/Claude").path) {
                problem("The link to the inner copy of Claude is broken.")
            }

            let copyVersion = Core.version(ofApp: payload)
            print("  inner copy of Claude: \(copyVersion ?? "missing")")
            if copyVersion == nil {
                problem("The inner copy of Claude is missing. Opening the account recreates it.")
            } else if let installed, copyVersion != installed {
                print("  note: Claude was updated to \(installed); this account catches up the next time it is opened while closed.")
            }

            if copyVersion != nil {
                let check = Process()
                check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                check.arguments = ["--verify", payload.path]
                check.standardOutput = FileHandle.nullDevice
                check.standardError = FileHandle.nullDevice
                try? check.run()
                check.waitUntilExit()
                if check.terminationStatus == 0 {
                    print("  signature of the inner copy: valid")
                } else {
                    problem("The inner copy's signature does not verify, so macOS will refuse to start it. Delete \(payload.path) and open the account again.")
                }
            }

            let pids = Core.runningPIDs(wrapper: wrapper)
            print("  running: \(pids.isEmpty ? "no" : "yes (pid \(pids.map(String.init).joined(separator: ", ")))")")
            print("  data folder: \(Core.dataDir(id: profile.id).path)\(fm.fileExists(atPath: Core.dataDir(id: profile.id).path) ? "" : " (missing)")")
            if handlers.contains(payload.standardizedFileURL.path) {
                let selected = NSWorkspace.shared.urlForApplication(toOpen: probe)?.standardizedFileURL.path
                if selected == payload.standardizedFileURL.path {
                    problem("macOS sends claude:// links to the inner copy. Run: \"\(Core.lsregister)\" -u \"\(payload.path)\"")
                } else {
                    print("  note: macOS also lists the inner copy for claude:// links; the selected handler is the account app.")
                }
            }
        }

        print(problems == 0 ? "No problems found." : "\(problems) problem(s) found.")
        return problems == 0 ? 0 : 1
    }
}

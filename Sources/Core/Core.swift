import Foundation
import Darwin

// Shared by the controller app and by the small launcher inside every account app.
//
// How an account app is laid out (see README.md for why):
//
//   Claude Work.app/Contents/
//     Info.plist            copy of Claude's, with its own id, display name and icon
//     Resources/profile.json which data folder this account uses
//     MacOS/launcher        starts Claude with --user-data-dir=<this account's folder>
//     MacOS/Claude       -> Runtime/Claude.payload/Contents/MacOS/Claude   (symlink)
//     Frameworks         -> Runtime/Claude.payload/Contents/Frameworks     (symlink)
//     Resources/            symlinks to Claude's resources, plus AppIcon.icns
//     Runtime/Claude.payload    untouched copy-on-write copy of /Applications/Claude.app

struct Profile: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var colorHex: String
    var createdAt: Date = Date()
    /// Browser that opens this account's web links (path to the app). nil = the usual browser.
    var browserApp: String? = nil
    /// For Chrome-family browsers, the profile folder inside it ("Default", "Profile 1", …).
    var browserProfile: String? = nil
}

/// Written to links.json. Remembers the browser that was the default before link routing was turned on.
struct LinkSettings: Codable {
    var fallbackBrowser: String
    /// True once the user has turned link routing on. macOS can take the default browser away
    /// (an update, another browser), and this is how the app knows to say so.
    var wanted: Bool?
    /// Chrome-family profile folder for the original Claude's links ("Profile 2"). nil = "Default".
    var mainProfile: String?
}

/// Written to Contents/Resources/profile.json inside each account app (Contents/profile.json before). The launcher reads only this.
struct LaunchConfig: Codable {
    var id: String
    var displayName: String
    var dataDir: String
    var sourceApp: String
    var env: [String: String] = [:]
}

enum CoreError: LocalizedError {
    case claudeMissing
    case copyFailed(String)
    case badCopy

    var errorDescription: String? {
        switch self {
        case .claudeMissing: return "Claude isn't installed at /Applications/Claude.app."
        case .copyFailed(let why): return "Copying Claude failed: \(why)"
        case .badCopy: return "The copy of Claude came out incomplete, so the previous one was kept."
        }
    }
}

enum Core {
    static let sourceAppPath = "/Applications/Claude.app"
    static let mainBundleID = "com.anthropic.claudefordesktop"
    static let profileBundlePrefix = "local.claudeaccounts.profile."

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var supportDir: URL { home.appendingPathComponent("Library/Application Support/Claude Accounts") }
    static var profilesFile: URL { supportDir.appendingPathComponent("profiles.json") }
    static var linksFile: URL { supportDir.appendingPathComponent("links.json") }
    static var appsDir: URL { home.appendingPathComponent("Applications/Claude Accounts") }
    static var sourceApp: URL { URL(fileURLWithPath: sourceAppPath) }

    static func dataDir(id: String) -> URL {
        supportDir.appendingPathComponent("profiles/\(id)")
    }

    static func displayName(for name: String) -> String {
        let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.lowercased().hasPrefix("claude") ? clean : "Claude \(clean)"
    }

    static func appURL(forName name: String) -> URL {
        // An account app moved into /Applications (a standalone app there) wins over the managed folder.
        let standalone = URL(fileURLWithPath: "/Applications/\(displayName(for: name)).app")
        var isDir: ObjCBool = false
        if !isSymlink(standalone), FileManager.default.fileExists(atPath: standalone.path, isDirectory: &isDir), isDir.boolValue {
            return standalone
        }
        return appsDir.appendingPathComponent("\(displayName(for: name)).app")
    }

    static func runtimeApp(in wrapper: URL) -> URL {
        wrapper.appendingPathComponent("Contents/Runtime/Claude.payload")
    }

    static func version(ofApp app: URL) -> String? {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return short == build ? short : "\(short) (\(build))"
    }

    /// True when the installed Claude is a different version from the copy inside this account app.
    static func needsRuntimeSync(wrapper: URL, source: URL) -> Bool {
        guard let installed = version(ofApp: source) else { return false }
        return version(ofApp: runtimeApp(in: wrapper)) != installed
    }

    /// Replaces the account's copy of Claude with a fresh copy-on-write copy of the installed one.
    /// Only call while the account is not running.
    static func syncRuntime(wrapper: URL, source: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { throw CoreError.claudeMissing }
        let runtimeDir = wrapper.appendingPathComponent("Contents/Runtime")
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
        let fresh = runtimeDir.appendingPathComponent("Claude.incoming")
        try? fm.removeItem(at: fresh)

        // cp -c clones on APFS (instant, no extra disk) and falls back to a real copy elsewhere.
        let cp = Process()
        cp.executableURL = URL(fileURLWithPath: "/bin/cp")
        cp.arguments = ["-cRp", source.path, fresh.path]
        let errPipe = Pipe()
        cp.standardError = errPipe
        cp.standardOutput = FileHandle.nullDevice
        try cp.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        cp.waitUntilExit()
        guard cp.terminationStatus == 0 else {
            try? fm.removeItem(at: fresh)
            throw CoreError.copyFailed(String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "cp exited \(cp.terminationStatus)")
        }

        // Claude may have been mid-update while we copied: only swap in a copy that looks whole.
        let exe = fresh.appendingPathComponent("Contents/MacOS/Claude").path
        let asar = fresh.appendingPathComponent("Contents/Resources/app.asar").path
        guard fm.isExecutableFile(atPath: exe), fm.fileExists(atPath: asar), version(ofApp: fresh) != nil else {
            try? fm.removeItem(at: fresh)
            throw CoreError.badCopy
        }

        let live = runtimeApp(in: wrapper)
        try? fm.removeItem(at: live)
        try fm.moveItem(at: fresh, to: live)
    }

    /// Writes everything around the copy of Claude: Info.plist, the symlinks and the resources folder.
    static func writeSkeleton(wrapper: URL, id: String, displayName: String) throws {
        let fm = FileManager.default
        let contents = wrapper.appendingPathComponent("Contents")
        let runtimeContents = runtimeApp(in: wrapper).appendingPathComponent("Contents")
        let rel = "Runtime/Claude.payload/Contents"

        guard let info = NSMutableDictionary(contentsOf: runtimeContents.appendingPathComponent("Info.plist")) else {
            throw CoreError.claudeMissing
        }
        // CFBundleName must stay "Claude": Claude finds its helper programs by that name.
        info["CFBundleIdentifier"] = profileBundlePrefix + id
        info["CFBundleDisplayName"] = displayName
        info["CFBundleExecutable"] = "launcher"
        info["CFBundleURLTypes"] = [["CFBundleURLName": "Claude", "CFBundleURLSchemes": ["claude"]]]
        let resources = contents.appendingPathComponent("Resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        if fm.fileExists(atPath: resources.appendingPathComponent("AppIcon.icns").path) {
            info["CFBundleIconFile"] = "AppIcon"
            info.removeObject(forKey: "CFBundleIconName")
        }
        try info.write(to: contents.appendingPathComponent("Info.plist"))

        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try relink(contents.appendingPathComponent("MacOS/Claude"), to: "../\(rel)/MacOS/Claude")
        try relink(contents.appendingPathComponent("Frameworks"), to: "\(rel)/Frameworks")

        // Resources: drop our old links, then link every resource of the current copy.
        // Real files (AppIcon.icns) are ours and stay.
        for name in (try? fm.contentsOfDirectory(atPath: resources.path)) ?? [] {
            let item = resources.appendingPathComponent(name)
            if isSymlink(item) { try? fm.removeItem(at: item) }
        }
        for name in try fm.contentsOfDirectory(atPath: runtimeContents.appendingPathComponent("Resources").path) {
            let item = resources.appendingPathComponent(name)
            if (try? fm.attributesOfItem(atPath: item.path)) != nil { continue }
            try fm.createSymbolicLink(atPath: item.path, withDestinationPath: "../\(rel)/Resources/\(name)")
        }
    }

    private static func isSymlink(_ url: URL) -> Bool {
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        return type == .typeSymbolicLink
    }

    private static func relink(_ url: URL, to destination: String) throws {
        let fm = FileManager.default
        if (try? fm.attributesOfItem(atPath: url.path)) != nil { try fm.removeItem(at: url) }
        try fm.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
    }

    /// Signs the account app as its own app, ad hoc. Its requirement accepts its own identifier or Anthropic's
    /// signed Claude, because the process macOS checks is the copy of Claude the launcher becomes.
    /// Unsigned, macOS cannot match the account app to its Accessibility and Screen Recording grants,
    /// so computer use never starts. The identifier-only requirement keeps the grants across rebuilds
    /// and Claude updates. The copy of Claude inside keeps Anthropic's own signature.
    static func sign(wrapper: URL, id: String) {
        let identifier = profileBundlePrefix + id
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        task.arguments = ["--force", "--sign", "-", "--identifier", identifier,
                          "-r=designated => identifier \"\(identifier)\" or (identifier \"com.anthropic.claudefordesktop\" and anchor apple generic and certificate leaf[subject.OU] = \"Q6L2SF6YDW\")", wrapper.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
    }

    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// macOS registers the copy of Claude inside an account app as an app of its own each time the
    /// account starts. That copy shares the real Claude's identifier, so left registered it could be
    /// handed links meant for the real Claude. This removes it from the registry again, after each of
    /// `delays` (seconds), in a background shell that outlives the caller.
    static func hidePayload(of wrapper: URL, delays: [Int]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        let script = "for d in \(delays.map(String.init).joined(separator: " ")); do sleep \"$d\"; \"$1\" -u \"$2\"; done >/dev/null 2>&1 &"
        task.arguments = ["-c", script, "sh", lsregister, runtimeApp(in: wrapper).path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
    }

    /// Process ids of this account's running Claude (its main process), if any.
    static func runningPIDs(wrapper: URL) -> [pid_t] {
        let target = wrapper.resolvingSymlinksInPath()
            .appendingPathComponent("Contents/Runtime/Claude.payload/Contents/MacOS/Claude").path
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(MemoryLayout<pid_t>.size * pids.count))
        guard count > 0 else { return [] }
        var found: [pid_t] = []
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(count)) where pid > 0 && pid != getpid() {
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, String(cString: buffer) == target {
                found.append(pid)
            }
        }
        return found
    }
}

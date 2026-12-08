import AppKit

/// One entry in the "Open links in" menu of an account.
struct BrowserChoice: Identifiable, Hashable {
    var appPath: String?
    var profileDir: String?
    var label: String
    /// True for "new profile for this account": the profile is made when the account is saved.
    var createsProfile = false

    var id: String { "\(appPath ?? "usual")|\(profileDir ?? "")\(createsProfile ? "|new" : "")" }

    static let usual = BrowserChoice(appPath: nil, profileDir: nil, label: "My usual browser")
}

struct BrowserError: LocalizedError {
    var errorDescription: String?
}

enum Browsers {
    /// Chrome-family browsers that open, and create, a profile from `--profile-directory`. Arc does not.
    static let canCreateProfile: Set<String> = ["com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi"]

    /// The usual browser, then every installed browser. Chrome-family browsers with several profiles
    /// are listed once per profile, because a profile has its own sign-ins, and each can make a new one.
    static func choices() -> [BrowserChoice] {
        var list = [BrowserChoice.usual]
        var seen = Set<String>()
        for app in NSWorkspace.shared.urlsForApplications(toOpen: Routing.webProbe) where !Routing.isOurs(app) {
            guard let bundleID = Bundle(url: app)?.bundleIdentifier, seen.insert(bundleID).inserted else { continue }
            let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
            let profiles = Routing.chromiumProfiles(bundleID: bundleID)
            if profiles.count > 1 {
                for profile in profiles {
                    list.append(BrowserChoice(appPath: app.path, profileDir: profile.dir, label: "\(name): \(profile.name)"))
                }
            } else {
                list.append(BrowserChoice(appPath: app.path, profileDir: nil, label: name))
            }
            if canCreateProfile.contains(bundleID) {
                list.append(BrowserChoice(appPath: app.path, profileDir: nil, label: "\(name): new profile for this account", createsProfile: true))
            }
        }
        return list
    }

    static func label(for profile: Profile) -> String {
        guard let app = profile.browserApp else { return BrowserChoice.usual.label }
        let name = URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent
        guard let dir = profile.browserProfile else { return name }
        let bundleID = Bundle(url: URL(fileURLWithPath: app))?.bundleIdentifier ?? ""
        let shown = Routing.chromiumProfiles(bundleID: bundleID).first { $0.dir == dir }?.name ?? dir
        return "\(name): \(shown)"
    }

    /// The folder name for a new profile of a Chrome-family browser. Nothing is written here: macOS
    /// keeps other apps out of a browser's data folder, so the browser makes the profile itself the
    /// first time it is started with `--profile-directory=<this name>` (see `openProfile`).
    static func makeProfile(appPath: String, named name: String) throws -> String {
        guard let bundleID = Bundle(url: URL(fileURLWithPath: appPath))?.bundleIdentifier,
              canCreateProfile.contains(bundleID) else {
            throw BrowserError(errorDescription: "This browser can't be given a new profile from here.")
        }
        return name
    }

    /// Opens a window of that browser profile, so the user sees it and can sign in there.
    static func openProfile(appPath: String, dir: String) {
        let task = Process()
        guard let executable = Bundle(path: appPath)?.executableURL else { return }
        task.executableURL = executable
        task.arguments = [ "--profile-directory=\(dir)"]
        try? task.run()
    }
}

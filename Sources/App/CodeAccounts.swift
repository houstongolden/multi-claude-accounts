import SwiftUI
import AppKit
import Foundation

// Claude Code (CLI / T3 Code) accounts from `claude-acct json`: email, plan, usage, activity and token totals.
struct CodeAccount: Decodable, Identifiable {
    struct Window: Decodable { let used_percentage: Double?; let resets_at: Double? }
    struct Limits: Decodable { let five_hour: Window?; let seven_day: Window? }
    struct Tokens: Decodable { let total: Int; let output: Int }
    let name: String; let dir: String; let email: String?; let signedIn: Bool
    let plan: String?; let authMethod: String?; let rateLimits: Limits?; let usageAt: Double?
    let activity: [Int]; let tokens: [String: Tokens]?
    var id: String { dir }
    var command: String { name == "main" ? "claude" : "claude-\(name)" }
    var planLabel: String {
        switch plan ?? "" {
        case "max_20x": return "Max 20x"; case "max_5x": return "Max 5x"
        case "": return "—"; case let p: return p.capitalized
        }
    }
}

struct CodeSession: Decodable, Identifiable {
    let id: String; let title: String; let project: String; let cwd: String?; let modified: Double
}

enum CodeTool {
    static var path: String? {
        let p = "\(NSHomeDirectory())/.local/bin/claude-acct"
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    static func run(_ args: String) -> Data {
        guard let tool = path else { return Data() }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-lc", "\"\(tool)\" \(args)"]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        try? p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    }

    /// Opens Terminal running `command` via a throwaway .command file (no Automation permission needed).
    static func openInTerminal(_ command: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("claude-accounts-\(UUID().uuidString.prefix(8)).command")
        let script = "#!/bin/zsh -l\nrm -f \"$0\"\n\(command)\n"
        guard (try? script.write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        NSWorkspace.shared.open(url)
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

@MainActor final class CodeAccountsModel: ObservableObject {
    @Published var accounts: [CodeAccount] = []
    @Published var loaded = false
    @Published var sessions: [String: [CodeSession]] = [:]

    func refresh() {
        Task.detached {
            let list = String(decoding: CodeTool.run("json"), as: UTF8.self).split(separator: "\n")
                .compactMap { try? JSONDecoder().decode(CodeAccount.self, from: Data($0.utf8)) }
            await MainActor.run { self.accounts = list; self.loaded = true }
        }
    }

    func loadSessions(_ name: String) {
        Task.detached {
            let list = (try? JSONDecoder().decode([CodeSession].self, from: CodeTool.run("sessions \(CodeTool.quote(name))"))) ?? []
            await MainActor.run { self.sessions[name] = list }
        }
    }
}

// MARK: Pieces

struct Sparkline: View {
    let values: [Int]
    var body: some View {
        GeometryReader { g in
            let m = max(values.max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(values.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(values[i] > 0 ? Color.accentColor.opacity(0.8) : Color.secondary.opacity(0.25))
                        .frame(height: max(2, g.size.height * CGFloat(values[i]) / CGFloat(m)))
                }
            }.frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: 84, height: 22)
        .help("Conversations active per day, last 14 days")
    }
}

private func usageColor(_ used: Double) -> Color { used >= 90 ? .red : used >= 70 ? .orange : .accentColor }
private func resetText(_ w: CodeAccount.Window?) -> String? {
    guard let r = w?.resets_at else { return nil }
    return "Resets " + Date(timeIntervalSince1970: r).formatted(.dateTime.weekday(.abbreviated).hour().minute())
}

/// Five-hour session usage as a small ring, like Claude's own usage panel.
struct UsageRing: View {
    let window: CodeAccount.Window?
    var body: some View {
        let used = window?.used_percentage
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 4)
            if let used {
                Circle().trim(from: 0, to: min(max(used / 100, 0), 1))
                    .stroke(usageColor(used), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text(used.map { "\(Int($0.rounded()))%" } ?? "—").font(.system(size: 9, weight: .semibold).monospacedDigit())
        }
        .frame(width: 34, height: 34)
        .help(["5-hour session", resetText(window)].compactMap { $0 }.joined(separator: " · "))
    }
}

/// Weekly all-models usage as a thin bar with reset time and percent used.
struct WeeklyBar: View {
    let window: CodeAccount.Window?
    var body: some View {
        let used = window?.used_percentage
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Weekly · all models").font(.caption)
                Spacer()
                Text(used.map { "\(Int($0.rounded()))% used" } ?? "—").font(.caption.monospacedDigit())
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    if let used { Capsule().fill(usageColor(used)).frame(width: g.size.width * min(max(used / 100, 0), 1)) }
                }
            }.frame(height: 4)
            Text(resetText(window) ?? "Updating…").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

enum TokenWindow: String, CaseIterable, Identifiable {
    case d7 = "7d", d30 = "30d", d60 = "60d", d90 = "90d", y1 = "1y", all = "All"
    var id: String { rawValue }
    var key: String { self == .all ? "all" : rawValue }
}

private func compact(_ n: Int) -> String {
    let d = Double(n)
    switch d {
    case 1e9...: return String(format: "%.1fB", d / 1e9)
    case 1e6...: return String(format: "%.1fM", d / 1e6)
    case 1e3...: return String(format: "%.1fK", d / 1e3)
    default: return "\(n)"
    }
}

// MARK: Pairing

/// Pairs desktop accounts with Claude Code accounts using ~/.agent-shared/agent-config/account-tags.json.
struct AccountTags {
    struct Entry: Decodable { let tag: String; let email: String?; let desktopApps: [String]?; let configDirs: [String]? }
    struct File: Decodable { let accounts: [Entry] }
    let entries: [Entry]

    static func load() -> AccountTags {
        let url = URL(fileURLWithPath: "\(NSHomeDirectory())/.agent-shared/agent-config/account-tags.json")
        let file = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(File.self, from: $0) }
        return AccountTags(entries: file?.accounts ?? [])
    }

    static func norm(_ path: String) -> String {
        (path.hasPrefix("~") ? NSHomeDirectory() + path.dropFirst() : path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    static func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    func entry(forDesktop title: String) -> Entry? { entries.first { $0.desktopApps?.contains(title) == true } }
    func entry(forCode c: CodeAccount) -> Entry? {
        entries.first { e in (e.configDirs ?? []).contains { Self.norm($0) == Self.norm(c.dir) } }
            ?? entries.first { $0.email != nil && $0.email == c.email }
    }

    func code(for account: Account, in list: [CodeAccount]) -> CodeAccount? {
        if let e = entry(forDesktop: account.title), let c = list.first(where: { entry(forCode: $0)?.tag == e.tag }) { return c }
        if case .profile(let p) = account { return list.first { $0.name != "main" && Self.squash(p.name).contains(Self.squash($0.name)) } }
        return list.first { $0.name == "main" }
    }
}

struct Pair: Identifiable {
    let account: Account?
    let code: CodeAccount?
    var id: String { account?.id ?? code?.id ?? "?" }
}

// MARK: Pieces for the unified card

/// Weekly usage as one compact line: bar, then "% used · resets <time>".
struct CompactWeekly: View {
    let window: CodeAccount.Window?
    var body: some View {
        let used = window?.used_percentage
        HStack(spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    if let used { Capsule().fill(usageColor(used)).frame(width: g.size.width * min(max(used / 100, 0), 1)) }
                }
            }.frame(height: 4)
            Text(label(used)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
        .help("Weekly usage, all models")
    }
    private func label(_ used: Double?) -> String {
        guard let used else { return "Weekly —" }
        var s = "Week \(Int(used.rounded()))% used"
        if let r = window?.resets_at { s += " · resets " + Date(timeIntervalSince1970: r).formatted(.dateTime.weekday(.abbreviated).hour()) }
        return s
    }
}

struct UnifiedAccountCard: View {
    let pair: Pair
    let tag: String?
    @ObservedObject var model: CodeAccountsModel
    @EnvironmentObject var store: Store
    let window: TokenWindow
    let onEdit: (Profile) -> Void
    let onDelete: (Profile) -> Void
    @State private var expanded = false
    @State private var showArtifacts = false

    private var account: Account? { pair.account }
    private var code: CodeAccount? { pair.code }
    private var isRunning: Bool { account.map { store.running[$0.id] != nil } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let code {
                HStack(spacing: 12) {
                    CompactWeekly(window: code.rateLimits?.seven_day)
                    Sparkline(values: code.activity)
                }
                .padding(.leading, 56)
            }
            if expanded, let code { details(code).padding(.leading, 56) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)))
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(account?.title ?? "Claude Code · \(code?.name ?? "")").font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(isRunning ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                    Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let code { UsageRing(window: code.rateLimits?.five_hour) }
            if let account {
                Button(isRunning ? "Show" : "Open") { store.open(account) }.disabled(!store.claudeInstalled)
            } else if let code {
                Button("Open") { CodeTool.openInTerminal(code.command) }
            }
            if let account { menu(account) }
            if code != nil {
                Button { toggle() } label: {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0))
                }.buttonStyle(.borderless).help(expanded ? "Collapse" : "Details")
            }
        }
    }

    private func menu(_ account: Account) -> some View {
        Menu {
            if isRunning {
                Button("Quit \(account.title)") { store.quit(account) }
                Divider()
            }
            Button("Show in Finder") { store.reveal(account) }
            if case .profile(let profile) = account {
                Button("Show Data Folder") { NSWorkspace.shared.activateFileViewerSelecting([Core.dataDir(id: profile.id)]) }
                Divider()
                Button("Edit…") { onEdit(profile) }
                Button("Delete…", role: .destructive) { onDelete(profile) }.disabled(isRunning)
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private func details(_ code: CodeAccount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                let t = code.tokens?[window.key]
                Text(t.map { "\(compact($0.total)) tokens" } ?? "—").font(.callout.weight(.semibold).monospacedDigit())
                if let t { Text("\(compact(t.output)) output · \(window.rawValue)").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text(code.authMethod == nil || code.authMethod == "claude.ai"
                     ? "API credits: none (subscription)" : "API credits: billed to API key")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Picker("", selection: $showArtifacts) {
                    Text("Sessions").tag(false)
                    Text("Artifacts").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Button { CodeTool.openInTerminal(code.command) } label: {
                    Label("Open in Terminal", systemImage: "terminal")
                }.controlSize(.small).help("Runs \(code.command)")
            }
            if showArtifacts { artifacts } else { sessionList(code) }
        }
    }

    private func sessionList(_ code: CodeAccount) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let list = model.sessions[code.name] {
                if list.isEmpty { Text("No sessions yet").font(.caption).foregroundStyle(.secondary) }
                ForEach(list) { s in
                    Button { resume(s, code) } label: {
                        HStack {
                            Text(s.title).lineLimit(1)
                            Spacer()
                            Text(s.project).foregroundStyle(.secondary).lineLimit(1)
                            Text(Date(timeIntervalSince1970: s.modified), style: .relative).foregroundStyle(.secondary)
                                .frame(width: 80, alignment: .trailing)
                        }
                        .font(.caption).contentShape(Rectangle()).padding(.vertical, 3)
                    }.buttonStyle(.plain).help("Resume in Terminal")
                }
            } else { ProgressView().controlSize(.small) }
        }
    }

    private var artifacts: some View {
        HStack {
            Text("Artifacts from claude.ai coming soon").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Open claude.ai/artifacts") { openArtifacts() }.controlSize(.small)
        }
    }

    private func toggle() {
        guard let code else { return }
        withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
        if expanded { model.loadSessions(code.name) }
    }

    private var icon: NSImage {
        switch account {
        case .main?: return NSWorkspace.shared.icon(forFile: Core.sourceAppPath)
        case .profile(let profile)?: return IconMaker.preview(hex: profile.colorHex)
        case nil: return NSWorkspace.shared.icon(forFile: "/System/Applications/Utilities/Terminal.app")
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let code { parts.append(code.email ?? "not signed in"); parts.append(code.planLabel) }
        if let tag { parts.append(tag) }
        if parts.isEmpty, case .main? = account { parts.append("Your original Claude") }
        return parts.joined(separator: " · ")
    }

    private var status: String {
        var parts: [String] = [isRunning ? "Running" : "Not running"]
        if let account {
            if store.linkOwner == account.id { parts.append("gets sign-in links") }
            if store.stale.contains(account.id) { parts.append(isRunning ? "updates when reopened" : "updates on next open") }
        }
        if let code { parts.append(code.command) }
        return parts.joined(separator: " · ")
    }

    private var profile: Profile? { if case .profile(let p)? = account { return p }; return nil }

    private func openArtifacts() {
        guard let url = URL(string: "https://claude.ai/artifacts") else { return }
        if let app = profile?.browserApp {
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: app), configuration: NSWorkspace.OpenConfiguration())
        } else { NSWorkspace.shared.open(url) }
    }

    private func resume(_ s: CodeSession, _ code: CodeAccount) {
        let run = code.name == "main" ? "claude --resume \(CodeTool.quote(s.id))"
            : "claude-acct \(CodeTool.quote(code.name)) --resume \(CodeTool.quote(s.id))"
        CodeTool.openInTerminal(s.cwd.map { "cd \(CodeTool.quote($0)) && \(run)" } ?? run)
    }
}

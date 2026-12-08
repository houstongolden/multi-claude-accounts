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

// MARK: Card

struct CodeAccountCard: View {
    let account: CodeAccount
    @ObservedObject var model: CodeAccountsModel
    @EnvironmentObject var store: Store
    @Binding var window: TokenWindow
    @State private var showArtifacts = false
    @State private var sessionsOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                UsageRing(window: account.rateLimits?.five_hour)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.email ?? "not signed in").font(.body.weight(.medium))
                    Text("\(account.command)  ·  \(account.planLabel)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Sparkline(values: account.activity)
                Button("Open Claude") { openClaude() }.controlSize(.small)
            }
            WeeklyBar(window: account.rateLimits?.seven_day)
            HStack(spacing: 6) {
                let t = account.tokens?[window.key]
                Text(t.map { "\(compact($0.total)) tokens" } ?? "—").font(.callout.weight(.semibold).monospacedDigit())
                if let t { Text("\(compact(t.output)) output").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text(account.authMethod == nil || account.authMethod == "claude.ai"
                     ? "API credits: none (subscription)" : "API credits: billed to API key")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Picker("", selection: $showArtifacts) {
                    Image(systemName: "bubble.left.and.text.bubble.right").help("Sessions").tag(false)
                    Image(systemName: "square.grid.2x2").help("Artifacts").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 76)
                if !showArtifacts {
                    Button { toggleSessions() } label: {
                        Label("Recent sessions", systemImage: sessionsOpen ? "chevron.down" : "chevron.right")
                            .font(.caption)
                    }.buttonStyle(.borderless)
                }
                Spacer()
            }
            if showArtifacts { artifacts } else if sessionsOpen { sessionList }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    private var sessionList: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let list = model.sessions[account.name] {
                if list.isEmpty { Text("No sessions yet").font(.caption).foregroundStyle(.secondary) }
                ForEach(list) { s in
                    Button { resume(s) } label: {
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
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(["doc.richtext", "chart.bar.xaxis", "paintpalette"], id: \.self) { icon in
                    Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                }
            }
            HStack {
                Text("Artifacts from claude.ai coming soon").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Open claude.ai/artifacts") { openArtifacts() }.controlSize(.small)
            }
        }
    }

    private func toggleSessions() {
        sessionsOpen.toggle()
        if sessionsOpen { model.loadSessions(account.name) }
    }

    private var profile: Profile? {
        account.name == "main" ? nil : store.profiles.first { $0.name.localizedCaseInsensitiveContains(account.name) }
    }

    /// Opens claude.ai/artifacts in the browser this account's links go to (its desktop profile's, if set).
    private func openArtifacts() {
        guard let url = URL(string: "https://claude.ai/artifacts") else { return }
        if let app = profile?.browserApp {
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: app), configuration: NSWorkspace.OpenConfiguration())
        } else { NSWorkspace.shared.open(url) }
    }

    private func openClaude() {
        if account.name == "main" { store.open(.main); return }
        if let p = profile {
            store.open(.profile(p))
        } else {
            CodeTool.openInTerminal(account.command)
        }
    }

    private func resume(_ s: CodeSession) {
        let run = account.name == "main" ? "claude --resume \(CodeTool.quote(s.id))"
            : "claude-acct \(CodeTool.quote(account.name)) --resume \(CodeTool.quote(s.id))"
        CodeTool.openInTerminal(s.cwd.map { "cd \(CodeTool.quote($0)) && \(run)" } ?? run)
    }
}

struct CodeAccountsSection: View {
    @StateObject private var model = CodeAccountsModel()
    @State private var window: TokenWindow = .d30
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Claude Code accounts").font(.headline)
                Spacer()
                Picker("", selection: $window) {
                    ForEach(TokenWindow.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                .help("Token totals window")
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
            }
            if model.loaded && model.accounts.isEmpty {
                Text("Install the CLI switcher to see them: cli/install.sh").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(model.accounts) { a in CodeAccountCard(account: a, model: model, window: $window) }
        }
        .onAppear { model.refresh() }
        .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in model.refresh() }
    }
}

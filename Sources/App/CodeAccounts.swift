import SwiftUI
import Foundation

// Claude Code (CLI / T3 Code) accounts from `claude-acct json`: email, plan, usage and 14-day activity.
struct CodeAccount: Decodable, Identifiable {
    struct Window: Decodable { let used_percentage: Double?; let resets_at: Double? }
    struct Limits: Decodable { let five_hour: Window?; let seven_day: Window? }
    let name: String; let dir: String; let email: String?; let signedIn: Bool
    let plan: String?; let rateLimits: Limits?; let usageAt: Double?; let activity: [Int]
    var id: String { dir }
    var planLabel: String {
        switch plan ?? "" {
        case "max_20x": return "Max 20x"; case "max_5x": return "Max 5x"
        case "": return "—"; case let p: return p.capitalized
        }
    }
}

@MainActor final class CodeAccountsModel: ObservableObject {
    @Published var accounts: [CodeAccount] = []
    @Published var loaded = false

    func refresh() {
        Task.detached {
            let tool = ["\(NSHomeDirectory())/.local/bin/claude-acct"].first { FileManager.default.isExecutableFile(atPath: $0) }
            guard let tool else { await MainActor.run { self.loaded = true }; return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-lc", "\"\(tool)\" json"]
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
            try? p.run(); p.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let list = String(decoding: data, as: UTF8.self).split(separator: "\n")
                .compactMap { try? JSONDecoder().decode(CodeAccount.self, from: Data($0.utf8)) }
            await MainActor.run { self.accounts = list; self.loaded = true }
        }
    }
}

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

struct UsageBadge: View {
    let label: String; let window: CodeAccount.Window?
    var body: some View {
        if let w = window, let used = w.used_percentage {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(label) \(Int((100 - used).rounded()))% left").font(.caption.monospacedDigit())
                if let r = w.resets_at {
                    Text("resets " + Date(timeIntervalSince1970: r).formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct CodeAccountsSection: View {
    @StateObject private var model = CodeAccountsModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Claude Code accounts").font(.headline)
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
            }
            if model.loaded && model.accounts.isEmpty {
                Text("Install the CLI switcher to see them: cli/install.sh").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(model.accounts) { a in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.email ?? "not signed in").font(.body.weight(.medium))
                        Text("\(a.name == "main" ? "claude" : "claude-\(a.name)")  ·  \(a.planLabel)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if a.rateLimits == nil {
                        Text("usage shows after\nnext CLI session").font(.caption2).foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    } else {
                        UsageBadge(label: "5h", window: a.rateLimits?.five_hour)
                        UsageBadge(label: "Week", window: a.rateLimits?.seven_day)
                    }
                    Sparkline(values: a.activity)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            }
        }
        .onAppear { model.refresh() }
    }
}

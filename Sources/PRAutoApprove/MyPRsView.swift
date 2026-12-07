import AppKit
import Observation
import PRAutoApproveCore
import SwiftUI

@MainActor @Observable
final class PRsModel {
    var prs: [PullRequest] = []
    var updated: Date?
    var error: String?
    var loading = false
    /// The row under the pointer; kept here because a view cannot own state without @State.
    var hovered: URL?
    var workspace = LinearKeys.defaultWorkspace
    var github: GitHubState?

    var menuText: String {
        if error != nil || (github.map { if case .signedIn = $0 { false } else { true } } ?? false) { return "cannot load" }
        return updated == nil ? "loading" : MyPullRequests.countsText(prs)
    }

    /// One `gh api graphql` call; reads only.
    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        // config.json is read at each refresh, so a Settings change shows at the next one.
        var teamKeys: [String] = []
        var configError: String?
        do {
            let f = try ConfigDocument.load(from: Job.config).fields
            workspace = f.linearWorkspace
            teamKeys = f.linearTeamKeys
        } catch {
            configError = "Cannot read \(Job.config.path): \(error.localizedDescription) Linear links use the defaults."
        }
        let env = Job.environment()
        let gh = GitHubState.findGH(path: env["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:))
        do {
            var auth: CommandResult?, user: CommandResult?
            if let gh {
                auth = try await Shell.run(gh, ["auth", "status"], env: env)
                if auth?.status == 0 { user = try await Shell.run(gh, ["api", "user"], env: env) }
            }
            github = GitHubState.detect(ghPath: gh, authStatus: auth, user: user)
        } catch {
            github = .failed(error.localizedDescription)
        }
        guard let gh, case .signedIn = github else { return }
        do {
            let r = try await Shell.run(gh, ["api", "graphql", "-f", "query=\(MyPullRequests.query)"], env: env)
            guard r.status == 0 else {
                error = "gh exited with status \(r.status). \(r.message)"
                return
            }
            prs = try MyPullRequests.parse(Data(r.out.utf8), teamKeys: teamKeys)
            updated = Date()
            error = configError
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct MyPRsView: View {
    @Bindable var model: PRsModel

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                Divider()
            }
            if let github = model.github, !(github.isSignedIn) {
                GitHubProblemView(state: github)
            } else if model.prs.isEmpty {
                if model.updated == nil && model.error == nil {
                    ProgressView().frame(maxHeight: .infinity)
                } else {
                    ContentUnavailableView("No Open PRs", systemImage: "arrow.triangle.pull").frame(maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.prs) { PRRow(pr: $0, model: model) }
                    }
                    .padding(6)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 200)
        .navigationSubtitle(model.updated.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
        .toolbar {
            if case .signedIn(let user) = model.github {
                ToolbarItem(placement: .navigation) { AccountBadge(user: user) }
            }
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(model.loading)
                    .help("Load the PRs again")
            }
        }
        .onAppear { Task { await model.refresh() } }
    }
}

/// One dense line: CI dot, title, repo and number, base branch, approvals, age.
struct PRRow: View {
    let pr: PullRequest
    @Bindable var model: PRsModel

    var body: some View {
        HStack(spacing: 8) {
                CIDot(state: pr.ci)
                Image(systemName: pr.isDraft ? "circle.dashed" : "arrow.triangle.pull")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(pr.title)
                    .foregroundStyle(pr.isDraft ? .secondary : .primary)
                    .lineLimit(1)
                ForEach(pr.linearKeys, id: \.self) { key in
                    LinearChip(key: key, url: LinearKeys.url(for: key, workspace: model.workspace))
                }
                Spacer(minLength: 12)
                Text(verbatim: "\(pr.repo.split(separator: "/").last ?? "")#\(pr.number)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 170, alignment: .trailing)
                Label(pr.base, systemImage: "arrow.branch")
                    .labelStyle(BranchLabelStyle())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(width: 96, alignment: .leading)
                ReviewBadge(decision: pr.reviewDecision, approvals: pr.approvals)
                    .frame(width: 52, alignment: .leading)
                Text(verbatim: Self.age(pr.updatedAt))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 36, alignment: .trailing)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(model.hovered == pr.id ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        // A tap gesture, not a Button, so the Linear chips inside stay their own buttons.
        .onTapGesture { NSWorkspace.shared.open(pr.url) }
        .onHover { inside in
            if inside { model.hovered = pr.id } else if model.hovered == pr.id { model.hovered = nil }
        }
        .help("\(pr.repo)#\(pr.number) into \(pr.base). Click to open on GitHub.")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(pr.title), \(pr.repo) number \(pr.number)\(pr.isDraft ? ", draft" : "")")
        .accessibilityValue("CI \(pr.ci.rawValue), \(pr.approvals) approvals, into \(pr.base)")
        .accessibilityAddTraits(.isLink)
        .accessibilityAction { NSWorkspace.shared.open(pr.url) }
    }
}

extension PRRow {
    /// Compact age, for example "5m", "4h", "3d". The full date is in the PR on GitHub.
    static func age(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        return switch s {
        case ..<60: "now"
        case ..<3600: "\(s / 60)m"
        case ..<86_400: "\(s / 3600)h"
        default: "\(s / 86_400)d"
        }
    }
}

extension GitHubState {
    var isSignedIn: Bool { if case .signedIn = self { true } else { false } }

    /// One warning line for the menu; nil when signed in.
    var menuWarning: String? {
        switch self {
        case .signedIn: nil
        case .notInstalled: "GitHub CLI not found"
        case .notSignedIn: "Not signed in to GitHub CLI"
        case .failed: "GitHub CLI error"
        }
    }
}

/// The signed-in account: a small round avatar and the login.
struct AccountBadge: View {
    let user: GitHubUser

    var body: some View {
        HStack(spacing: 6) {
            AsyncImage(url: user.avatarURL) { phase in
                if let image = phase.image {
                    image.resizable()
                } else {
                    Text(user.login.prefix(1).uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary)
                }
            }
            .frame(width: 20, height: 20)
            .clipShape(.circle)
            .accessibilityHidden(true)
            Text(user.login).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .help("Signed in to GitHub CLI as \(user.login)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("GitHub account \(user.login)")
    }
}

/// The native empty state for a GitHub CLI that is missing, signed out or failing.
struct GitHubProblemView: View {
    let state: GitHubState

    var body: some View {
        switch state {
        case .notInstalled:
            problem("GitHub CLI not found", "terminal", "Install it with:", GitHubState.installCommand)
        case .notSignedIn:
            problem("Not signed in to GitHub CLI", "person.crop.circle.badge.exclamationmark", "Run:", GitHubState.loginCommand)
        case .failed(let text):
            ContentUnavailableView {
                Label("GitHub CLI Error", systemImage: "exclamationmark.triangle")
            } description: {
                Text(text).textSelection(.enabled)
            }
            .frame(maxHeight: .infinity)
        case .signedIn:
            EmptyView()
        }
    }

    private func problem(_ title: String, _ symbol: String, _ help: String, _ command: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(help)
        } actions: {
            HStack {
                Text(command).font(.body.monospaced()).textSelection(.enabled)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
                .help("Copy the command")
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// A small muted key that opens the Linear issue.
struct LinearChip: View {
    let key: String
    let url: URL?

    var body: some View {
        Button(key) { url.map { _ = NSWorkspace.shared.open($0) } }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.quaternary, in: .rect(cornerRadius: 4))
            .fixedSize()
            .help("Open \(key) in Linear")
            .accessibilityLabel("Linear issue \(key)")
    }
}

struct BranchLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 9))
            configuration.title
        }
    }
}

/// A small coloured symbol; the shape differs too, so colour is not the only cue.
struct CIDot: View {
    let state: CIState

    var body: some View {
        let (symbol, color): (String, Color) = switch state {
        case .passing: ("circle.fill", .green)
        case .failing: ("xmark.circle.fill", .red)
        case .pending: ("circle.dotted", .orange)
        case .none: ("circle", .secondary)
        }
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 10)
            .help("CI \(state.rawValue)")
    }
}

/// A compact capsule: a check and the number of approvals. Changes requested shows as an orange mark.
struct ReviewBadge: View {
    let decision: String?
    let approvals: Int

    var body: some View {
        HStack(spacing: 4) {
            if approvals > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold))
                    Text("\(approvals)").monospacedDigit()
                }
                .font(.system(size: 11))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: .capsule)
                .foregroundStyle(decision == "APPROVED" ? .green : .secondary)
            }
            if decision == "CHANGES_REQUESTED" {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help("Changes requested")
            }
        }
    }
}

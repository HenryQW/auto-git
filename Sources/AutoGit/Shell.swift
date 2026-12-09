import AppKit
import AutoGitCore
import Foundation

enum Shell {
    /// Runs a program off the main thread and collects its output.
    /// No `waitUntilExit`: on a pool thread with no run loop it can miss the exit and never return (seen 2026-12-07).
    static func run(_ path: String, _ args: [String], env: [String: String]? = nil) async throws -> CommandResult {
        let p = Process()
        p.executableURL = URL(filePath: path)
        p.arguments = args
        if let env { p.environment = env }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        // The stream keeps the status when the child exits before the await below.
        let (exit, exited) = AsyncStream.makeStream(of: Int32.self)
        p.terminationHandler = { exited.yield($0.terminationStatus); exited.finish() }
        try p.run()
        // Read both pipes at the same time: a full pipe would block the child otherwise.
        let outHandle = out.fileHandleForReading, errHandle = err.fileHandleForReading
        let outTask = Task.detached { outHandle.readDataToEndOfFile() }
        let errTask = Task.detached { errHandle.readDataToEndOfFile() }
        let o = await outTask.value, e = await errTask.value
        var status: Int32 = -1
        for await s in exit { status = s }
        return CommandResult(status: status, out: String(decoding: o, as: UTF8.self), err: String(decoding: e, as: UTF8.self))
    }
}

/// A plain alert. Without the Auto Git window the app has no Dock icon, so it comes to the front first.
@MainActor func showAlert(_ title: String, _ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.runModal()
}

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let config = home.appending(path: ".config/auto-git/config.json")
    static let log = home.appending(path: "Library/Logs/auto-git.log")
    /// Demo mode uses a placeholder record in the temp folder, never the user's.
    static let store = Demo.isOn ? Demo.store : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "Auto Git/auto-git.sqlite")
}

/// Calls the GitHub CLI. A launched app gets a short PATH, so Homebrew's folders come first.
enum GitHub {
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        return env
    }

    struct Fetch {
        var state: GitHubState?
        var snapshot: GitHubData.Snapshot?
        var error: String?
        var gh: String?
    }

    /// One GraphQL call, and one more for new or edited PR bodies that `bodies` lacks (GH-4). `gh auth status` runs
    /// only when a call fails, to tell "not signed in" from other errors.
    static func fetch(config c: ConfigFields, withApprove: Bool, bodies: GitHubData.Bodies = [:]) async -> Fetch {
        // Demo mode runs no gh.
        if Demo.isOn { return Fetch(state: .signedIn(Demo.user), snapshot: Demo.snapshot(now: Date())) }
        let env = environment
        var f = Fetch()
        f.gh = GitHubState.findGH(path: env["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:))
        guard let gh = f.gh else { f.state = .notInstalled; return f }
        // nil when the call fails; the problem goes to `f.state`.
        func graphql(_ query: String, _ fields: [String]) async throws -> Data? {
            let r = try await Shell.run(gh, ["api", "graphql", "-f", "query=\(query)"] + fields.flatMap { ["-f", $0] }, env: env)
            let auth = r.status == 0 ? nil : try await Shell.run(gh, ["auth", "status"], env: env)
            if let problem = GitHubState.problem(ghPath: gh, query: r, authStatus: auth) {
                f.state = problem
                return nil
            }
            return Data(r.out.utf8)
        }
        do {
            let search = withApprove ? ["q=\(GitHubData.approveSearch(c.approve))"] : []
            guard let json = try await graphql(GitHubData.query(withApprove: withApprove, withBodies: bodies.isEmpty,
                                                                approveBodies: !c.approve.skipKeywords.isEmpty), search)
            else { return f }
            var snap = try GitHubData.parse(json, teamKeys: c.linearTeamKeys, bodies: bodies)
            if !snap.missingBodies.isEmpty {
                guard let more = try await graphql(GitHubData.bodyQuery, snap.missingBodies.map { "ids[]=\($0)" }) else { return f }
                let all = try bodies.merging(GitHubData.parseBodies(more)) { $1 }
                snap = try GitHubData.parse(json, teamKeys: c.linearTeamKeys, bodies: all)
            }
            // Skip paths: the files of the PRs that every other rule would approve, so a pass asks for few (D40).
            if withApprove, !c.approve.skipPaths.isEmpty {
                var others = c.approve
                others.skipPaths = []
                let ids = snap.approveCandidates
                    .filter { !$0.id.isEmpty && ApproveRules.decide($0, me: snap.user.login, settings: others) == nil }.map(\.id)
                for chunk in stride(from: 0, to: ids.count, by: 100).map({ Array(ids[$0..<min($0 + 100, ids.count)]) }) {
                    guard let json = try await graphql(GitHubData.filesQuery, chunk.map { "ids[]=\($0)" }) else { return f }
                    let files = try GitHubData.parseFiles(json)
                    for i in snap.approveCandidates.indices {
                        if let hit = files[snap.approveCandidates[i].id] {
                            snap.approveCandidates[i].files = hit.paths
                            snap.approveCandidates[i].changedFiles = hit.count
                        }
                    }
                }
            }
            f.snapshot = snap
            f.state = .signedIn(snap.user)
        } catch {
            f.error = error.localizedDescription
        }
        return f
    }

    struct MergedFetch {
        /// The gh problem that stopped the fetch; nil when gh worked.
        var state: GitHubState?
        /// Every merge in the windows; nil when the fetch failed.
        var prs: [MergedPR]?
        var error: String?
    }

    /// A gh call that failed, with the state that the page shows (GH-2).
    private struct Problem: Error {
        let state: GitHubState
    }

    /// The user's merges in each window (MGD-3): one search call a page of 100, in halves for a window with more than
    /// 1000 hits. `gh auth status` runs only when a call fails.
    static func fetchMerged(_ windows: [DateInterval]) async -> MergedFetch {
        // Demo mode runs no gh: its record holds the merges.
        if Demo.isOn { return MergedFetch(prs: []) }
        let env = environment
        guard let gh = GitHubState.findGH(path: env["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:)) else {
            return MergedFetch(state: .notInstalled)
        }
        do {
            var all: [MergedPR] = []
            for window in windows {
                all += try await MergedSearch.fetch(window) { search, after in
                    let args = ["api", "graphql", "-f", "query=\(MergedSearch.query)", "-f", "q=\(search)"]
                        + (after.map { ["-f", "after=\($0)"] } ?? [])
                    let r = try await Shell.run(gh, args, env: env)
                    let auth = r.status == 0 ? nil : try await Shell.run(gh, ["auth", "status"], env: env)
                    if let problem = GitHubState.problem(ghPath: gh, query: r, authStatus: auth) { throw Problem(state: problem) }
                    return Data(r.out.utf8)
                }
            }
            return MergedFetch(prs: all)
        } catch let p as Problem {
            return MergedFetch(state: p.state)
        } catch {
            return MergedFetch(error: error.localizedDescription)
        }
    }

    /// The details of one PR (PRS-9): one GraphQL call, only when its row opens (D34). `gh auth status` runs only when
    /// the call fails, as in `fetch`.
    static func details(_ pr: PullRequest) async -> Result<PRDetails, DetailsError> {
        // Demo mode runs no gh.
        if Demo.isOn { return .success(Demo.details(pr)) }
        let env = environment
        guard let gh = GitHubState.findGH(path: env["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:)) else {
            return .failure(DetailsError(text: "gh is not installed."))
        }
        do {
            let r = try await Shell.run(gh, PRDetails.arguments(repo: pr.repo, number: pr.number), env: env)
            let auth = r.status == 0 ? nil : try await Shell.run(gh, ["auth", "status"], env: env)
            switch GitHubState.problem(ghPath: gh, query: r, authStatus: auth) {
            case nil: return .success(try PRDetails.parse(Data(r.out.utf8)))
            case .failed(let text)?: return .failure(DetailsError(text: text))
            case let state?: return .failure(DetailsError(text: state.menuWarning ?? "GitHub CLI error"))
            }
        } catch {
            return .failure(DetailsError(text: error.localizedDescription))
        }
    }

    struct DetailsError: Error {
        let text: String
    }

    /// Rerun Failed Jobs (PRS-6): one `gh run list`, then one `gh run rerun --failed` for each failed run. Returns the
    /// error text, or nil.
    static func rerunFailedJobs(_ pr: PullRequest) async -> String? {
        if Demo.isOn { return "Demo mode writes nothing to GitHub." }
        let env = environment
        guard let gh = GitHubState.findGH(path: env["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:)) else {
            return "gh is not installed."
        }
        do {
            let r = try await Shell.run(gh, Rerun.listArguments(pr), env: env)
            guard r.status == 0 else { return "status \(r.status): \(String(r.message.prefix(300)))" }
            let runs = try Rerun.failedRuns(Data(r.out.utf8))
            guard !runs.isEmpty else {
                return "\(pr.repo) #\(pr.number) has no failed GitHub Actions run on its last commit. The failed check comes from another service; rerun it there."
            }
            var errors: [String] = []
            for run in runs {
                if let e = await write(gh, Rerun.arguments(pr, run: run)) { errors.append("Run \(run): \(e)") }
            }
            return errors.isEmpty ? nil : errors.joined(separator: "\n")
        } catch {
            return error.localizedDescription
        }
    }

    /// Update Branch (PRS-7): merges the base into the PR's branch with `gh pr update-branch`. Returns the error text,
    /// or nil.
    static func updateBranch(_ pr: PullRequest) async -> String? {
        if Demo.isOn { return "Demo mode writes nothing to GitHub." }
        guard let gh = GitHubState.findGH(path: environment["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:)) else {
            return "gh is not installed."
        }
        return await write(gh, MergeRules.updateBranchArguments(pr))
    }

    /// Runs one write (`gh pr review`, `gh pr merge`, `gh run rerun` or `gh pr update-branch`). Returns the error text, or nil.
    static func write(_ gh: String, _ args: [String]) async -> String? {
        if Demo.isOn { return "Demo mode writes nothing to GitHub." }
        do {
            let r = try await Shell.run(gh, args, env: environment)
            return r.status == 0 ? nil : "status \(r.status): \(String(r.message.prefix(300)))"
        } catch {
            return error.localizedDescription
        }
    }
}

/// Reads config.json; nil and an error text when it cannot. Demo mode reads no file.
func loadConfig() -> (ConfigFields, String?) {
    if Demo.isOn { return (Demo.config, nil) }
    do {
        return (try ConfigDocument.load(from: Paths.config).fields, nil)
    } catch {
        return (ConfigFields(), "Cannot read \(Paths.config.path): \(error.localizedDescription)")
    }
}

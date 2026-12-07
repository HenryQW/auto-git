import AppKit
import AutoGitCore
import Foundation

enum Shell {
    /// Runs a program off the main thread and collects its output.
    static func run(_ path: String, _ args: [String], env: [String: String]? = nil) async throws -> CommandResult {
        try await Task.detached {
            let p = Process()
            p.executableURL = URL(filePath: path)
            p.arguments = args
            if let env { p.environment = env }
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            try p.run()
            // Read both pipes at the same time: a full stderr pipe would block the child otherwise.
            let errHandle = err.fileHandleForReading
            let errTask = Task.detached { errHandle.readDataToEndOfFile() }
            let o = out.fileHandleForReading.readDataToEndOfFile()
            let e = await errTask.value
            p.waitUntilExit()
            return CommandResult(status: p.terminationStatus, out: String(decoding: o, as: UTF8.self),
                                 err: String(decoding: e, as: UTF8.self))
        }.value
    }
}

/// A plain alert. The app has no Dock icon, so it comes to the front first.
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
    static let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appending(path: "com.henryqw.auto-git/my-prs.json")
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
        /// The raw response, for the cache.
        var json: Data?
        var error: String?
        var gh: String?
    }

    /// One GraphQL call. `gh auth status` runs only when the call fails, to tell "not signed in" from other errors.
    static func fetch(config c: ConfigFields, withApprove: Bool) async -> Fetch {
        let env = environment
        var f = Fetch()
        f.gh = GitHubState.findGH(path: env["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:))
        guard let gh = f.gh else { f.state = .notInstalled; return f }
        do {
            var args = ["api", "graphql", "-f", "query=\(GitHubData.query(withApprove: withApprove))"]
            if withApprove { args += ["-f", "q=\(GitHubData.approveSearch(c.approve))"] }
            let r = try await Shell.run(gh, args, env: env)
            let auth = r.status == 0 ? nil : try await Shell.run(gh, ["auth", "status"], env: env)
            if let problem = GitHubState.problem(ghPath: gh, query: r, authStatus: auth) {
                f.state = problem
                return f
            }
            let json = Data(r.out.utf8)
            let snap = try GitHubData.parse(json, teamKeys: c.linearTeamKeys)
            f.snapshot = snap
            f.json = json
            f.state = .signedIn(snap.user)
        } catch {
            f.error = error.localizedDescription
        }
        return f
    }

    /// Runs one write (`gh pr review` or `gh pr merge`). Returns the error text, or nil.
    static func write(_ gh: String, _ args: [String]) async -> String? {
        do {
            let r = try await Shell.run(gh, args, env: environment)
            return r.status == 0 ? nil : "status \(r.status): \(String(r.message.prefix(300)))"
        } catch {
            return error.localizedDescription
        }
    }
}

/// Reads config.json; nil and an error text when it cannot.
func loadConfig() -> (ConfigFields, String?) {
    do {
        return (try ConfigDocument.load(from: Paths.config).fields, nil)
    } catch {
        return (ConfigFields(), "Cannot read \(Paths.config.path): \(error.localizedDescription)")
    }
}

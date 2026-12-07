import AutoGitCore
import Foundation

/// `AutoGit --dry-run`: one pass with no writes, printed to stdout, then exit. Functions that are off run too,
/// marked "[function off]". For checks from a terminal; the app's Dry Run shows the same lines.
/// Each line also goes to the SQLite record with `dry_run` 1 and source `cli`.
enum CLI {
    static func runIfAsked() {
        guard CommandLine.arguments.contains("--dry-run") else { return }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let (config, configError) = loadConfig()
            if let configError { print("error \(configError)"); exit(1) }
            let started = Date()
            let f = await GitHub.fetch(config: config, withApprove: Pass.approveRuns(config.approve, includeOff: true))
            guard let snap = f.snapshot else { print("error \(f.error ?? f.state?.menuWarning ?? "unknown")"); exit(1) }
            let stamp = Pass.stamp(started)
            var exitCode: Int32 = 0
            let store: ActionStore?
            do { store = try ActionStore(path: Paths.store) } catch {
                store = nil
                exitCode = 1
                FileHandle.standardError.write(Data("error \(Paths.store.path): \(error.localizedDescription)\n".utf8))
            }
            for action in Pass.plan(snap, config: config, includeOff: true) {
                let isMerge: Bool = switch action {
                case .merge: true
                case .approve: false
                case .skip(_, let who, _): who == "merge"
                }
                let off = isMerge ? !config.merge.enabled : !config.approve.enabled
                print("\(stamp) \(action.line(done: false))\(off ? " [function off]" : "")")
                do {
                    try store?.insert(action.record(error: nil, at: Date(), passStarted: started, dryRun: true, source: "cli"))
                } catch {
                    exitCode = 1
                    FileHandle.standardError.write(Data("error \(Paths.store.path): \(error.localizedDescription)\n".utf8))
                }
            }
            FileHandle.standardError.write(Data(String(format: "fetch %.2f s\n", Date().timeIntervalSince(started)).utf8))
            if exitCode != 0 { exit(exitCode) }
            done.signal()
        }
        done.wait()
        exit(0)
    }
}

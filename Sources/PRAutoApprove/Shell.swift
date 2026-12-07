import AppKit
import Foundation

struct CommandResult: Sendable {
    let status: Int32
    let out: String
    let err: String

    /// stderr then stdout, for an alert.
    var message: String {
        [err, out].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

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

/// The launchd job and its files.
enum Job {
    static let label = "com.henryqw.pr-autoapprove"
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let plist = home.appending(path: "Library/LaunchAgents/\(label).plist")
    static let config = home.appending(path: ".config/pr-autoapprove/config.json")
    static let log = home.appending(path: "Library/Logs/pr-autoapprove.log")
    static var domain: String { "gui/\(getuid())" }
    static var target: String { "\(domain)/\(label)" }

    private static func plistDict() throws -> [String: Any] {
        let data = try Data(contentsOf: plist)
        guard let d = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        return d
    }

    /// The job's own ProgramArguments, so a dry run uses the same Python and script as launchd.
    static func programArguments() throws -> [String] {
        guard let args = try plistDict()["ProgramArguments"] as? [String], !args.isEmpty else {
            throw CocoaError(.propertyListReadCorrupt, userInfo: [NSLocalizedDescriptionKey: "\(plist.path) has no ProgramArguments."])
        }
        return args
    }

    /// This app's environment with the job's PATH, so `gh` and `python3` resolve as they do for launchd.
    static func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let jobEnv = (try? plistDict())?["EnvironmentVariables"] as? [String: String] ?? [:]
        env.merge(jobEnv) { $1 }
        if jobEnv["PATH"] == nil { env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin") }
        return env
    }
}

import Foundation

/// The launchd job as `launchctl print gui/<uid>/<label>` reports it.
public enum JobStatus: Equatable, Sendable {
    /// Not loaded: launchd does not run the script.
    case stopped
    /// Loaded: launchd runs the script every interval. `running` is true while a run is in progress.
    case loaded(running: Bool, lastExitCode: String?)

    public var isLoaded: Bool { if case .loaded = self { true } else { false } }

    /// Returns nil when launchctl failed for another reason than an unknown service.
    public static func parse(status: Int32, output: String) -> JobStatus? {
        if output.contains("Could not find service") { return .stopped }
        guard status == 0 else { return nil }
        // Top-level keys have one tab of indent; nested dictionaries (endpoints, sockets) have more.
        func value(_ key: String) -> String? {
            output.split(separator: "\n").lazy.compactMap { line -> String? in
                let prefix = "\t\(key) = "
                return line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : nil
            }.first
        }
        return .loaded(running: value("state") == "running", lastExitCode: value("last exit code"))
    }
}

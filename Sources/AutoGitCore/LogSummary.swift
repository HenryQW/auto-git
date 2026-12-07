import Foundation

/// One log line of a pass: `<ISO UTC stamp> <kind> <url> ...`.
public struct LogLine: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case approved, wouldApprove = "would approve", merged, wouldMerge = "would merge", skip, error
    }

    public let id: Int
    public let stamp: Date
    public let kind: Kind
    /// The text after the kind: the PR URL and the author or reason.
    public let text: String

    /// Returns nil for a line that is not script output (for example a Python traceback).
    public static func parse(_ line: Substring, id: Int = 0) -> LogLine? {
        guard let space = line.firstIndex(of: " "),
              let stamp = try? Date.ISO8601FormatStyle().parse(String(line[..<space])) else { return nil }
        let rest = line[line.index(after: space)...]
        // "would approve" before "approved" is not needed (different first word), but longest first is safer.
        for kind in Kind.allCases.sorted(by: { $0.rawValue.count > $1.rawValue.count })
        where rest.hasPrefix(kind.rawValue + " ") {
            return LogLine(id: id, stamp: stamp, kind: kind, text: String(rest.dropFirst(kind.rawValue.count + 1)))
        }
        return nil
    }

    public static func parseAll(_ text: String) -> [LogLine] {
        text.split(separator: "\n").enumerated().compactMap { parse($1, id: $0) }
    }
}

/// The counts of one pass, from its rows in the action record. A pass that finds no PR writes no row,
/// so it does not show here.
public struct RunSummary: Equatable, Sendable {
    public let date: Date
    public let counts: [LogLine.Kind: Int]

    /// The rows of one pass (`ActionStore.lastLivePass`); nil when there are none.
    public init?(records: [ActionRecord]) {
        guard let first = records.first else { return nil }
        date = first.passStarted
        counts = Dictionary(grouping: records) { r -> LogLine.Kind in
            guard r.ok else { return .error }
            return switch r.kind {
            case .approve: r.dryRun ? .wouldApprove : .approved
            case .merge: r.dryRun ? .wouldMerge : .merged
            case .skip: .skip
            case .error: .error
            }
        }.mapValues(\.count)
    }

    /// For example "2 approved, 5 skipped, 1 error". Kinds with no line are left out.
    public var countsText: String {
        let names: [(LogLine.Kind, String, String)] = [
            (.approved, "approved", "approved"), (.wouldApprove, "would approve", "would approve"),
            (.merged, "merged", "merged"), (.wouldMerge, "would merge", "would merge"),
            (.skip, "skipped", "skipped"), (.error, "error", "errors"),
        ]
        return names.compactMap { kind, one, many in
            counts[kind].map { "\($0) \($0 == 1 ? one : many)" }
        }.joined(separator: ", ")
    }
}

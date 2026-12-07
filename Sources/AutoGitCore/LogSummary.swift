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

/// One pass of the store and the counts of its actions. A pass-level error counts as one error.
public struct PassSummary: Equatable, Sendable {
    public let id: Int64
    public let started: Date
    /// Nil while the pass runs, or when the app quit during it.
    public let finished: Date?
    public let source: PassSource
    public let trigger: PassTrigger?
    public let dryRun: Bool
    /// The error that stopped the pass before any action.
    public let error: String?
    public internal(set) var counts: [LogLine.Kind: Int]

    /// The count that one action adds to.
    static func countKind(_ kind: ActionRecord.Kind, ok: Bool, dryRun: Bool) -> LogLine.Kind {
        guard ok else { return .error }
        return switch kind {
        case .approve: dryRun ? .wouldApprove : .approved
        case .merge: dryRun ? .wouldMerge : .merged
        case .skip: .skip
        case .error: .error
        }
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

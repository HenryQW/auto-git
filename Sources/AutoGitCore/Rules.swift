import Foundation

/// One check of a commit, as GitHub's GraphQL `statusCheckRollup.contexts` lists it.
public struct Check: Decodable, Equatable, Sendable {
    public let __typename: String
    public let status: String?
    public let conclusion: String?
    public let state: String?

    public init(_ typename: String, status: String? = nil, conclusion: String? = nil, state: String? = nil) {
        __typename = typename
        self.status = status
        self.conclusion = conclusion
        self.state = state
    }
}

public enum CI {
    static let green: Set<String> = ["SUCCESS", "SKIPPED", "NEUTRAL"]

    /// Every check finished green. No checks is green only when `allowWithoutChecks` is on.
    public static func green(_ checks: [Check], allowWithoutChecks: Bool) -> Bool {
        if checks.isEmpty { return allowWithoutChecks }
        return checks.allSatisfy { c in
            c.__typename == "StatusContext" ? c.state == "SUCCESS" : c.status == "COMPLETED" && green.contains(c.conclusion ?? "")
        }
    }

    /// The same rule on GitHub's one-field rollup state: SUCCESS counts SKIPPED and NEUTRAL checks as green
    /// (checked against `green(_:)` on live PRs, 2026-12-07). nil means the commit has no checks.
    public static func green(rollup: String?, allowWithoutChecks: Bool) -> Bool {
        rollup.map { $0 == "SUCCESS" } ?? allowWithoutChecks
    }
}

/// CI state of a PR for display.
public enum CIState: String, Sendable {
    case passing, failing, pending, none

    public init(rollup: String?) {
        switch rollup {
        case nil: self = .none
        case "SUCCESS": self = .passing
        case "PENDING", "EXPECTED": self = .pending
        default: self = .failing
        }
    }
}

/// A teammate's PR that the approve function looks at.
public struct ApproveCandidate: Equatable, Sendable {
    public struct Review: Equatable, Sendable {
        public let login: String
        public let state: String
        public init(login: String, state: String) {
            self.login = login
            self.state = state
        }
    }

    public let number: Int
    public let url: URL
    public let repo: String
    public let author: String
    public let isDraft: Bool
    public let base: String
    /// Each reviewer's latest review.
    public let latestReviews: [Review]
    public let checks: [Check]

    public init(number: Int, url: URL, repo: String, author: String, isDraft: Bool, base: String,
                latestReviews: [Review], checks: [Check]) {
        self.number = number
        self.url = url
        self.repo = repo
        self.author = author
        self.isDraft = isDraft
        self.base = base
        self.latestReviews = latestReviews
        self.checks = checks
    }
}

public enum ApproveRules {
    /// nil to approve, or the reason to skip.
    public static func decide(_ pr: ApproveCandidate, me: String, settings s: ApproveSettings) -> String? {
        if s.skipDrafts && pr.isDraft { return "draft" }
        if s.excludeBases.contains(pr.base) { return "base \(pr.base) excluded" }
        if pr.latestReviews.contains(where: { $0.login.caseInsensitiveCompare(me) == .orderedSame && $0.state == "APPROVED" }) {
            return "already approved"
        }
        if s.requireCIGreen && !CI.green(pr.checks, allowWithoutChecks: s.approveWithoutChecks) { return "CI not green yet" }
        return nil
    }
}

/// Why one of the user's own PRs is not merged.
public enum MergeBlock: Equatable, Sendable {
    case draft
    case base(String)
    case ciNotGreen
    case notApproved(String?)
    case mergeState(String)
    case unresolvedThreads(Int)
    case missingLabel(String)
    case unknownMethod(String)

    /// For the log.
    public var text: String {
        switch self {
        case .draft: "draft"
        case .base(let b): "base \(b) not in merge bases"
        case .ciNotGreen: "CI not green yet"
        case .notApproved(let d): "review decision \(d ?? "none")"
        case .mergeState(let s): "merge state \(s)"
        case .unresolvedThreads(let n): "\(n) unresolved review thread\(n == 1 ? "" : "s")"
        case .missingLabel(let l): "label \(l) missing"
        case .unknownMethod(let m): "unknown merge method \(m)"
        }
    }

    /// For the chip in My PRs.
    public var short: String {
        switch self {
        case .draft: "Draft"
        case .base(let b): "Base \(b)"
        case .ciNotGreen: "CI"
        case .notApproved: "Needs approval"
        case .mergeState(let s):
            ["BEHIND": "Behind base", "DIRTY": "Conflicts", "BLOCKED": "Blocked", "UNSTABLE": "Unstable"][s] ?? s.capitalized
        case .unresolvedThreads(let n): "\(n) open thread\(n == 1 ? "" : "s")"
        case .missingLabel(let l): "No \(l) label"
        case .unknownMethod: "Merge method"
        }
    }
}

public enum MergeRules {
    /// The first condition that blocks a merge, or nil when the PR can merge. In order: not a draft; base in the merge
    /// bases; CI green; review decision APPROVED; merge state CLEAN; no unresolved review thread; the required label,
    /// when one is set; a known merge method.
    public static func block(_ pr: PullRequest, settings s: MergeSettings) -> MergeBlock? {
        if pr.isDraft { return .draft }
        if !s.bases.contains(pr.base) { return .base(pr.base) }
        if !CI.green(rollup: pr.rollupState, allowWithoutChecks: s.allowWithoutChecks) { return .ciNotGreen }
        if pr.reviewDecision != "APPROVED" { return .notApproved(pr.reviewDecision) }
        if pr.mergeStateStatus != "CLEAN" { return .mergeState(pr.mergeStateStatus) }
        if pr.unresolvedThreads > 0 { return .unresolvedThreads(pr.unresolvedThreads) }
        if !s.requireLabel.isEmpty && !pr.labels.contains(s.requireLabel) { return .missingLabel(s.requireLabel) }
        if methodFlag(pr, settings: s) == nil { return .unknownMethod(method(pr, settings: s)) }
        return nil
    }

    /// The per-repo setting, else the repo's default merge method for the user.
    static func method(_ pr: PullRequest, settings s: MergeSettings) -> String {
        (s.method[pr.repo] ?? pr.defaultMergeMethod).uppercased()
    }

    /// The `gh pr merge` flag for the PR's method.
    public static func methodFlag(_ pr: PullRequest, settings s: MergeSettings) -> String? {
        ["MERGE": "--merge", "SQUASH": "--squash", "REBASE": "--rebase"][method(pr, settings: s)]
    }

    /// The `gh` arguments that merge the PR. `--match-head-commit` stops a merge of commits pushed after the check.
    /// Never `--admin`.
    public static func ghArguments(_ pr: PullRequest, settings s: MergeSettings) -> [String]? {
        guard let flag = methodFlag(pr, settings: s) else { return nil }
        return ["pr", "merge", String(pr.number), "-R", pr.repo, flag, "--match-head-commit", pr.headOid]
            + (s.deleteBranch ? ["--delete-branch"] : [])
    }
}

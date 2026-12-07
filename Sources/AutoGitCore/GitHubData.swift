import Foundation

/// One of the user's own open PRs.
public struct PullRequest: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public var repo: String
    public var number: Int
    public var title: String
    public var url: URL
    public var base: String
    public var isDraft: Bool
    public var updatedAt: Date
    /// APPROVED, CHANGES_REQUESTED, REVIEW_REQUIRED, or nil when the repo needs no review.
    public var reviewDecision: String?
    /// Distinct reviewers whose latest review is an approval.
    public var approvals: Int
    /// GitHub's check rollup state; nil when the head commit has no checks.
    public var rollupState: String?
    public var linearKeys: [String]
    public var headOid: String
    /// CLEAN when every branch protection rule holds, the branch is not behind, and there is no conflict.
    public var mergeStateStatus: String
    public var unresolvedThreads: Int
    public var labels: [String]
    /// MERGE, SQUASH or REBASE: the repo's default merge method for the user.
    public var defaultMergeMethod: String

    public var ci: CIState { CIState(rollup: rollupState) }

    public init(repo: String, number: Int, title: String, url: URL, base: String, isDraft: Bool, updatedAt: Date,
                reviewDecision: String?, approvals: Int, rollupState: String?, linearKeys: [String], headOid: String,
                mergeStateStatus: String, unresolvedThreads: Int, labels: [String], defaultMergeMethod: String) {
        self.repo = repo
        self.number = number
        self.title = title
        self.url = url
        self.base = base
        self.isDraft = isDraft
        self.updatedAt = updatedAt
        self.reviewDecision = reviewDecision
        self.approvals = approvals
        self.rollupState = rollupState
        self.linearKeys = linearKeys
        self.headOid = headOid
        self.mergeStateStatus = mergeStateStatus
        self.unresolvedThreads = unresolvedThreads
        self.labels = labels
        self.defaultMergeMethod = defaultMergeMethod
    }
}

/// One GraphQL call that feeds My PRs, the merge function and, when asked, the approve function.
public enum GitHubData {
    /// The search for teammates' PRs: open, not archived, in the owners' orgs, by any of the authors.
    public static func approveSearch(_ s: ApproveSettings) -> String {
        (["is:pr", "is:open", "archived:false"] + s.owners.map { "org:\($0)" } + s.authors.map { "author:\($0)" })
            .joined(separator: " ")
    }

    /// `gh api graphql -f query=<this> [-f q=<approveSearch>]`. `states: OPEN` leaves out closed and merged PRs.
    /// `viewer.pullRequests` answers in about 1.2 s, the search API in about 2 s (measured 2026-12-07), so My PRs
    /// asks without the approve search.
    /// shortcut: first 100 PRs of each list; page through if a list grows past that.
    public static func query(withApprove: Bool) -> String {
        let approve = withApprove ? """
          search(query: $q, type: ISSUE, first: 100) {
            nodes { ... on PullRequest {
              number title url isDraft baseRefName updatedAt author { login } repository { nameWithOwner }
              latestReviews(first: 100) { nodes { author { login } state } }
              commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 100) { nodes {
                __typename ... on CheckRun { status conclusion } ... on StatusContext { state } } } } } } }
            } }
          }
        """ : ""
        return """
        query\(withApprove ? "($q: String!)" : "") {
          viewer {
            login avatarUrl
            pullRequests(states: OPEN, first: 100, orderBy: {field: UPDATED_AT, direction: DESC}) {
              nodes {
                number title url isDraft baseRefName headRefName headRefOid body updatedAt reviewDecision mergeStateStatus
                repository { nameWithOwner isArchived viewerDefaultMergeMethod }
                labels(first: 20) { nodes { name } }
                reviewThreads(first: 100) { nodes { isResolved } }
                latestReviews(first: 100) { nodes { state author { login } } }
                commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
              }
            }
          }
        \(approve)
        }
        """
    }

    public struct Snapshot: Equatable, Sendable {
        public let user: GitHubUser
        public let prs: [PullRequest]
        public let approveCandidates: [ApproveCandidate]

        public init(user: GitHubUser, prs: [PullRequest], approveCandidates: [ApproveCandidate]) {
            self.user = user
            self.prs = prs
            self.approveCandidates = approveCandidates
        }
    }

    public struct QueryError: LocalizedError {
        public let errorDescription: String?
    }

    struct Response: Decodable {
        struct Nodes<T: Decodable>: Decodable { let nodes: [T] }
        struct Login: Decodable { let login: String }
        struct Review: Decodable {
            let state: String
            let author: Login?
        }
        struct Label: Decodable { let name: String }
        struct Thread: Decodable { let isResolved: Bool }
        struct Repo: Decodable {
            let nameWithOwner: String
            let isArchived: Bool?
            let viewerDefaultMergeMethod: String?
        }
        struct RollupState: Decodable { let state: String }
        struct RollupContexts: Decodable { let contexts: Nodes<Check> }
        struct Commit<R: Decodable>: Decodable {
            struct Inner: Decodable { let statusCheckRollup: R? }
            let commit: Inner
        }
        struct Mine: Decodable {
            let number: Int
            let title: String
            let url: URL
            let isDraft: Bool
            let baseRefName: String
            let headRefName: String
            let headRefOid: String
            let body: String?
            let updatedAt: Date
            let reviewDecision: String?
            let mergeStateStatus: String
            let repository: Repo
            let labels: Nodes<Label>
            let reviewThreads: Nodes<Thread>
            let latestReviews: Nodes<Review>
            let commits: Nodes<Commit<RollupState>>
        }
        /// A search hit; empty for a hit that is not a PR, so every field is optional.
        struct Theirs: Decodable {
            let number: Int?
            let title: String?
            let updatedAt: Date?
            let url: URL?
            let isDraft: Bool?
            let baseRefName: String?
            let author: Login?
            let repository: Repo?
            let latestReviews: Nodes<Review>?
            let commits: Nodes<Commit<RollupContexts>>?
        }
        struct Viewer: Decodable {
            let login: String
            let avatarUrl: URL?
            let pullRequests: Nodes<Mine>
        }
        struct DataField: Decodable {
            let viewer: Viewer
            let search: Nodes<Theirs>?
        }
        struct GraphQLError: Decodable { let message: String }
        let data: DataField?
        let errors: [GraphQLError]?
    }

    /// Parses the response. My PRs: repos that are not archived, newest update first.
    public static func parse(_ json: Data, teamKeys: [String] = []) throws -> Snapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let r = try decoder.decode(Response.self, from: json)
        if let errors = r.errors, !errors.isEmpty {
            throw QueryError(errorDescription: errors.map(\.message).joined(separator: "\n"))
        }
        guard let data = r.data else { throw QueryError(errorDescription: "GitHub returned no data.") }
        let v = data.viewer
        let prs = v.pullRequests.nodes.filter { $0.repository.isArchived != true }.map { n in
            let approvers = Set(n.latestReviews.nodes.filter { $0.state == "APPROVED" }.compactMap { $0.author?.login.lowercased() })
            return PullRequest(repo: n.repository.nameWithOwner, number: n.number, title: n.title, url: n.url,
                               base: n.baseRefName, isDraft: n.isDraft, updatedAt: n.updatedAt,
                               reviewDecision: n.reviewDecision, approvals: approvers.count,
                               rollupState: n.commits.nodes.last?.commit.statusCheckRollup?.state,
                               linearKeys: LinearKeys.extract(title: n.title, branch: n.headRefName, body: n.body ?? "",
                                                              teamKeys: teamKeys),
                               headOid: n.headRefOid, mergeStateStatus: n.mergeStateStatus,
                               unresolvedThreads: n.reviewThreads.nodes.filter { !$0.isResolved }.count,
                               labels: n.labels.nodes.map(\.name),
                               defaultMergeMethod: n.repository.viewerDefaultMergeMethod ?? "MERGE")
        }
        .sorted { $0.updatedAt > $1.updatedAt }
        let candidates = (data.search?.nodes ?? []).compactMap { n -> ApproveCandidate? in
            guard let number = n.number, let url = n.url, let author = n.author?.login, let repo = n.repository,
                  let isDraft = n.isDraft, let base = n.baseRefName else { return nil }
            return ApproveCandidate(
                number: number, url: url, repo: repo.nameWithOwner, author: author, isDraft: isDraft, base: base,
                latestReviews: (n.latestReviews?.nodes ?? []).compactMap { r in r.author.map { .init(login: $0.login, state: r.state) } },
                checks: n.commits?.nodes.last?.commit.statusCheckRollup?.contexts.nodes ?? [],
                title: n.title ?? "", updatedAt: n.updatedAt)
        }
        return Snapshot(user: GitHubUser(login: v.login, avatarURL: v.avatarUrl), prs: prs, approveCandidates: candidates)
    }

    /// For the menu, for example "5 open, 1 failing".
    public static func countsText(_ prs: [PullRequest]) -> String {
        let failing = prs.filter { $0.ci == .failing }.count
        return "\(prs.count) open" + (failing > 0 ? ", \(failing) failing" : "")
    }
}

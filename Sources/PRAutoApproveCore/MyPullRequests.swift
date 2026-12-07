import Foundation

/// CI state of a PR's head commit, by the same rules as the script's `ci_green`.
public enum CIState: String, Sendable {
    case passing, failing, pending, none

    static let green: Set<String> = ["SUCCESS", "SKIPPED", "NEUTRAL"]

    struct Context: Decodable {
        let __typename: String
        let status: String?
        let conclusion: String?
        let state: String?
    }

    /// Failing wins over pending: one red check is the news, whatever still runs.
    init(contexts: [Context]) {
        if contexts.isEmpty { self = .none; return }
        var pending = false
        for c in contexts {
            if c.__typename == "StatusContext" {
                switch c.state {
                case "SUCCESS": break
                case "PENDING", "EXPECTED": pending = true
                default: self = .failing; return
                }
            } else if c.status != "COMPLETED" {
                pending = true
            } else if !Self.green.contains(c.conclusion ?? "") {
                self = .failing; return
            }
        }
        self = pending ? .pending : .passing
    }
}

/// One of the user's own open PRs.
public struct PullRequest: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let repo: String
    public let number: Int
    public let title: String
    public let url: URL
    public let base: String
    public let isDraft: Bool
    public let updatedAt: Date
    /// APPROVED, CHANGES_REQUESTED, REVIEW_REQUIRED, or nil when the repo needs no review.
    public let reviewDecision: String?
    /// Distinct reviewers whose latest review is an approval.
    public let approvals: Int
    public let ci: CIState
    /// Linear issue keys from the title, head branch and body; at most 3.
    public let linearKeys: [String]
}

public enum MyPullRequests {
    /// `gh api graphql -f query=<this>`. One call for all PRs.
    /// shortcut: first 100 PRs and first 100 checks per PR; page through if a PR or the list grows past that.
    public static let query = """
    query {
      search(query: "is:pr is:open author:@me archived:false", type: ISSUE, first: 100) {
        nodes {
          ... on PullRequest {
            number title url isDraft baseRefName headRefName body updatedAt reviewDecision
            repository { nameWithOwner }
            latestReviews(first: 100) { nodes { state author { login } } }
            commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 100) { nodes {
              __typename
              ... on CheckRun { status conclusion }
              ... on StatusContext { state }
            } } } } } }
          }
        }
      }
    }
    """

    struct Response: Decodable {
        struct Nodes<T: Decodable>: Decodable { let nodes: [T] }
        struct Search: Decodable { let search: Nodes<Node> }
        struct GraphQLError: Decodable { let message: String }
        struct Review: Decodable {
            struct Author: Decodable { let login: String }
            let state: String
            let author: Author?
        }
        struct Commit: Decodable {
            struct Rollup: Decodable { let contexts: Nodes<CIState.Context> }
            struct Inner: Decodable { let statusCheckRollup: Rollup? }
            let commit: Inner
        }
        struct Repo: Decodable { let nameWithOwner: String }
        struct Node: Decodable {
            let number: Int
            let title: String
            let url: URL
            let isDraft: Bool
            let baseRefName: String
            let headRefName: String
            let body: String?
            let updatedAt: Date
            let reviewDecision: String?
            let repository: Repo
            let latestReviews: Nodes<Review>
            let commits: Nodes<Commit>
        }
        let data: Search?
        let errors: [GraphQLError]?
    }

    public struct QueryError: LocalizedError {
        public let errorDescription: String?
    }

    /// Parses the GraphQL response; newest update first.
    public static func parse(_ json: Data, teamKeys: [String] = []) throws -> [PullRequest] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let r = try decoder.decode(Response.self, from: json)
        if let errors = r.errors, !errors.isEmpty {
            throw QueryError(errorDescription: errors.map(\.message).joined(separator: "\n"))
        }
        guard let data = r.data else { throw QueryError(errorDescription: "GitHub returned no data.") }
        return data.search.nodes.map { n in
            let approvers = Set(n.latestReviews.nodes.filter { $0.state == "APPROVED" }.compactMap { $0.author?.login.lowercased() })
            let contexts = n.commits.nodes.last?.commit.statusCheckRollup?.contexts.nodes ?? []
            return PullRequest(repo: n.repository.nameWithOwner, number: n.number, title: n.title, url: n.url,
                               base: n.baseRefName, isDraft: n.isDraft, updatedAt: n.updatedAt,
                               reviewDecision: n.reviewDecision, approvals: approvers.count, ci: CIState(contexts: contexts),
                               linearKeys: LinearKeys.extract(title: n.title, branch: n.headRefName, body: n.body ?? "",
                                                              teamKeys: teamKeys))
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// For the menu, for example "5 open, 1 failing".
    public static func countsText(_ prs: [PullRequest]) -> String {
        let failing = prs.filter { $0.ci == .failing }.count
        return "\(prs.count) open" + (failing > 0 ? ", \(failing) failing" : "")
    }
}

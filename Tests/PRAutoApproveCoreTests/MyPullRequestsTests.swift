import Foundation
import Testing
@testable import PRAutoApproveCore

private func node(_ n: Int, updated: String, reviews: String = "[]", checks: String?) -> String {
    let rollup = checks.map { #"{"contexts": {"nodes": \#($0)}}"# } ?? "null"
    return """
    {"number": \(n), "title": "PR \(n)", "url": "https://github.com/o/r/pull/\(n)", "isDraft": false,
     "baseRefName": "dev", "headRefName": "henry/abc-\(n)-fix", "body": "See https://github.com/o/r/pull/ABC-1", "updatedAt": "\(updated)", "reviewDecision": "REVIEW_REQUIRED",
     "repository": {"nameWithOwner": "o/r"}, "latestReviews": {"nodes": \(reviews)},
     "commits": {"nodes": [{"commit": {"statusCheckRollup": \(rollup)}}]}}
    """
}

private func response(_ nodes: String...) -> Data {
    Data(#"{"data": {"search": {"nodes": [\#(nodes.joined(separator: ","))]}}}"#.utf8)
}

private let ok = #"{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "SUCCESS"}"#
private let skipped = #"{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "SKIPPED"}"#
private let failed = #"{"__typename": "CheckRun", "status": "COMPLETED", "conclusion": "FAILURE"}"#
private let running = #"{"__typename": "CheckRun", "status": "IN_PROGRESS", "conclusion": null}"#
private let statusOK = #"{"__typename": "StatusContext", "state": "SUCCESS"}"#
private let statusPending = #"{"__typename": "StatusContext", "state": "PENDING"}"#
private let statusError = #"{"__typename": "StatusContext", "state": "ERROR"}"#

private func ci(_ checks: String?) throws -> CIState {
    try #require(MyPullRequests.parse(response(node(1, updated: "2026-12-07T10:00:00Z", checks: checks))).first).ci
}

@Test func ciStateFollowsScriptRules() throws {
    #expect(try ci(nil) == .none)
    #expect(try ci("[]") == .none)
    #expect(try ci("[\(ok),\(skipped),\(statusOK)]") == .passing)
    #expect(try ci("[\(ok),\(running)]") == .pending)
    #expect(try ci("[\(ok),\(statusPending)]") == .pending)
    #expect(try ci("[\(running),\(failed)]") == .failing)
    #expect(try ci("[\(statusError)]") == .failing)
}

@Test func approvalsCountDistinctApprovers() throws {
    let reviews = """
    [{"state": "APPROVED", "author": {"login": "alice"}}, {"state": "APPROVED", "author": {"login": "Alice"}},
     {"state": "CHANGES_REQUESTED", "author": {"login": "bob"}}, {"state": "COMMENTED", "author": {"login": "carol"}},
     {"state": "APPROVED", "author": null}, {"state": "APPROVED", "author": {"login": "dave"}}]
    """
    let pr = try #require(MyPullRequests.parse(response(node(1, updated: "2026-12-07T10:00:00Z", reviews: reviews, checks: nil))).first)
    #expect(pr.approvals == 2)
}

@Test func newestUpdateFirst() throws {
    let prs = try MyPullRequests.parse(response(
        node(1, updated: "2026-12-05T10:00:00Z", checks: nil),
        node(2, updated: "2026-12-07T10:00:00Z", checks: "[\(failed)]"),
        node(3, updated: "2026-12-06T10:00:00Z", checks: nil)))
    #expect(prs.map(\.number) == [2, 3, 1])
    #expect(MyPullRequests.countsText(prs) == "3 open, 1 failing")
}

@Test func graphQLErrorsThrow() {
    let data = Data(#"{"data": null, "errors": [{"message": "Bad credentials"}]}"#.utf8)
    #expect(throws: MyPullRequests.QueryError.self) { try MyPullRequests.parse(data) }
}

@Test func parseAddsLinearKeysFromBranch() throws {
    let pr = try #require(MyPullRequests.parse(response(node(42, updated: "2026-12-07T10:00:00Z", checks: nil))).first)
    #expect(pr.linearKeys == ["ABC-42"])
    let filtered = try #require(MyPullRequests.parse(response(node(42, updated: "2026-12-07T10:00:00Z", checks: nil)), teamKeys: ["XYZ"]).first)
    #expect(filtered.linearKeys.isEmpty)
}

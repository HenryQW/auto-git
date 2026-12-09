import Foundation
import Testing
@testable import AutoGitCore

@Test func ciGreenRules() {
    #expect(CI.green(rollup: "SUCCESS", allowWithoutChecks: false))
    #expect(!CI.green(rollup: "PENDING", allowWithoutChecks: true))
    #expect(!CI.green(rollup: nil, allowWithoutChecks: false))
    #expect(CI.green(rollup: nil, allowWithoutChecks: true))
    #expect(CIState(rollup: "ERROR") == .failing && CIState(rollup: "EXPECTED") == .pending && CIState(rollup: nil) == .none)
}

// MARK: Approve

private func candidate(isDraft: Bool = false, base: String = "dev", reviews: [ApproveCandidate.Review] = [],
                       rollup: String? = "SUCCESS", title: String = "", body: String = "") -> ApproveCandidate {
    ApproveCandidate(number: 1, url: URL(string: "https://github.com/o/r/pull/1")!, repo: "o/r", author: "alice",
                     isDraft: isDraft, base: base, latestReviews: reviews, rollupState: rollup, title: title, body: body)
}

private var approveSettings: ApproveSettings {
    var s = ApproveSettings()
    s.excludeBases = ["master"]
    return s
}

@Test func greenPRIsApproved() {
    #expect(ApproveRules.decide(candidate(), me: "me", settings: approveSettings) == nil)
}

@Test func skipKeywordsMatchTitleOrBodyInAnyCase() {
    var s = approveSettings
    s.skipKeywords = ["wip", "Do Not Approve"]
    #expect(ApproveRules.decide(candidate(title: "[WIP] Add export"), me: "me", settings: s) == "title has \"wip\"")
    #expect(ApproveRules.decide(candidate(body: "Hold on.\nDO NOT APPROVE yet"), me: "me", settings: s)
            == "body has \"Do Not Approve\"")
    #expect(ApproveRules.decide(candidate(title: "Add export", body: "Ready for review"), me: "me", settings: s) == nil)
    // Without keywords, the same text approves.
    #expect(ApproveRules.decide(candidate(title: "[WIP] Add export"), me: "me", settings: approveSettings) == nil)
}

@Test func everyApproveSkipReason() {
    #expect(ApproveRules.decide(candidate(isDraft: true), me: "me", settings: approveSettings) == "draft")
    #expect(ApproveRules.decide(candidate(base: "master"), me: "me", settings: approveSettings) == "base master excluded")
    let mine = [ApproveCandidate.Review(login: "Me", state: "APPROVED")]
    #expect(ApproveRules.decide(candidate(reviews: mine), me: "me", settings: approveSettings) == "already approved")
    #expect(ApproveRules.decide(candidate(rollup: "PENDING"), me: "me", settings: approveSettings) == "CI running")
    #expect(ApproveRules.decide(candidate(rollup: "ERROR"), me: "me", settings: approveSettings) == "CI failing")
    #expect(ApproveRules.decide(candidate(rollup: nil), me: "me", settings: approveSettings) == "no checks")
}

@Test func approveSettingsRelaxRules() {
    var s = approveSettings
    s.skipDrafts = false
    s.approveWithoutChecks = true
    #expect(ApproveRules.decide(candidate(isDraft: true, rollup: nil), me: "me", settings: s) == nil)
    s.requireCIGreen = false
    #expect(ApproveRules.decide(candidate(rollup: "FAILURE"), me: "me", settings: s) == nil)
    let dismissed = [ApproveCandidate.Review(login: "me", state: "DISMISSED")]
    #expect(ApproveRules.decide(candidate(reviews: dismissed), me: "me", settings: approveSettings) == nil)
}

// MARK: Merge

func mergeablePR() -> PullRequest {
    PullRequest(repo: "o/r", number: 7, title: "fix", url: URL(string: "https://github.com/o/r/pull/7")!, base: "dev",
                isDraft: false, updatedAt: Date(timeIntervalSince1970: 0), reviewDecision: "APPROVED", approvals: 1,
                rollupState: "SUCCESS", linearKeys: [], headOid: "abc123", mergeStateStatus: "CLEAN",
                unresolvedThreads: 0, labels: ["automerge"], defaultMergeMethod: "SQUASH")
}

@Test func mergeablePRMergesWithRepoDefault() {
    let pr = mergeablePR()
    #expect(MergeRules.block(pr, settings: MergeSettings()) == nil)
    #expect(MergeRules.ghArguments(pr, settings: MergeSettings())
        == ["pr", "merge", "7", "-R", "o/r", "--squash", "--match-head-commit", "abc123"])
}

@Test func eachMergeConditionAloneBlocks() {
    let s = MergeSettings()
    var pr = mergeablePR(); pr.isDraft = true
    #expect(MergeRules.block(pr, settings: s) == .draft)
    pr = mergeablePR(); pr.base = "staging"
    #expect(MergeRules.block(pr, settings: s) == .base("staging"))
    pr = mergeablePR(); pr.base = "main"
    #expect(MergeRules.block(pr, settings: s) == .base("main"))
    pr = mergeablePR(); pr.rollupState = "FAILURE"
    #expect(MergeRules.block(pr, settings: s) == .ciFailing)
    pr = mergeablePR(); pr.rollupState = "ERROR"
    #expect(MergeRules.block(pr, settings: s) == .ciFailing)
    pr = mergeablePR(); pr.rollupState = "PENDING"
    #expect(MergeRules.block(pr, settings: s) == .ciRunning)
    pr = mergeablePR(); pr.rollupState = "EXPECTED"
    #expect(MergeRules.block(pr, settings: s) == .ciRunning)
    pr = mergeablePR(); pr.rollupState = nil
    #expect(MergeRules.block(pr, settings: s) == .noChecks)
    #expect([MergeBlock.ciFailing, .ciRunning, .noChecks].map(\.text) == ["CI failing", "CI running", "no checks"])
    pr = mergeablePR(); pr.reviewDecision = "REVIEW_REQUIRED"
    #expect(MergeRules.block(pr, settings: s) == .notApproved("REVIEW_REQUIRED"))
    pr = mergeablePR(); pr.reviewDecision = nil
    #expect(MergeRules.block(pr, settings: s) == .notApproved(nil))
    pr = mergeablePR(); pr.mergeStateStatus = "BEHIND"
    #expect(MergeRules.block(pr, settings: s) == .mergeState("BEHIND"))
    pr = mergeablePR(); pr.mergeStateStatus = "BLOCKED"
    #expect(MergeRules.block(pr, settings: s) == .mergeState("BLOCKED"))
    pr = mergeablePR(); pr.unresolvedThreads = 2
    #expect(MergeRules.block(pr, settings: s) == .unresolvedThreads(2))
    var labelled = s; labelled.requireLabel = "ready"
    #expect(MergeRules.block(mergeablePR(), settings: labelled) == .missingLabel("ready"))
    pr = mergeablePR(); pr.defaultMergeMethod = "FAST_FORWARD"
    #expect(MergeRules.block(pr, settings: s) == .unknownMethod("FAST_FORWARD"))
}

@Test func mergeSettingsRelaxOnlyWhatTheyName() {
    var s = MergeSettings()
    s.allowWithoutChecks = true
    var pr = mergeablePR(); pr.rollupState = nil
    #expect(MergeRules.block(pr, settings: s) == nil)
    pr.rollupState = "FAILURE"
    #expect(MergeRules.block(pr, settings: s) == .ciFailing)
    s.bases.append("staging")
    pr = mergeablePR(); pr.base = "staging"
    #expect(MergeRules.block(pr, settings: s) == nil)
}

@Test func methodChoice() {
    var s = MergeSettings()
    #expect(MergeRules.methodFlag(mergeablePR(), settings: s) == "--squash")
    s.method = ["o/r": "rebase"]
    #expect(MergeRules.methodFlag(mergeablePR(), settings: s) == "--rebase")
    s.method = ["other/repo": "merge"]
    #expect(MergeRules.methodFlag(mergeablePR(), settings: s) == "--squash")
    var pr = mergeablePR(); pr.defaultMergeMethod = "MERGE"
    #expect(MergeRules.methodFlag(pr, settings: MergeSettings()) == "--merge")
    s = MergeSettings(); s.deleteBranch = true
    #expect(MergeRules.ghArguments(mergeablePR(), settings: s)?.last == "--delete-branch")
    #expect(!(MergeRules.ghArguments(mergeablePR(), settings: s) ?? []).contains("--admin"))
}

@Test func updateBranchMergesTheBaseAndNeverRebases() {
    #expect(MergeRules.updateBranchArguments(mergeablePR()) == ["pr", "update-branch", "7", "-R", "o/r"])
}

@Test func theBlockThatTheUserMustActOnComesFirst() {
    let s = MergeSettings()
    // Conflicts (red) before a missing review (grey, waiting on others).
    var pr = mergeablePR(); pr.reviewDecision = "REVIEW_REQUIRED"; pr.mergeStateStatus = "DIRTY"
    #expect(MergeRules.block(pr, settings: s) == .mergeState("DIRTY"))
    // Behind base (the user's move) before CI that still runs (blue).
    pr = mergeablePR(); pr.rollupState = "PENDING"; pr.mergeStateStatus = "BEHIND"
    #expect(MergeRules.block(pr, settings: s) == .mergeState("BEHIND"))
    // Same colour: the order of the rule list decides, so CI failing stays before conflicts.
    pr = mergeablePR(); pr.rollupState = "FAILURE"; pr.mergeStateStatus = "DIRTY"
    #expect(MergeRules.block(pr, settings: s) == .ciFailing)
    // BLOCKED says nothing that "needs approval" does not; alone it stays.
    pr = mergeablePR(); pr.reviewDecision = "REVIEW_REQUIRED"; pr.mergeStateStatus = "BLOCKED"
    #expect(MergeRules.blocks(pr, settings: s) == [.notApproved("REVIEW_REQUIRED")])
    pr = mergeablePR(); pr.mergeStateStatus = "BLOCKED"
    #expect(MergeRules.blocks(pr, settings: s) == [.mergeState("BLOCKED")])
    // A draft is always a draft: its row is in Drafts and shows no reason.
    pr = mergeablePR(); pr.isDraft = true; pr.mergeStateStatus = "DIRTY"
    #expect(MergeRules.block(pr, settings: s) == .draft)
}

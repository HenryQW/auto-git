import Foundation
import Testing
@testable import AutoGitCore

private let ok = Check("CheckRun", status: "COMPLETED", conclusion: "SUCCESS")
private let skipped = Check("CheckRun", status: "COMPLETED", conclusion: "SKIPPED")
private let statusOK = Check("StatusContext", state: "SUCCESS")
private let running = Check("CheckRun", status: "IN_PROGRESS")
private let failed = Check("CheckRun", status: "COMPLETED", conclusion: "FAILURE")
private let statusPending = Check("StatusContext", state: "PENDING")

@Test func ciGreenRules() {
    #expect(CI.green([ok, skipped, statusOK], allowWithoutChecks: false))
    #expect(!CI.green([ok, running], allowWithoutChecks: false))
    #expect(!CI.green([ok, failed], allowWithoutChecks: false))
    #expect(!CI.green([ok, statusPending], allowWithoutChecks: false))
    #expect(!CI.green([], allowWithoutChecks: false))
    #expect(CI.green([], allowWithoutChecks: true))
    #expect(CI.green(rollup: "SUCCESS", allowWithoutChecks: false))
    #expect(!CI.green(rollup: "PENDING", allowWithoutChecks: true))
    #expect(!CI.green(rollup: nil, allowWithoutChecks: false))
    #expect(CI.green(rollup: nil, allowWithoutChecks: true))
    #expect(CIState(rollup: "ERROR") == .failing && CIState(rollup: "EXPECTED") == .pending && CIState(rollup: nil) == .none)
}

// MARK: Approve

private func candidate(isDraft: Bool = false, base: String = "dev", reviews: [ApproveCandidate.Review] = [],
                       checks: [Check] = [ok, skipped, statusOK]) -> ApproveCandidate {
    ApproveCandidate(number: 1, url: URL(string: "https://github.com/o/r/pull/1")!, repo: "o/r", author: "alice",
                     isDraft: isDraft, base: base, latestReviews: reviews, checks: checks)
}

private var approveSettings: ApproveSettings {
    var s = ApproveSettings()
    s.excludeBases = ["master"]
    return s
}

@Test func greenPRIsApproved() {
    #expect(ApproveRules.decide(candidate(), me: "me", settings: approveSettings) == nil)
}

@Test func everyApproveSkipReason() {
    #expect(ApproveRules.decide(candidate(isDraft: true), me: "me", settings: approveSettings) == "draft")
    #expect(ApproveRules.decide(candidate(base: "master"), me: "me", settings: approveSettings) == "base master excluded")
    let mine = [ApproveCandidate.Review(login: "Me", state: "APPROVED")]
    #expect(ApproveRules.decide(candidate(reviews: mine), me: "me", settings: approveSettings) == "already approved")
    #expect(ApproveRules.decide(candidate(checks: [failed]), me: "me", settings: approveSettings) == "CI not green yet")
    #expect(ApproveRules.decide(candidate(checks: []), me: "me", settings: approveSettings) == "CI not green yet")
}

@Test func approveSettingsRelaxRules() {
    var s = approveSettings
    s.skipDrafts = false
    s.approveWithoutChecks = true
    #expect(ApproveRules.decide(candidate(isDraft: true, checks: []), me: "me", settings: s) == nil)
    s.requireCIGreen = false
    #expect(ApproveRules.decide(candidate(checks: [failed]), me: "me", settings: s) == nil)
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
    #expect(MergeRules.block(pr, settings: s) == .ciNotGreen)
    pr = mergeablePR(); pr.rollupState = "PENDING"
    #expect(MergeRules.block(pr, settings: s) == .ciNotGreen)
    pr = mergeablePR(); pr.rollupState = nil
    #expect(MergeRules.block(pr, settings: s) == .ciNotGreen)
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
    #expect(MergeRules.block(pr, settings: s) == .ciNotGreen)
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

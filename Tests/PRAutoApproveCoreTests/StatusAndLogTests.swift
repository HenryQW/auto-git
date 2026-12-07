import Foundation
import Testing
@testable import PRAutoApproveCore

@Test func notLoadedIsStopped() {
    let out = "Bad request.\nCould not find service \"com.henryqw.pr-autoapprove\" in domain for user gui: 501\n"
    #expect(JobStatus.parse(status: 113, output: out) == .stopped)
}

@Test func loadedReadsTopLevelStateOnly() {
    let out = """
    gui/501/com.henryqw.pr-autoapprove = {
    \tactive count = 0
    \tstate = not running
    \tendpoints = {
    \t\tstate = running
    \t}
    \truns = 3
    \tlast exit code = 1
    }
    """
    #expect(JobStatus.parse(status: 0, output: out) == .loaded(running: false, lastExitCode: "1"))
    #expect(JobStatus.parse(status: 0, output: "\tstate = running\n") == .loaded(running: true, lastExitCode: nil))
}

@Test func otherLaunchctlFailureIsUnknown() {
    #expect(JobStatus.parse(status: 5, output: "Input/output error") == nil)
}

@Test func summaryCountsOnlyTheLastRun() throws {
    let log = """
    2026-12-07T10:00:00Z approved https://github.com/o/r/pull/1 (alice)
    2026-12-07T10:10:00Z skip https://github.com/o/r/pull/2 (bob): CI not green yet
    2026-12-07T10:10:00Z approved https://github.com/o/r/pull/3 (alice)
    Traceback (most recent call last):
    2026-12-07T10:10:00Z error https://github.com/o/r/pull/4: HTTP 422
    2026-12-07T10:10:00Z skip https://github.com/o/r/pull/5 (bob): draft
    """
    let s = try #require(RunSummary(log: log))
    #expect(s.date == Date(timeIntervalSince1970: 1796638200))
    #expect(s.counts == [.approved: 1, .skip: 2, .error: 1])
    #expect(s.countsText == "1 approved, 2 skipped, 1 error")
    #expect(RunSummary(log: "") == nil)
    #expect(RunSummary(log: "Traceback\n  File x\n") == nil)
}

@Test func lineParseKeepsTextAfterKind() throws {
    let l = try #require(LogLine.parse("2026-12-07T10:00:00Z would approve https://x/pull/1 (alice)"))
    #expect(l.kind == .wouldApprove)
    #expect(l.text == "https://x/pull/1 (alice)")
    #expect(LogLine.parse("2026-12-07T10:00:00Z something else") == nil)
}

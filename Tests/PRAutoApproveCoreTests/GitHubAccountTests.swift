import Foundation
import Testing
@testable import PRAutoApproveCore

private let ok = CommandResult(status: 0, out: "", err: "")
private let userJSON = #"{"login": "octo-cat", "id": 1, "avatar_url": "https://avatars.githubusercontent.com/u/1?v=4"}"#

@Test func findsGHInHomebrewThenPath() {
    #expect(GitHubState.findGH(path: "/usr/bin:/opt/x/bin", isExecutable: { $0 == "/opt/x/bin/gh" }) == "/opt/x/bin/gh")
    #expect(GitHubState.findGH(path: "/opt/x/bin", isExecutable: { _ in true }) == "/opt/homebrew/bin/gh")
    #expect(GitHubState.findGH(path: "/usr/bin", isExecutable: { _ in false }) == nil)
}

@Test func missingBinaryIsNotInstalled() {
    let s = GitHubState.detect(ghPath: nil, authStatus: nil, user: nil)
    #expect(s == .notInstalled)
    #expect(s.blocksJob)
}

@Test func authStatusFailureIsNotSignedIn() {
    let auth = CommandResult(status: 1, out: "", err: "You are not logged into any GitHub hosts.")
    let s = GitHubState.detect(ghPath: "/opt/homebrew/bin/gh", authStatus: auth, user: nil)
    #expect(s == .notSignedIn)
    #expect(s.blocksJob)
}

@Test func successGivesUser() throws {
    let s = GitHubState.detect(ghPath: "/gh", authStatus: ok, user: CommandResult(status: 0, out: userJSON, err: ""))
    #expect(s == .signedIn(GitHubUser(login: "octo-cat", avatarURL: URL(string: "https://avatars.githubusercontent.com/u/1?v=4"))))
    #expect(!s.blocksJob)
}

@Test func otherErrorsAreFailedWithText() {
    let api = CommandResult(status: 1, out: "", err: "HTTP 502")
    guard case .failed(let text) = GitHubState.detect(ghPath: "/gh", authStatus: ok, user: api) else { Issue.record(); return }
    #expect(text.contains("HTTP 502"))
    guard case .failed = GitHubState.detect(ghPath: "/gh", authStatus: ok, user: CommandResult(status: 0, out: "{}", err: "")) else {
        Issue.record(); return
    }
    #expect(!GitHubState.failed("x").blocksJob)
}

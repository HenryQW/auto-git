import Foundation
import Testing
@testable import AutoGitCore

@Test func lineParseKeepsTextAfterKind() throws {
    let l = try #require(LogLine.parse("2026-12-07T10:00:00Z would approve https://x/pull/1 (alice)"))
    #expect(l.kind == .wouldApprove)
    #expect(l.text == "https://x/pull/1 (alice)")
    #expect(LogLine.parse("2026-12-07T10:00:00Z something else") == nil)
}

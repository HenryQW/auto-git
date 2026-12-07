import Foundation
import Testing
@testable import PRAutoApproveCore

private let sample = """
{"authors": ["alice", "bob-x"], "owners": ["Acme"], "skip_drafts": false, "require_ci_green": true,
 "approve_without_checks": false, "exclude_bases": ["main"], "review_body": "ok", "future_key": {"a": [1, 2]}}
"""

@Test func loadReadsKnownKeys() throws {
    let f = try ConfigDocument(data: Data(sample.utf8)).fields
    #expect(f.authors == ["alice", "bob-x"])
    #expect(f.owners == ["Acme"])
    #expect(f.skipDrafts == false)
    #expect(f.excludeBases == ["main"])
    #expect(f.reviewBody == "ok")
}

@Test func missingKeysTakeScriptDefaults() throws {
    let f = try ConfigDocument(data: Data(#"{"authors": []}"#.utf8)).fields
    #expect(f.skipDrafts && f.requireCIGreen && !f.approveWithoutChecks && f.excludeBases.isEmpty)
}

@Test func wrongTypeIsAnError() {
    #expect(throws: ConfigError.wrongType("authors")) { try ConfigDocument(data: Data(#"{"authors": "alice"}"#.utf8)) }
    #expect(throws: ConfigError.notAnObject) { try ConfigDocument(data: Data("[1]".utf8)) }
}

@Test func saveKeepsUnknownKeysAndWritesEdits() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "config-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(sample.utf8).write(to: url)
    let doc = try ConfigDocument.load(from: url)
    var f = doc.fields
    f.authors.append(" carol ")
    f.approveWithoutChecks = true
    try doc.save(f, to: url)

    let raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    #expect((raw["future_key"] as? [String: Any])?["a"] as? [Int] == [1, 2])
    #expect(raw["approve_without_checks"] as? Bool == true)
    let back = try ConfigDocument.load(from: url).fields
    #expect(back.authors == ["alice", "bob-x", "carol"])
}

@Test func saveRefusesInvalidListAndLeavesFile() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "config-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(sample.utf8).write(to: url)
    let doc = try ConfigDocument.load(from: url)
    var f = doc.fields
    f.authors.append("ALICE")
    #expect(throws: ConfigError.duplicate("ALICE")) { try doc.save(f, to: url) }
    #expect(try Data(contentsOf: url) == Data(sample.utf8))
}

@Test func loginRules() throws {
    for ok in ["a", "a1-b2", "A-b-C", String(repeating: "x", count: 39)] { #expect(Validation.isValidLogin(ok), "\(ok)") }
    for bad in ["", "-a", "a-", "a--b", "a b", "a_b", "a.b", String(repeating: "x", count: 40)] {
        #expect(!Validation.isValidLogin(bad), "\(bad)")
    }
    #expect(try Validation.add(login: "  bob  ", to: ["alice"]) == ["alice", "bob"])
    #expect(throws: ConfigError.duplicate("Alice")) { try Validation.add(login: "Alice", to: ["alice"]) }
    #expect(throws: ConfigError.empty) { try Validation.add(login: "   ", to: []) }
    #expect(throws: ConfigError.invalidLogin("a_b")) { try Validation.add(login: "a_b", to: []) }
}

@Test func branchRules() throws {
    #expect(try Validation.add(branch: " release/1.0 ", to: []) == ["release/1.0"])
    #expect(throws: ConfigError.invalidBranch("a b")) { try Validation.add(branch: "a b", to: []) }
    #expect(throws: ConfigError.duplicate("main")) { try Validation.add(branch: "main", to: ["main"]) }
}

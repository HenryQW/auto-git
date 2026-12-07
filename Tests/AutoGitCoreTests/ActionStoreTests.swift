import Foundation
import SQLite3
import Testing
@testable import AutoGitCore

private func tempDB() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "auto-git-\(UUID().uuidString)/actions.sqlite")
}

@Test func storeCreatesSchemaInAnEmptyFile() throws {
    let path = tempDB()
    try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: path.path, contents: Data())
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }

    let store = try ActionStore(path: path)
    #expect(try store.all().isEmpty)

    var db: OpaquePointer?
    #expect(sqlite3_open(path.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    var s: OpaquePointer?
    #expect(sqlite3_prepare_v2(db, "SELECT name FROM pragma_table_info('actions') ORDER BY cid", -1, &s, nil) == SQLITE_OK)
    defer { sqlite3_finalize(s) }
    var columns: [String] = []
    while sqlite3_step(s) == SQLITE_ROW { columns.append(String(cString: sqlite3_column_text(s, 0))) }
    #expect(columns == ["id", "at", "pass_started", "kind", "repo", "number", "url", "ok", "detail", "dry_run", "source"])
    #expect(sqlite3_prepare_v2(db, "PRAGMA journal_mode", -1, &s, nil) == SQLITE_OK)
    #expect(sqlite3_step(s) == SQLITE_ROW)
    #expect(String(cString: sqlite3_column_text(s, 0)) == "wal")
}

@Test func storeReadsBackWhatItInserts() throws {
    let path = tempDB()
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    let started = Date(timeIntervalSince1970: 1796654936)
    let pr = ApproveCandidate(number: 7, url: URL(string: "https://github.com/o/r/pull/7")!, repo: "o/r", author: "alice",
                              isDraft: false, base: "dev", latestReviews: [], checks: [])
    let approved = Pass.Action.approve(pr).record(error: nil, at: started.addingTimeInterval(2), passStarted: started,
                                                  dryRun: false, source: "app")
    let skipped = Pass.Action.skip(url: URL(string: "https://github.com/o/r/pull/9")!, who: "bob", reason: "draft")
        .record(error: nil, at: started.addingTimeInterval(3), passStarted: started, dryRun: true, source: "cli")
    let failed = Pass.Action.approve(pr).record(error: "status 1: HTTP 422", at: started.addingTimeInterval(4),
                                                passStarted: started, dryRun: false, source: "app")
    let fetchError = ActionRecord(at: started, passStarted: started, kind: .error, repo: nil, number: nil, url: nil,
                                  ok: false, detail: "not signed in", dryRun: false, source: "app")

    do {
        let store = try ActionStore(path: path)
        for r in [approved, skipped, failed, fetchError] { try store.insert(r) }
    }
    let rows = try ActionStore(path: path).all()
    #expect(rows == [approved, skipped, failed, fetchError])
    #expect(approved.detail == "approved https://github.com/o/r/pull/7 (alice)")
    #expect(skipped.repo == "o/r" && skipped.number == 9 && skipped.detail == "skip https://github.com/o/r/pull/9 (bob): draft")
    #expect(failed.ok == false && failed.detail == "status 1: HTTP 422")
}

@Test func summaryCountsOnlyTheLastLivePass() throws {
    let path = tempDB()
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    let store = try ActionStore(path: path)
    #expect(try store.lastLivePass().isEmpty)
    #expect(RunSummary(records: []) == nil)

    let older = Date(timeIntervalSince1970: 1796638200)
    let last = older.addingTimeInterval(600)
    let later = last.addingTimeInterval(600)
    let pr = ApproveCandidate(number: 7, url: URL(string: "https://github.com/o/r/pull/7")!, repo: "o/r", author: "alice",
                              isDraft: false, base: "dev", latestReviews: [], checks: [])
    let skip = Pass.Action.skip(url: URL(string: "https://github.com/o/r/pull/9")!, who: "bob", reason: "draft")
    let row = { (a: Pass.Action, err: String?, started: Date, dry: Bool) in
        a.record(error: err, at: started, passStarted: started, dryRun: dry, source: "app")
    }
    // The last live pass is inserted before an older backfilled pass and a later dry run.
    for r in [row(.approve(pr), nil, last, false), row(skip, nil, last, false), row(skip, nil, last, false),
              row(.approve(pr), "status 1: HTTP 422", last, false),
              row(.approve(pr), nil, older, false), row(.approve(pr), nil, later, true)] {
        try store.insert(r)
    }

    let s = try #require(RunSummary(records: try store.lastLivePass()))
    #expect(s.date == last)
    #expect(s.counts == [.approved: 1, .skip: 2, .error: 1])
    #expect(s.countsText == "1 approved, 2 skipped, 1 error")
}

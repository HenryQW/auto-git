import Foundation
import SQLite3

/// One action of a pass (approve, merge, skip, or error), as one row of the `actions` table.
public struct ActionRecord: Equatable, Sendable {
    public enum Kind: String, Sendable { case approve, merge, skip, error }

    public var at: Date
    public var passStarted: Date
    public var kind: Kind
    public var repo: String?
    public var number: Int?
    public var url: String?
    public var ok: Bool
    public var detail: String
    public var dryRun: Bool
    public var source: String

    public init(at: Date, passStarted: Date, kind: Kind, repo: String?, number: Int?, url: String?,
                ok: Bool, detail: String, dryRun: Bool, source: String) {
        self.at = at
        self.passStarted = passStarted
        self.kind = kind
        self.repo = repo
        self.number = number
        self.url = url
        self.ok = ok
        self.detail = detail
        self.dryRun = dryRun
        self.source = source
    }
}

extension Pass.Action {
    /// The row for this action. `error` is the failed write's text; nil means it succeeded (or a dry run).
    public func record(error: String?, at: Date, passStarted: Date, dryRun: Bool, source: String) -> ActionRecord {
        let (kind, repo, number, url): (ActionRecord.Kind, String?, Int?, URL) = switch self {
        case .approve(let pr): (.approve, pr.repo, pr.number, pr.url)
        case .merge(let pr, _): (.merge, pr.repo, pr.number, pr.url)
        // A skip has only the URL: github.com/<owner>/<repo>/pull/<n>.
        case .skip(let url, _, _): (.skip, url.pathComponents.count >= 5 ? url.pathComponents[1...2].joined(separator: "/") : nil,
                                    Int(url.lastPathComponent), url)
        }
        return ActionRecord(at: at, passStarted: passStarted, kind: kind, repo: repo, number: number,
                            url: url.absoluteString, ok: error == nil, detail: error ?? line(done: !dryRun),
                            dryRun: dryRun, source: source)
    }
}

public struct ActionStoreError: Error, LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

/// The record of every action in a SQLite file. One connection; use it from one task or actor at a time.
public final class ActionStore {
    private let db: OpaquePointer

    /// Opens the file, and makes the folder, the file and the table when they do not exist.
    public init(path: URL) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(path.path, &handle) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(handle)
            throw ActionStoreError(message: "\(path.path): \(message)")
        }
        db = handle
        sqlite3_busy_timeout(db, 2000)
        try exec("PRAGMA journal_mode=WAL")
        try exec("""
            CREATE TABLE IF NOT EXISTS actions(
                id INTEGER PRIMARY KEY, at TEXT NOT NULL, pass_started TEXT NOT NULL, kind TEXT NOT NULL,
                repo TEXT, number INTEGER, url TEXT, ok INTEGER NOT NULL, detail TEXT NOT NULL,
                dry_run INTEGER NOT NULL, source TEXT NOT NULL)
            """)
    }

    deinit { sqlite3_close(db) }

    public func insert(_ r: ActionRecord) throws {
        let s = try prepare("""
            INSERT INTO actions(at, pass_started, kind, repo, number, url, ok, detail, dry_run, source)
            VALUES(?,?,?,?,?,?,?,?,?,?)
            """)
        defer { sqlite3_finalize(s) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let text = { (i: Int32, v: String?) in
            _ = v.map { sqlite3_bind_text(s, i, $0, -1, transient) } ?? sqlite3_bind_null(s, i)
        }
        text(1, Pass.stamp(r.at))
        text(2, Pass.stamp(r.passStarted))
        text(3, r.kind.rawValue)
        text(4, r.repo)
        _ = r.number.map { sqlite3_bind_int64(s, 5, Int64($0)) } ?? sqlite3_bind_null(s, 5)
        text(6, r.url)
        sqlite3_bind_int(s, 7, r.ok ? 1 : 0)
        text(8, r.detail)
        sqlite3_bind_int(s, 9, r.dryRun ? 1 : 0)
        text(10, r.source)
        guard sqlite3_step(s) == SQLITE_DONE else { throw lastError() }
    }

    /// Every row, oldest first.
    public func all() throws -> [ActionRecord] {
        try rows(where: "1")
    }

    /// The rows of the last live (not dry) pass, oldest first; empty when no live pass has a row.
    /// Pass stamps are fixed-width ISO UTC text, so the text maximum is the latest pass.
    public func lastLivePass() throws -> [ActionRecord] {
        try rows(where: "dry_run = 0 AND pass_started = (SELECT max(pass_started) FROM actions WHERE dry_run = 0)")
    }

    private func rows(where condition: String) throws -> [ActionRecord] {
        let s = try prepare("""
            SELECT at, pass_started, kind, repo, number, url, ok, detail, dry_run, source FROM actions
            WHERE \(condition) ORDER BY id
            """)
        defer { sqlite3_finalize(s) }
        let text = { (i: Int32) in sqlite3_column_text(s, i).map { String(cString: $0) } }
        let date = { (i: Int32) in try Date.ISO8601FormatStyle().parse(text(i) ?? "") }
        var out: [ActionRecord] = []
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_DONE { return out }
            guard rc == SQLITE_ROW else { throw lastError() }
            guard let kind = text(2).flatMap(ActionRecord.Kind.init(rawValue:)) else {
                throw ActionStoreError(message: "unknown kind \(text(2) ?? "null")")
            }
            out.append(ActionRecord(
                at: try date(0), passStarted: try date(1), kind: kind, repo: text(3),
                number: sqlite3_column_type(s, 4) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, 4)),
                url: text(5), ok: sqlite3_column_int(s, 6) != 0, detail: text(7) ?? "",
                dryRun: sqlite3_column_int(s, 8) != 0, source: text(9) ?? ""))
        }
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw lastError() }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { throw lastError() }
        return s
    }

    private func lastError() -> ActionStoreError {
        ActionStoreError(message: String(cString: sqlite3_errmsg(db)))
    }
}

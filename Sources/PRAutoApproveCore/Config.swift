import Foundation

/// The settings the app edits. Defaults match the script's defaults for a missing key.
public struct ConfigFields: Equatable, Sendable {
    public var authors: [String] = []
    public var owners: [String] = []
    public var skipDrafts = true
    public var requireCIGreen = true
    public var approveWithoutChecks = false
    public var excludeBases: [String] = []
    public var reviewBody = ""
    /// The Linear workspace slug in issue links.
    public var linearWorkspace = LinearKeys.defaultWorkspace
    /// When not empty, only keys of these Linear teams count as links.
    public var linearTeamKeys: [String] = []

    public init() {}
}

public enum ConfigError: LocalizedError, Equatable {
    case notAnObject
    case wrongType(String)
    case empty
    case invalidLogin(String)
    case invalidBranch(String)
    case invalidTeamKey(String)
    case invalidWorkspace(String)
    case duplicate(String)

    public var errorDescription: String? {
        switch self {
        case .notAnObject: "config.json does not contain a JSON object."
        case .wrongType(let key): "config.json: the value of \"\(key)\" has the wrong type."
        case .empty: "Type a value first."
        case .invalidLogin(let s): "\"\(s)\" is not a valid GitHub login. Use letters, digits and single hyphens, at most 39 characters, with no hyphen at the start or end."
        case .invalidBranch(let s): "\"\(s)\" is not a valid branch name."
        case .invalidTeamKey(let s): "\"\(s)\" is not a valid Linear team key. Use 2 to 10 letters or digits, starting with a letter."
        case .invalidWorkspace(let s): "\"\(s)\" is not a valid Linear workspace. Use lower-case letters, digits and hyphens."
        case .duplicate(let s): "\"\(s)\" is already in the list."
        }
    }
}

/// config.json as read from disk. Keeps keys the app does not know, so a save does not remove them.
public struct ConfigDocument {
    public private(set) var raw: [String: Any]
    public private(set) var fields: ConfigFields

    public init(data: Data) throws {
        guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ConfigError.notAnObject }
        self.raw = raw
        var f = ConfigFields()
        func read<T>(_ key: String, _ apply: (T) -> Void) throws {
            guard let v = raw[key] else { return }
            guard let t = v as? T else { throw ConfigError.wrongType(key) }
            apply(t)
        }
        try read("authors") { f.authors = $0 }
        try read("owners") { f.owners = $0 }
        try read("skip_drafts") { f.skipDrafts = $0 }
        try read("require_ci_green") { f.requireCIGreen = $0 }
        try read("approve_without_checks") { f.approveWithoutChecks = $0 }
        try read("exclude_bases") { f.excludeBases = $0 }
        try read("review_body") { f.reviewBody = $0 }
        try read("linear_workspace") { f.linearWorkspace = $0 }
        try read("linear_team_keys") { f.linearTeamKeys = $0 }
        fields = f
    }

    /// Validates `fields` and returns the JSON to write, with every unknown key kept.
    public func encoded(with fields: ConfigFields) throws -> Data {
        let f = try Validation.validate(fields)
        var out = raw
        out["authors"] = f.authors
        out["owners"] = f.owners
        out["skip_drafts"] = f.skipDrafts
        out["require_ci_green"] = f.requireCIGreen
        out["approve_without_checks"] = f.approveWithoutChecks
        out["exclude_bases"] = f.excludeBases
        out["review_body"] = f.reviewBody
        out["linear_workspace"] = f.linearWorkspace
        out["linear_team_keys"] = f.linearTeamKeys
        var data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }

    public static func load(from url: URL) throws -> ConfigDocument {
        try ConfigDocument(data: Data(contentsOf: url))
    }

    /// Writes to a temporary file and renames it over the old one, so a reader never sees half a file.
    public func save(_ fields: ConfigFields, to url: URL) throws {
        try encoded(with: fields).write(to: url, options: .atomic)
    }
}

public enum Validation {
    /// GitHub login: letters, digits and single hyphens, no hyphen at the ends, at most 39 characters.
    public static func isValidLogin(_ s: String) -> Bool {
        s.count <= 39 && s.wholeMatch(of: /[A-Za-z0-9](?:-?[A-Za-z0-9])*/) != nil
    }

    /// A branch name as git accepts it, roughly: no spaces, no control characters, none of `~^:?*[\`, no `..`.
    public static func isValidBranch(_ s: String) -> Bool {
        !s.isEmpty && !s.hasPrefix("-") && !s.hasSuffix("/") && !s.hasSuffix(".lock") && !s.contains("..")
            && s.rangeOfCharacter(from: CharacterSet(charactersIn: " ~^:?*[\\").union(.controlCharacters)) == nil
    }

    /// Returns `list` with `input` added, trimmed. Logins compare without case, as GitHub does.
    public static func add(login input: String, to list: [String]) throws -> [String] {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { throw ConfigError.empty }
        guard isValidLogin(s) else { throw ConfigError.invalidLogin(s) }
        guard !list.contains(where: { $0.caseInsensitiveCompare(s) == .orderedSame }) else { throw ConfigError.duplicate(s) }
        return list + [s]
    }

    public static func add(branch input: String, to list: [String]) throws -> [String] {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { throw ConfigError.empty }
        guard isValidBranch(s) else { throw ConfigError.invalidBranch(s) }
        guard !list.contains(s) else { throw ConfigError.duplicate(s) }
        return list + [s]
    }

    /// Linear team keys are stored upper case.
    public static func add(teamKey input: String, to list: [String]) throws -> [String] {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !s.isEmpty else { throw ConfigError.empty }
        guard s.wholeMatch(of: /[A-Z][A-Z0-9]{1,9}/) != nil else { throw ConfigError.invalidTeamKey(s) }
        guard !list.contains(s) else { throw ConfigError.duplicate(s) }
        return list + [s]
    }

    /// Trims and checks every list again, because config.json can hold values that the app did not add.
    public static func validate(_ fields: ConfigFields) throws -> ConfigFields {
        var f = fields
        f.authors = try f.authors.reduce([]) { try add(login: $1, to: $0) }
        f.owners = try f.owners.reduce([]) { try add(login: $1, to: $0) }
        f.excludeBases = try f.excludeBases.reduce([]) { try add(branch: $1, to: $0) }
        f.linearTeamKeys = try f.linearTeamKeys.reduce([]) { try add(teamKey: $1, to: $0) }
        f.linearWorkspace = f.linearWorkspace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard f.linearWorkspace.wholeMatch(of: /[a-z0-9][a-z0-9-]*/) != nil else { throw ConfigError.invalidWorkspace(f.linearWorkspace) }
        return f
    }
}

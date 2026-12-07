import Foundation

/// A finished command: exit status and output.
public struct CommandResult: Sendable, Equatable {
    public let status: Int32
    public let out: String
    public let err: String

    public init(status: Int32, out: String, err: String) {
        self.status = status
        self.out = out
        self.err = err
    }

    /// stderr then stdout, for an alert.
    public var message: String {
        [err, out].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

public struct GitHubUser: Equatable, Sendable, Decodable {
    public let login: String
    public let avatarURL: URL?

    enum CodingKeys: String, CodingKey {
        case login, avatarURL = "avatar_url"
    }

    public static func parse(_ json: String) throws -> GitHubUser {
        try JSONDecoder().decode(GitHubUser.self, from: Data(json.utf8))
    }
}

/// What the GitHub CLI can do for the app now.
public enum GitHubState: Equatable, Sendable {
    case signedIn(GitHubUser)
    case notInstalled
    case notSignedIn
    case failed(String)

    /// Start and Run Now are off: the job cannot work without a signed-in gh.
    public var blocksJob: Bool { self == .notInstalled || self == .notSignedIn }

    public static let installCommand = "brew install gh"
    public static let loginCommand = "gh auth login"

    /// The gh binary: Homebrew paths first, then each PATH directory.
    public static func findGH(path: String, isExecutable: (String) -> Bool) -> String? {
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init)
        return dirs.map { "\($0)/gh" }.first(where: isExecutable)
    }

    /// Decides the state from the steps that ran: nil `ghPath` means not found; nil results mean the step did not run.
    public static func detect(ghPath: String?, authStatus: CommandResult?, user: CommandResult?) -> GitHubState {
        guard ghPath != nil else { return .notInstalled }
        guard let authStatus else { return .failed("gh auth status did not run.") }
        guard authStatus.status == 0 else { return .notSignedIn }
        guard let user else { return .failed("gh api user did not run.") }
        guard user.status == 0 else { return .failed("gh api user exited with status \(user.status). \(user.message)") }
        do {
            return .signedIn(try GitHubUser.parse(user.out))
        } catch {
            return .failed("Cannot read gh api user: \(error.localizedDescription)")
        }
    }
}

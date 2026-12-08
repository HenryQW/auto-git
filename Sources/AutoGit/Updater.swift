import AppKit
import Sparkle

/// Updates through Sparkle (UPD-1), as in Rounds: it reads the appcast of the chosen channel once a day and shows its
/// own window for a new version. An update must carry an EdDSA signature from the Auto Git key (`SUPublicEDKey`).
/// Only the installed app updates: a dev build has another bundle ID, and demo mode reads and saves no settings.
@MainActor @Observable
final class Updater {
    enum Channel: String, CaseIterable { case stable, beta }

    static let shared = Updater()
    static let feeds = "https://github.com/HenryQW/auto-git/releases"
    @ObservationIgnored private let controller: SPUStandardUpdaterController
    /// Sparkle keeps a weak reference to its delegate.
    @ObservationIgnored private let feed: Feed

    /// False in a dev build, in demo mode and with no `SUPublicEDKey`: Check for Updates is off and no check runs.
    let canUpdate: Bool

    /// Check for updates automatically; Sparkle keeps it in the user defaults.
    var automaticChecks: Bool {
        didSet { if canUpdate { controller.updater.automaticallyChecksForUpdates = automaticChecks } }
    }
    /// Download a new version and install it when Auto Git quits; Sparkle keeps it in the user defaults.
    var automaticInstall: Bool {
        didSet { if canUpdate { controller.updater.automaticallyDownloadsUpdates = automaticInstall } }
    }
    /// Stable: the latest GitHub release (`SUFeedURL`). Beta: the `beta` prerelease, a build of each push to main.
    var channel: Channel {
        didSet {
            if canUpdate { UserDefaults.standard.set(channel.rawValue, forKey: "updateChannel") }
            feed.beta = channel == .beta
        }
    }

    private init() {
        let channel = UserDefaults.standard.string(forKey: "updateChannel").flatMap(Channel.init) ?? .stable
        // With no SUPublicEDKey (a build before Scripts/release-secrets.sh ran), Sparkle would show "the updater failed
        // to start" at each launch.
        let canUpdate = Bundle.main.bundleIdentifier == "com.henryqw.auto-git" && !Demo.isOn
            && Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        let current: Channel = canUpdate ? channel : .stable
        self.canUpdate = canUpdate
        self.channel = current
        let feed = Feed(beta: current == .beta)
        self.feed = feed
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: feed, userDriverDelegate: nil)
        automaticChecks = controller.updater.automaticallyChecksForUpdates
        automaticInstall = controller.updater.automaticallyDownloadsUpdates
    }

    func start() {
        if canUpdate { controller.startUpdater() }
    }

    /// Check for Updates…: a menu bar app has no window in front, so it comes to the front for Sparkle's window.
    func check() {
        guard canUpdate else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    /// Gives Sparkle the beta feed in place of `SUFeedURL`. Sparkle never installs an older version, so a beta stays
    /// until a release is newer.
    private final class Feed: NSObject, SPUUpdaterDelegate {
        var beta: Bool

        init(beta: Bool) { self.beta = beta }

        func feedURLString(for updater: SPUUpdater) -> String? {
            beta ? "\(Updater.feeds)/download/beta/appcast.xml" : nil
        }
    }
}

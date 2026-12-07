import AppKit
import AutoGitCore
import Observation
import ServiceManagement
import SwiftUI

// Command Line Tools have no SwiftUI macro plugin: no @State, @Entry or #Preview (ADR 0001).
// View state lives in @Observable models that the app owns; views bind them with @Bindable.

final class AppDelegate: NSObject, NSApplicationDelegate {
    // A menu bar app must not quit when its last window (Settings, Dry Run, My PRs) closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The scheduler: runs a pass of the approve and merge functions every interval while it is on.
@MainActor @Observable
final class AppModel {
    private static let onKey = "schedulerOn"
    private static let lastKey = "lastPass"

    /// On: passes run every interval. Kept across launches.
    private(set) var isOn = UserDefaults.standard.bool(forKey: AppModel.onKey)
    private(set) var lastPass = UserDefaults.standard.object(forKey: AppModel.lastKey) as? Date
    private(set) var passRunning = false
    var summary: RunSummary?
    var intervalMinutes = 10
    var now = Date()
    let dryRun = DryRunModel()
    let prs = PRsModel()
    let settings = SettingsModel()

    init() {
        summary = RunSummary(log: Self.logTail())
        Task { while true { await tick(); try? await Task.sleep(for: .seconds(30)) } }
        Task { while true { await prs.refresh(); try? await Task.sleep(for: .seconds(300)) } }
        // After sleep the 30 s tick may be late; check at once whether a pass is overdue.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
    }

    var symbol: String {
        if prs.github?.blocksJob == true { return "exclamationmark.triangle" }
        return isOn ? "arrow.triangle.merge" : "pause.circle"
    }

    var statusText: String {
        guard isOn else { return "Stopped" }
        if passRunning { return "Running, pass in progress" }
        let due = Pass.nextDue(last: lastPass, intervalMinutes: intervalMinutes)
        let minutes = max(0, Int((due.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes == 0 ? "Running, next pass now" : "Running, next pass in \(minutes) min"
    }

    var lastRunText: String {
        guard let summary else { return "No passes in the log" }
        return "Last pass \(summary.date.formatted(date: .abbreviated, time: .shortened)): \(summary.countsText)"
    }

    func start() {
        isOn = true
        UserDefaults.standard.set(true, forKey: Self.onKey)
        runNow()
    }

    func stop() {
        isOn = false
        UserDefaults.standard.set(false, forKey: Self.onKey)
    }

    func runNow() {
        Task { await pass() }
    }

    private func tick() async {
        now = Date()
        intervalMinutes = loadConfig().0.intervalMinutes
        if isOn && now >= Pass.nextDue(last: lastPass, intervalMinutes: intervalMinutes) { await pass() }
    }

    /// One live pass: approve and merge, each line to the log. Two passes never overlap.
    private func pass() async {
        guard !passRunning else { return }
        passRunning = true
        defer { passRunning = false; now = Date() }
        let started = Date()
        let (config, configError) = loadConfig()
        if let configError {
            showAlert("Pass Not Run", configError)
            return
        }
        let f = await GitHub.fetch(config: config, withApprove: Pass.approveRuns(config.approve, includeOff: false))
        lastPass = started
        UserDefaults.standard.set(started, forKey: Self.lastKey)
        prs.apply(f, config: config)
        guard let snap = f.snapshot, let gh = f.gh else {
            appendLog([f.error ?? f.state.flatMap(Self.problemText) ?? "unknown error"].map { "error \($0)" }, at: started)
            return
        }
        var lines: [String] = []
        for action in Pass.plan(snap, config: config) {
            switch action {
            case .approve(let pr):
                let err = await GitHub.write(gh, Pass.approveArguments(pr, body: config.approve.reviewBody))
                lines.append(err.map { "error \(pr.url): \($0)" } ?? action.line(done: true))
            case .merge(let pr, let args):
                let err = await GitHub.write(gh, args)
                lines.append(err.map { "error \(pr.url): \($0)" } ?? action.line(done: true))
            case .skip:
                lines.append(action.line(done: true))
            }
        }
        appendLog(lines, at: started)
        if lines.contains(where: { $0.hasPrefix("merged ") }) { await prs.refresh() }
    }

    static func problemText(_ s: GitHubState) -> String? { s.menuWarning }

    private func appendLog(_ lines: [String], at date: Date) {
        guard !lines.isEmpty else { return }
        let stamp = Pass.stamp(date)
        let text = lines.map { "\(stamp) \($0)\n" }.joined()
        do {
            if !FileManager.default.fileExists(atPath: Paths.log.path) {
                try Data().write(to: Paths.log)
            }
            let h = try FileHandle(forWritingTo: Paths.log)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: Data(text.utf8))
        } catch {
            showAlert("Cannot Write the Log", "\(Paths.log.path): \(error.localizedDescription)")
        }
        summary = RunSummary(log: Self.logTail())
    }

    /// The last 64 KB of the log; enough for the last pass, without reading weeks of history.
    private static func logTail() -> String {
        guard let h = try? FileHandle(forReadingFrom: Paths.log) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
        return String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
    }

    func openLog() {
        guard FileManager.default.fileExists(atPath: Paths.log.path) else {
            showAlert("No Log Yet", "\(Paths.log.path) does not exist. A pass writes it.")
            return
        }
        NSWorkspace.shared.open(Paths.log)
    }
}

@main
struct AutoGitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model: AppModel

    init() {
        CLI.runIfAsked()
        model = AppModel()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.symbol).accessibilityLabel("Auto Git: \(model.statusText)")
        }
        Window("Dry Run", id: "dry-run") {
            DryRunView(model: model.dryRun)
        }
        .defaultSize(width: 640, height: 400)
        Window("My PRs", id: "my-prs") {
            MyPRsView(model: model.prs)
        }
        .defaultSize(width: 860, height: 420)
        Settings {
            SettingsView(model: model.settings)
        }
    }
}

struct MenuContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        switch model.prs.github {
        case .signedIn(let user): Text("GitHub: \(user.login)")
        case let state?: Text("⚠︎ \(state.menuWarning ?? "")")
        case nil: Text("GitHub: checking")
        }
        Divider()
        Text(model.statusText)
        Text(model.lastRunText)
        Divider()
        Button("Start") { model.start() }.disabled(model.isOn || ghBlocks)
        Button("Stop") { model.stop() }.disabled(!model.isOn)
        Button("Run Now") { model.runNow() }.disabled(!model.isOn || model.passRunning || ghBlocks)
        Button("Dry Run") {
            open("dry-run")
            model.dryRun.run()
        }
        .disabled(model.dryRun.running)
        Divider()
        Text("My PRs: \(model.prs.menuText)")
        Button("My PRs…") { open("my-prs") }
        Divider()
        Button("Open Log") { model.openLog() }
        Button("Settings…") {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Auto Git") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    /// No gh or no gh login: a pass would fail, so it does not start.
    private var ghBlocks: Bool { model.prs.github?.blocksJob ?? false }

    private func open(_ id: String) {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: id)
    }
}

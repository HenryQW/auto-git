import AppKit
import Observation
import PRAutoApproveCore
import SwiftUI

// Command Line Tools have no SwiftUI macro plugin: no @State, @Entry or #Preview (ADR 0001).
// View state lives in @Observable models that the app owns; views bind them with @Bindable.

final class AppDelegate: NSObject, NSApplicationDelegate {
    // A menu bar app must not quit when its last window (Settings, Dry Run, My PRs) closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor @Observable
final class AppModel {
    var status: JobStatus?
    var statusError: String?
    var summary: RunSummary?
    var busy = false
    let dryRun = DryRunModel()
    let prs = PRsModel()
    let settings = SettingsModel()

    init() {
        Task { while true { await refresh(); try? await Task.sleep(for: .seconds(10)) } }
        Task { while true { await prs.refresh(); try? await Task.sleep(for: .seconds(300)) } }
    }

    var symbol: String {
        switch status {
        case .loaded: "checkmark.seal.fill"
        case .stopped: "seal"
        case nil: "exclamationmark.triangle"
        }
    }

    var statusText: String {
        switch status {
        case .stopped: return "Stopped"
        case .loaded(let running, let code):
            var s = running ? "Running, approving now" : "Running"
            if let code, code != "0", code != "(never exited)" { s += " (last exit code \(code))" }
            return s
        case nil: return "Status unknown: \(statusError ?? "")"
        }
    }

    var lastRunText: String {
        guard let summary else { return "No runs in the log" }
        return "Last run \(summary.date.formatted(date: .abbreviated, time: .shortened)): \(summary.countsText)"
    }

    func refresh() async {
        do {
            let r = try await Shell.run("/bin/launchctl", ["print", Job.target])
            status = JobStatus.parse(status: r.status, output: r.out + r.err)
            statusError = status == nil ? "launchctl print exited with status \(r.status). \(r.message)" : nil
        } catch {
            status = nil
            statusError = error.localizedDescription
        }
        summary = RunSummary(log: Self.logTail())
    }

    /// The last 64 KB of the log; enough for the last run, without reading weeks of history.
    private static func logTail() -> String {
        guard let h = try? FileHandle(forReadingFrom: Job.log) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
        return String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
    }

    func start() { launchctl("Could Not Start the Job", ["bootstrap", Job.domain, Job.plist.path]) }
    func stop() { launchctl("Could Not Stop the Job", ["bootout", Job.target]) }
    func runNow() { launchctl("Could Not Run the Job", ["kickstart", "-k", Job.target]) }

    private func launchctl(_ title: String, _ args: [String]) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let r = try await Shell.run("/bin/launchctl", args)
                if r.status != 0 {
                    showAlert(title, "launchctl \(args.joined(separator: " ")) exited with status \(r.status).\n\n\(r.message)")
                }
            } catch {
                showAlert(title, error.localizedDescription)
            }
            await refresh()
        }
    }

    func openLog() {
        guard FileManager.default.fileExists(atPath: Job.log.path) else {
            showAlert("No Log Yet", "\(Job.log.path) does not exist. The job writes it on its first run that finds a PR.")
            return
        }
        NSWorkspace.shared.open(Job.log)
    }
}

@main
struct PRAutoApproveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.symbol).accessibilityLabel("PR Auto-Approve: \(model.statusText)")
        }
        Window("Dry Run", id: "dry-run") {
            DryRunView(model: model.dryRun)
        }
        .defaultSize(width: 640, height: 400)
        Window("My PRs", id: "my-prs") {
            MyPRsView(model: model.prs)
        }
        .defaultSize(width: 760, height: 420)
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
        Button("Start") { model.start() }.disabled(model.busy || model.status != .stopped || ghBlocks)
        Button("Stop") { model.stop() }.disabled(model.busy || !(model.status?.isLoaded ?? false))
        Button("Run Now") { model.runNow() }.disabled(model.busy || !(model.status?.isLoaded ?? false) || ghBlocks)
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
        Button("Quit PR Auto-Approve") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    /// No gh or no gh login: the job would fail, so it does not start.
    private var ghBlocks: Bool { model.prs.github?.blocksJob ?? false }

    private func open(_ id: String) {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: id)
    }
}

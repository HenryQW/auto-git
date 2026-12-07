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

/// The one connection to the data store (ADR 0002) that the models share. It opens at first use, and again
/// after a failed open.
@MainActor
final class SharedStore {
    private var store: ActionStore?

    /// The open store. The first open (at launch) prunes old rows and reports a damaged file that it moved aside.
    func get() throws -> ActionStore {
        if let store { return store }
        let opened = try ActionStore(path: Paths.store)
        store = opened
        if let moved = opened.movedAside {
            alertLater("Record Was Damaged", "Auto Git moved the damaged record to \(moved.path) and started a new one.")
        }
        do {
            try opened.prune(now: Date())
        } catch {
            alertLater("Cannot Prune the Record", "\(Paths.store.path): \(error.localizedDescription)")
        }
        return opened
    }

    /// Runs one write; when it fails, shows an alert and returns nil.
    @discardableResult
    func write<T>(_ body: (ActionStore) throws -> T) -> T? {
        do {
            return try body(get())
        } catch {
            alertLater("Cannot Write the Record", "\(Paths.store.path): \(error.localizedDescription)")
            return nil
        }
    }

    /// NSApp is nil while the app starts, so the alert waits for the run loop.
    private func alertLater(_ title: String, _ message: String) {
        DispatchQueue.main.async { showAlert(title, message) }
    }
}

/// The scheduler: runs a pass of the approve and merge functions every interval while it is on.
@MainActor @Observable
final class AppModel {
    private static let onKey = "schedulerOn"

    /// On: passes run every interval. Kept across launches.
    private(set) var isOn = UserDefaults.standard.bool(forKey: AppModel.onKey)
    /// The start of the last live pass; the next pass is due one interval after it.
    private(set) var lastPass: Date?
    private(set) var passRunning = false
    private(set) var summary: PassSummary?
    /// Set when the record cannot be read; the menu shows it in place of the summary.
    private(set) var summaryError: String?
    var intervalMinutes = 10
    var now = Date()
    @ObservationIgnored private let store = SharedStore()
    let dryRun: DryRunModel
    let prs: PRsModel
    let settings = SettingsModel()

    init() {
        dryRun = DryRunModel(store: store)
        prs = PRsModel(store: store)
        do {
            lastPass = try store.get().lastLivePassStart()
        } catch {
            summaryError = error.localizedDescription
        }
        refreshSummary()
        Task { while true { await tick(); try? await Task.sleep(for: .seconds(30)) } }
        Task { while true { await prs.refresh(); try? await Task.sleep(for: .seconds(300)) } }
        // After sleep the 30 s tick may be late; check at once whether a pass is overdue.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
    }

    var symbol: String {
        if prs.github?.blocksJob == true { return "exclamationmark.triangle" }
        return isOn ? "checkmark.seal.fill" : "seal"
    }

    var statusText: String {
        guard isOn else { return "Stopped" }
        if passRunning { return "Running, pass in progress" }
        let due = Pass.nextDue(last: lastPass, intervalMinutes: intervalMinutes)
        let minutes = max(0, Int((due.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes == 0 ? "Running, next pass now" : "Running, next pass in \(minutes) min"
    }

    var lastRunText: String {
        if let summaryError { return "Cannot read the record: \(summaryError)" }
        guard let summary else { return "No passes in the record" }
        return "Last pass \(summary.started.formatted(date: .abbreviated, time: .shortened)): \(summary.countsText)"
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
        Task { await pass(.runNow) }
    }

    private func tick() async {
        now = Date()
        intervalMinutes = loadConfig().0.intervalMinutes
        if isOn && now >= Pass.nextDue(last: lastPass, intervalMinutes: intervalMinutes) { await pass(.schedule) }
    }

    /// One live pass: approve and merge, each action to the record and the log. Two passes never overlap.
    private func pass(_ trigger: PassTrigger) async {
        guard !passRunning else { return }
        passRunning = true
        defer { passRunning = false; now = Date() }
        let started = Date()
        lastPass = started
        // A pass that cannot write its record does not run; the alert names the cause.
        guard let passID = store.write({ try $0.beginPass(source: .app, trigger: trigger, dryRun: false, at: started) }) else { return }
        let error = await actions(passID: passID, started: started)
        store.write { try $0.finishPass(passID, at: Date(), error: error) }
        refreshSummary()
    }

    /// The work of one pass. Returns the error that stopped it before any action.
    private func actions(passID: Int64, started: Date) async -> String? {
        let (config, configError) = loadConfig()
        if let configError {
            showAlert("Pass Not Run", configError)
            return configError
        }
        let f = await GitHub.fetch(config: config, withApprove: Pass.approveRuns(config.approve, includeOff: false))
        prs.apply(f, config: config)
        guard let snap = f.snapshot, let gh = f.gh else {
            let text = f.error ?? f.state.flatMap(Self.problemText) ?? "unknown error"
            log(started, "error \(text)")
            return text
        }
        var merged = false
        // Each action goes to the record as soon as it is done, so a crash or quit mid-pass loses none.
        for action in Pass.plan(snap, config: config) {
            var err: String?
            switch action {
            case .approve(let pr): err = await GitHub.write(gh, Pass.approveArguments(pr, body: config.approve.reviewBody))
            case .merge(_, let args): err = await GitHub.write(gh, args)
            case .skip: break
            }
            let r = action.record(passID: passID, error: err, at: Date(), dryRun: false)
            log(started, err.map { "error \(r.url?.absoluteString ?? ""): \($0)" } ?? action.line(done: true))
            // No approve or merge runs without its record: a failed write (alerted) stops the pass.
            guard store.write({ try $0.insert(r) }) != nil else { return "cannot write the record" }
            refreshSummary()
            if case .merge(let pr, _) = action, err == nil {
                merged = true
                guard store.write({ try $0.markMerged(repo: pr.repo, number: pr.number, at: Date()) }) != nil else {
                    return "cannot write the record"
                }
            }
        }
        if merged { await prs.refresh() }
        return nil
    }

    static func problemText(_ s: GitHubState) -> String? { s.menuWarning }

    /// The menu summary: the counts of the last live pass in the record.
    private func refreshSummary() {
        do {
            summary = try store.get().lastLivePass()
            summaryError = nil
        } catch {
            summaryError = error.localizedDescription
        }
    }

    /// Appends one line of a pass to the text log.
    private func log(_ started: Date, _ line: String) {
        let text = "\(Pass.stamp(started)) \(line)\n"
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
        case .signedIn(let user): row("GitHub: \(user.login)", "person.crop.circle.fill")
        case let state?: row(state.menuWarning ?? "", "exclamationmark.triangle.fill", .systemOrange)
        case nil: row("GitHub: checking", "person.crop.circle")
        }
        Divider()
        row(model.statusText, statusIcon.name, statusIcon.color)
        row(model.lastRunText, "clock")
        Divider()
        item("Start", "play.fill", .systemGreen, disabled: model.isOn || ghBlocks) { model.start() }
        item("Stop", "stop.fill", .systemRed, disabled: !model.isOn) { model.stop() }
        item("Run Now", "bolt.fill", .systemBlue, disabled: !model.isOn || model.passRunning || ghBlocks) { model.runNow() }
        item("Dry Run", "eye", disabled: model.dryRun.running) {
            open("dry-run")
            model.dryRun.run()
        }
        Divider()
        row("My PRs: \(model.prs.menuText)", "arrow.triangle.pull")
        item("My PRs…", "list.bullet.rectangle") { open("my-prs") }
        Divider()
        item("Open Log", "doc.text") { model.openLog() }
        item("Settings…", "gearshape") {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        item("Quit Auto Git", "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private var statusIcon: (name: String, color: NSColor) {
        if !model.isOn { return ("pause.circle.fill", .systemGray) }
        if model.passRunning { return ("arrow.triangle.2.circlepath", .systemBlue) }
        return ("circle.fill", .systemGreen)
    }

    /// A menu label row (not clickable) with an icon.
    private func row(_ title: String, _ symbol: String, _ color: NSColor? = nil) -> some View {
        Label { Text(title) } icon: { MenuIcon.image(symbol, color) }
    }

    /// A menu button with an icon; the colour shows only while it is enabled.
    private func item(_ title: String, _ symbol: String, _ color: NSColor? = nil,
                      disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title) } icon: { MenuIcon.image(symbol, disabled ? nil : color) }
        }
        .disabled(disabled)
    }

    /// No gh or no gh login: a pass would fail, so it does not start.
    private var ghBlocks: Bool { model.prs.github?.blocksJob ?? false }

    private func open(_ id: String) {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: id)
    }
}

/// NSMenu draws SF Symbols as monochrome templates, so a coloured icon needs a non-template NSImage.
enum MenuIcon {
    static func image(_ symbol: String, _ color: NSColor?) -> Image {
        guard let color,
              let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [color])) else {
            return Image(systemName: symbol)
        }
        img.isTemplate = false
        return Image(nsImage: img)
    }
}

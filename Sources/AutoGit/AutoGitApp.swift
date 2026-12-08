import AppKit
import AutoGitCore
import Observation
import ServiceManagement
import SwiftUI

// Command Line Tools have no SwiftUI macro plugin: no @State, @Entry or #Preview (ADR 0001).
// View state lives in @Observable models that the app owns; views bind them with @Bindable.

final class AppDelegate: NSObject, NSApplicationDelegate {
    // A menu bar app must not quit when its last window (the Auto Git window) closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The settings that Quit saves; set when the app model starts.
    @MainActor static weak var settings: SettingsModel?

    /// Quit does not end the editing of a text field, so a typed value that is valid saves here (SET-6).
    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        Updater.shared.start()
    }

    @MainActor func applicationWillTerminate(_ notification: Notification) {
        Self.settings?.commitDrafts()
    }
}

/// The one connection to the data store (ADR 0002) that the models share. It opens at first use, and again
/// after a failed open.
@MainActor
final class SharedStore {
    private var store: ActionStore?

    /// The open store. The first open (at launch) prunes old rows and reports a damaged file that it moved aside.
    func get() throws -> ActionStore {
        if let store { return store }
        // Demo mode starts each launch from a new placeholder record in the temp folder.
        if Demo.isOn { Demo.removeStore() }
        let opened = try ActionStore(path: Paths.store)
        if Demo.isOn { try Demo.seed(opened, now: Date()) }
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

    /// On: passes run every interval. Kept across launches; demo mode neither reads nor saves it.
    private(set) var isOn = Demo.isOn ? false : UserDefaults.standard.bool(forKey: AppModel.onKey)
    /// The start of the last live pass; the next pass is due one interval after it.
    private(set) var lastPass: Date?
    private(set) var passRunning = false
    private(set) var summary: PassSummary?
    /// Set when the record cannot be read; the menu shows it in place of the summary.
    private(set) var summaryError: String?
    var intervalMinutes = 10
    var now = Date()
    @ObservationIgnored private let store = SharedStore()
    /// The error of the last live pass, so the same failure posts one notice (NTF-1).
    @ObservationIgnored private var lastPassError: String?
    let dryRun: DryRunModel
    let prs: PRsModel
    let activity: ActivityModel
    let merged: MergedModel
    let settings = SettingsModel()
    let window = WindowModel()

    init() {
        AppDelegate.settings = settings
        Notifier.start()
        activity = ActivityModel(store: store)
        dryRun = DryRunModel(store: store, activity: activity)
        prs = PRsModel(store: store)
        merged = MergedModel(store: store)
        do {
            lastPass = try store.get().lastLivePassStart()
        } catch {
            summaryError = error.localizedDescription
        }
        refreshSummary()
        Task { while true { await tick(); try? await Task.sleep(for: .seconds(30)) } }
        // After sleep the 30 s tick may be late; check at once whether a pass or a refresh is overdue.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
    }

    var symbol: String {
        if prs.github?.blocksJob == true { return "exclamationmark.triangle" }
        return isOn ? "checkmark.seal.fill" : "seal"
    }

    /// The open PR count next to the icon, when the setting is on and the count is known (MNU-2).
    var menuBarCount: Int? { settings.showPRCount ? prs.openCount : nil }

    /// The PRs that need the user, while the count shows: more than 0 puts an orange dot on the icon (MNU-2, D32).
    var menuBarNeedsYou: Int { menuBarCount == nil ? 0 : prs.needsYouCount ?? 0 }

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
        if !Demo.isOn { UserDefaults.standard.set(true, forKey: Self.onKey) }
        runNow()
    }

    func stop() {
        isOn = false
        if !Demo.isOn { UserDefaults.standard.set(false, forKey: Self.onKey) }
    }

    /// Opens the Auto Git window on a page. The menu, the app menu and the View menu all come here.
    func show(_ page: Page, _ openWindow: OpenWindowAction) {
        window.page = page
        // Demo windows open behind the user's work, so a screenshot check never takes keystrokes.
        if !Demo.isOn { NSApp.activate(ignoringOtherApps: true) }
        openWindow(id: WindowModel.id)
    }

    func runNow() {
        Task { await pass(.runNow) }
    }

    private func tick() async {
        now = Date()
        intervalMinutes = loadConfig().0.intervalMinutes
        if isOn && now >= Pass.nextDue(last: lastPass, intervalMinutes: intervalMinutes) { await pass(.schedule) }
        // The auto refresh (PRS-3).
        await prs.refresh(olderThan: 300)
    }

    /// One live pass: approve and merge, each action to the record and the log. Two passes never overlap.
    private func pass(_ trigger: PassTrigger) async {
        // Demo mode never writes to GitHub.
        guard !passRunning, !Demo.isOn else { return }
        passRunning = true
        defer { passRunning = false; now = Date() }
        let started = Date()
        lastPass = started
        // A pass that cannot write its record does not run; the alert names the cause.
        guard let passID = store.write({ try $0.beginPass(source: .app, trigger: trigger, dryRun: false, at: started) }) else { return }
        var change = (before: prs.prs, after: prs.prs, done: Notice.Done())
        let error = await actions(passID: passID, started: started, change: &change)
        store.write { try $0.finishPass(passID, at: Date(), error: error) }
        // One notice for the fetch and the actions of the pass (NTF-1).
        // The same error as the pass before (offline, after a wake) is not news again.
        Notifier.post(Notice.summary(before: change.before, after: change.after, done: change.done,
                                     error: error == lastPassError ? nil : error))
        lastPassError = error
        refreshSummary()
        // Once a pass, not once an action: a reload reads up to 100 passes on the main thread.
        activity.reloadIfShown()
    }

    /// The work of one pass. Returns the error that stopped it before any action. `change` gets the PRs before and after
    /// the fetch and the actions done, for the notice.
    private func actions(passID: Int64, started: Date, change: inout (before: [PullRequest], after: [PullRequest], done: Notice.Done))
        async -> String? {
        let (config, configError) = loadConfig()
        if let configError {
            showAlert("Pass Not Run", configError)
            return configError
        }
        let f = await GitHub.fetch(config: config, withApprove: Pass.approveRuns(config.approve, includeOff: false), bodies: prs.bodies)
        change.before = prs.noticeBase
        prs.apply(f, config: config, notify: false)
        change.after = f.snapshot?.prs ?? change.before
        guard let snap = f.snapshot, let gh = f.gh else {
            let text = f.error ?? f.state.flatMap(Self.problemText) ?? "unknown error"
            log(started, "error \(text)")
            return text
        }
        // Each action goes to the record as soon as it is done, so a crash or quit mid-pass loses none.
        for action in Pass.plan(snap, config: config) {
            var err: String?
            switch action {
            case .approve(let pr): err = await GitHub.write(gh, Pass.approveArguments(pr, body: config.approve.reviewBody))
            case .merge(_, let args): err = await GitHub.write(gh, args)
            case .close, .skip: break
            }
            let r = action.record(passID: passID, error: err, at: Date(), dryRun: false)
            change.done.add(action, error: err)
            log(started, err.map { "error \(r.url?.absoluteString ?? ""): \($0)" } ?? action.line(done: true))
            // No approve or merge runs without its record: a failed write (alerted) stops the pass.
            guard store.write({ try $0.insert(r) }) != nil else { return "cannot write the record" }
            refreshSummary()
            if case .merge(let pr, _) = action, err == nil {
                guard store.write({ try $0.markMerged(repo: pr.repo, number: pr.number, at: Date()) }) != nil else {
                    return "cannot write the record"
                }
                // No second fetch after a merge (D19).
                prs.prs.removeAll { $0.url == pr.url }
            }
        }
        return nil
    }

    /// A merge or close that the user asked for in My PRs (PRS-8). It runs as its own pass with trigger `manual`, so it
    /// is in the record, the log and Activity like a pass's actions, but it does not move the schedule (JOB-4).
    func manual(_ action: Pass.Action) async {
        let (pr, args, failure, progress): (PullRequest, [String], String, String)
        switch action {
        case .merge(let p, let a): (pr, args, failure, progress) = (p, a, "Could Not Merge the PR", "Merging…")
        case .close(let p): (pr, args, failure, progress) = (p, Pass.closeArguments(p), "Could Not Close the PR", "Closing…")
        case .approve, .skip: return
        }
        let env = GitHub.environment
        guard let gh = GitHubState.findGH(path: env["PATH"] ?? "", isExecutable: FileManager.default.isExecutableFile(atPath:)) else {
            showAlert(failure, "gh is not installed.")
            return
        }
        let started = Date()
        guard let passID = store.write({ try $0.beginPass(source: .app, trigger: .manual, dryRun: false, at: started) }) else { return }
        // The row shows the action until gh ends (NTF-2).
        prs.busy[pr.url] = progress
        let err = await GitHub.write(gh, args)
        prs.busy[pr.url] = nil
        let r = action.record(passID: passID, error: err, at: Date(), dryRun: false)
        log(started, err.map { "error \(pr.url.absoluteString): \($0)" } ?? action.line(done: true))
        store.write { try $0.insert(r) }
        if err == nil, case .merge = action { store.write { try $0.markMerged(repo: pr.repo, number: pr.number, at: Date()) } }
        store.write { try $0.finishPass(passID, at: Date(), error: nil) }
        activity.reloadIfShown()
        if let err {
            showAlert(failure, err)
        } else {
            // The PR leaves My PRs at once; the next fetch confirms it (D19).
            prs.prs.removeAll { $0.url == pr.url }
            // The result as a notice, as a pass's (NTF-1); a failure has the alert.
            var done = Notice.Done()
            done.add(action, error: nil)
            Notifier.post(Notice.summary(before: [], after: [], done: done))
        }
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
}

@main
struct AutoGitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model: AppModel

    init() {
        CLI.runIfAsked()
        let model = AppModel()
        self.model = model
        // NSApp is nil in App.init; the demo scene opens once the app runs.
        DispatchQueue.main.async { Demo.start(model) }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            // The status item shows the image, then the text (MNU-2).
            HStack {
                if model.menuBarNeedsYou > 0 { Image(nsImage: Self.dotted(model.symbol)) } else { Image(systemName: model.symbol) }
                if let count = model.menuBarCount { Text("\(count)").monospacedDigit() }
            }
            .accessibilityLabel("Auto Git: \(model.statusText)" + (model.menuBarCount.map { ", \($0) open PRs" } ?? "")
                + (model.menuBarNeedsYou > 0 ? ", \(model.menuBarNeedsYou) need you" : ""))
        }
        // Every list and setting is in one window with a sidebar (D15). Settings is a page of it, not a scene.
        Window("Auto Git", id: WindowModel.id) {
            MainView(model: model, window: model.window)
        }
        .defaultSize(width: 880, height: 560)
        .commands { AppCommands(model: model) }
    }

    /// The icon with a small orange dot at its top right (MNU-2). A status item draws a template image in one colour, so
    /// this image is not a template: it draws the symbol in the label colour of the menu bar's appearance at draw time.
    private static func dotted(_ symbol: String) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return NSImage()
        }
        let image = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            NSColor.labelColor.set()
            rect.fill(using: .sourceAtop)
            let dot = NSRect(x: rect.maxX - 6, y: rect.maxY - 6, width: 6, height: 6)
            // A clear ring keeps the dot apart from the symbol.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// The app menu's Settings item and the View menu's pages: each opens the Auto Git window on its page.
struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Updater.shared.check() }.disabled(!Updater.shared.canUpdate)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.show(.general, openWindow) }.keyboardShortcut(",")
        }
        CommandGroup(before: .sidebar) {
            ForEach(Page.lists) { page in
                Button(page.title) { model.show(page, openWindow) }.keyboardShortcut(page.key.map { KeyboardShortcut($0) })
            }
            Divider()
        }
    }
}

/// The quick switch: the account, the state and the last pass, then the commands. Items have no colour (DESIGN.md P4).
struct MenuContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        switch model.prs.github {
        case .signedIn(let user): row("GitHub: \(user.login)", "person.crop.circle")
        case let state?: row(state.menuWarning ?? "", "exclamationmark.triangle")
        case nil: row("GitHub: checking", "person.crop.circle")
        }
        Divider()
        row(model.statusText, !model.isOn ? "pause.circle" : model.passRunning ? "arrow.triangle.2.circlepath" : "timer")
        row(model.lastRunText, "clock")
        Divider()
        if model.isOn {
            item("Stop", "stop.fill") { model.stop() }
        } else {
            item("Start", "play.fill", disabled: ghBlocks) { model.start() }
        }
        item("Run Now", "bolt.fill", disabled: !model.isOn || model.passRunning || ghBlocks) { model.runNow() }
        item("Dry Run", "eye", disabled: model.dryRun.running) {
            model.dryRun.run()
            model.show(.dryRun, openWindow)
        }
        Divider()
        if model.settings.showPRsInMenu, model.prs.openCount != nil {
            openPRs
        } else {
            item("My PRs: \(model.prs.menuText)", Page.myPRs.symbol) { model.show(.myPRs, openWindow) }
        }
        item("Activity", Page.activity.symbol) { model.show(.activity, openWindow) }
        Divider()
        item("Settings…", "gearshape") { model.show(.general, openWindow) }
            .keyboardShortcut(",")
        item("Check for Updates…", "arrow.down.circle") { Updater.shared.check() }
            .disabled(!Updater.shared.canUpdate)
        Divider()
        item("Quit Auto Git", "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    /// The open PRs as items (MNU-3): the CI mark, the title, and under it the repo, number and first reason. A click
    /// opens the PR on GitHub.
    @ViewBuilder private var openPRs: some View {
        let menu = PRList.menu(PRList.myPRs(model.prs.prs, config: model.prs.config))
        ForEach(menu.sections) { s in
            Section(s.title) {
                ForEach(s.rows) { r in
                    Button {
                        if let url = r.url { NSWorkspace.shared.open(url) }
                    } label: {
                        Image(nsImage: Self.mark(r.mark))
                        Text(Self.cut(r.title))
                        Text(r.subtitle.components(separatedBy: " · ").first ?? "")
                    }
                    .badge(r.reasons.first.map { Text($0.text) })
                    .accessibilityLabel("\(r.mark.name), \(r.title)")
                }
            }
        }
        item(menu.hidden > 0 ? "Show All \(model.prs.prs.count) in My PRs" : "Open My PRs", Page.myPRs.symbol) {
            model.show(.myPRs, openWindow)
        }
        .keyboardShortcut("1")
    }

    /// A row mark in its colour: a menu draws its images as templates (one colour) unless the image says otherwise.
    private static func mark(_ m: RowMark) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: m.tone.nsColor))
        let image = NSImage(systemSymbolName: m.symbol, accessibilityDescription: m.name)?.withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = false
        return image
    }

    /// A menu does not cut a long title, so the menu would grow to its width.
    private static func cut(_ s: String) -> String { s.count > 50 ? s.prefix(49) + "…" : s }

    /// A menu label row (not clickable) with an icon.
    private func row(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
    }

    private func item(_ title: String, _ symbol: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }.disabled(disabled)
    }

    /// No gh or no gh login: a pass would fail, so it does not start.
    private var ghBlocks: Bool { model.prs.github?.blocksJob ?? false }
}

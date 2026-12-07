import AutoGitCore
import Observation
import SwiftUI

@MainActor @Observable
final class DryRunModel {
    var running = false
    var lines: [LogLine] = []
    var finished: Date?
    @ObservationIgnored private let store: SharedStore

    init(store: SharedStore) {
        self.store = store
    }

    /// One pass with no writes to GitHub; the record gets it as a dry-run pass. Functions that are off run too,
    /// so the result shows what they would do.
    func run() {
        running = true
        lines = []
        Task {
            defer { running = false }
            let started = Date()
            guard let passID = store.write({ try $0.beginPass(source: .app, trigger: .dryRun, dryRun: true, at: started) }) else { return }
            var error: String?
            defer { store.write { try $0.finishPass(passID, at: Date(), error: error) } }
            let (config, configError) = loadConfig()
            if let configError {
                error = configError
                showAlert("Dry Run Failed", configError)
                return
            }
            let f = await GitHub.fetch(config: config, withApprove: Pass.approveRuns(config.approve, includeOff: true))
            guard let snap = f.snapshot else {
                let text = f.error ?? f.state?.menuWarning ?? "Unknown error."
                error = text
                showAlert("Dry Run Failed", text)
                return
            }
            let stamp = Pass.stamp(started)
            let off = { (who: String) -> String in
                let isOff = who == "merge" ? !config.merge.enabled : !config.approve.enabled
                return isOff ? " [function off]" : ""
            }
            let plan = Pass.plan(snap, config: config, includeOff: true)
            store.write { s in
                for action in plan { try s.insert(action.record(passID: passID, error: nil, at: Date(), dryRun: true)) }
            }
            let text = plan.map { action -> String in
                let who: String = switch action {
                case .merge: "merge"
                case .approve: "approve"
                case .skip(_, let w, _): w == "merge" ? "merge" : "approve"
                }
                return "\(stamp) \(action.line(done: false))\(off(who))"
            }
            lines = LogLine.parseAll(text.joined(separator: "\n"))
            finished = Date()
        }
    }
}

struct DryRunView: View {
    @Bindable var model: DryRunModel

    var body: some View {
        Group {
            if model.running {
                ProgressView("Checking PRs. Nothing is approved or merged in a dry run.")
            } else if model.lines.isEmpty {
                ContentUnavailableView("No Results", systemImage: "tray",
                                       description: Text(model.finished == nil ? "Choose Dry Run in the menu." : "No PR to approve or merge."))
            } else {
                List(model.lines) { line in
                    HStack(alignment: .firstTextBaseline) {
                        Label(line.kind.rawValue.capitalized, systemImage: Self.symbol(line.kind))
                            .frame(width: 130, alignment: .leading)
                        Text(line.text).foregroundStyle(.secondary)
                    }
                }
                .textSelection(.enabled)
            }
        }
        .frame(minWidth: 480, minHeight: 240)
        .navigationSubtitle(model.finished.map { "Finished \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
    }

    static func symbol(_ kind: LogLine.Kind) -> String {
        switch kind {
        case .approved, .wouldApprove: "checkmark.circle"
        case .merged, .wouldMerge: "arrow.triangle.merge"
        case .skip: "forward"
        case .error: "exclamationmark.triangle"
        }
    }
}

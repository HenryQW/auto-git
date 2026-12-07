import Observation
import PRAutoApproveCore
import SwiftUI

@MainActor @Observable
final class DryRunModel {
    var running = false
    var lines: [LogLine] = []
    var finished: Date?

    /// Runs the job's own command with --dry-run. It reads PRs only and approves nothing.
    func run() {
        running = true
        lines = []
        Task {
            defer { running = false }
            do {
                let args = try Job.programArguments()
                let r = try await Shell.run(args[0], Array(args.dropFirst()) + ["--dry-run"], env: Job.environment())
                lines = LogLine.parseAll(r.out)
                finished = Date()
                if r.status != 0 {
                    showAlert("Dry Run Failed", "The script exited with status \(r.status).\n\n\(r.message)")
                }
            } catch {
                showAlert("Dry Run Failed", error.localizedDescription)
            }
        }
    }
}

struct DryRunView: View {
    @Bindable var model: DryRunModel

    var body: some View {
        Group {
            if model.running {
                ProgressView("Checking PRs. Nothing is approved in a dry run.")
            } else if model.lines.isEmpty {
                ContentUnavailableView("No Results", systemImage: "tray",
                                       description: Text(model.finished == nil ? "Choose Dry Run in the menu." : "The script found no open PRs from the authors."))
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
        case .skip: "forward"
        case .error: "exclamationmark.triangle"
        }
    }
}

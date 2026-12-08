import AppKit
import Observation
import AutoGitCore
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class SettingsModel {
    var fields = ConfigFields()
    private(set) var saved = ConfigFields()
    private var doc: ConfigDocument?
    var loadError: String?
    let authors = ListEditorModel()
    let owners = ListEditorModel()
    let bases = ListEditorModel()
    let teams = ListEditorModel()
    let mergeBases = ListEditorModel()
    /// Open at login, from the system's login item record for this app.
    var openAtLogin = false
    /// The open PR count next to the menu bar icon (MNU-2). Applies at once and is kept across launches; demo mode shows
    /// it and saves nothing.
    var showPRCount = Demo.isOn || UserDefaults.standard.bool(forKey: SettingsModel.prCountKey) {
        didSet { if !Demo.isOn { UserDefaults.standard.set(showPRCount, forKey: Self.prCountKey) } }
    }
    private static let prCountKey = "showPRCount"

    var isDirty: Bool { fields != saved }

    /// Reads config.json again. Unsaved edits stay, so reopening the window does not lose them. Demo mode shows its
    /// placeholder settings and reads no file.
    func load() {
        openAtLogin = !Demo.isOn && SMAppService.mainApp.status == .enabled
        guard !isDirty else { return }
        if Demo.isOn {
            (fields, saved, loadError) = (Demo.config, Demo.config, nil)
            return
        }
        do {
            let d = try ConfigDocument.load(from: Paths.config)
            doc = d
            fields = d.fields
            saved = d.fields
            loadError = nil
        } catch {
            doc = nil
            loadError = "Cannot read \(Paths.config.path): \(error.localizedDescription)"
        }
    }

    func setOpenAtLogin(_ on: Bool) {
        guard !Demo.isOn else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            showAlert("Could Not Change Open at Login", error.localizedDescription)
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    func revert() {
        fields = saved
    }

    func save() {
        if Demo.isOn {
            saved = fields
            return
        }
        guard let doc else { return }
        do {
            try doc.save(fields, to: Paths.config)
            fields = try Validation.validate(fields)
            saved = fields
            self.doc = try ConfigDocument.load(from: Paths.config)
        } catch {
            showAlert("Could Not Save Settings", error.localizedDescription)
        }
    }
}

@MainActor @Observable
final class ListEditorModel {
    var input = ""
    var selection = Set<String>()
    var error: String?
}

struct SettingsView: View {
    /// Names every base branch, so the note never claims a branch that is not in the list.
    static func mergeBasesNote(_ bases: [String]) -> String {
        guard !bases.isEmpty else { return "Auto-merge merges nothing until you add a base branch." }
        let list = ListFormatter.localizedString(byJoining: bases)
        return "Auto-merge merges PRs into \(list) without you."
    }

    @Bindable var model: SettingsModel
    /// One of `Page.settings`.
    let page: Page

    /// One Settings page of the Auto Git window (D15), and under it Save and Revert while a change is not saved.
    var body: some View {
        VStack(spacing: 0) {
            if let error = model.loadError {
                ContentUnavailableView("Cannot Read Settings", systemImage: "exclamationmark.triangle", description: Text(error))
                    .frame(maxHeight: .infinity)
            } else {
                form.id(page)
                if model.isDirty { saveBar }
            }
        }
        .navigationTitle("Settings")
        // The file that Save writes. Demo mode writes no file, so it shows no path (WIN-4).
        .navigationSubtitle(Demo.isOn ? "" : "~/.config/auto-git/config.json")
        .onAppear { model.load() }
    }

    private var form: some View {
        Form {
            // The page title and one line on what the page is for, as the page header (Rounds).
            Section {} header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title).font(.system(size: 20, weight: .semibold)).tracking(-0.4).foregroundStyle(.primary)
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                }
            }
            switch page {
            case .general: general
            case .autoApprove: approve
            case .autoMerge: merge
            case .linear: linear
            case .myPRs, .dryRun, .activity: EmptyView()
            }
        }
        .formStyle(.grouped)
        // Rows and the page title start at 40 pt, as the list sections do: 10 pt more than the grouped box's own 20 pt
        // margin, then its 10 pt inset.
        .contentMargins(.horizontal, 10, for: .scrollContent)
        // Labels and values are not text to copy; a grouped Form makes LabeledContent values selectable.
        .textSelection(.disabled)
    }

    private var summary: String {
        switch page {
        case .general: "How often a pass runs, and how Auto Git starts."
        case .autoApprove: "Approves your teammates' PRs that pass the rules."
        case .autoMerge: "Merges your own PRs when every condition holds."
        case .linear: "Links the Linear keys in My PRs to their issues."
        case .myPRs, .dryRun, .activity: ""
        }
    }

    /// Shows only while a change is not saved. Open at login is not in it: it applies at once.
    private var saveBar: some View {
        HStack(spacing: 8) {
            Text("Changes are not saved.").font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Revert") { model.revert() }
                .help("Go back to the saved settings")
            Button("Save") { model.save() }
                .keyboardShortcut("s")
                .buttonStyle(.borderedProminent)
                .help("Write the settings to ~/.config/auto-git/config.json")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var general: some View {
        Section {
            LabeledContent {
                // Any value typed in the field, or 1 min steps with the arrows; kept inside the range.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // A text binding updates while the user types, so the save bar shows and Command-S saves the value.
                    TextField("Minutes between passes",
                              text: Binding(get: { String(model.fields.intervalMinutes) },
                                            set: { Int($0).map { model.fields.intervalMinutes = min(max($0, 1), 1440) } }))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 48)
                    Text("min")
                    Stepper("Minutes between passes", value: $model.fields.intervalMinutes, in: 1...1440).labelsHidden()
                }
            } label: {
                described("Pass every", "A pass runs each function that is on.")
            }
            Toggle(isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) })) {
                described("Open at login", "Passes run only while Auto Git is open.")
            }
            Toggle(isOn: $model.showPRCount) {
                described("Show open PRs in the menu bar", "Shows the count next to the icon.")
            }
        }
    }

    @ViewBuilder private var approve: some View {
        Section {
            Toggle(isOn: $model.fields.approve.enabled) {
                described("Approve teammates' PRs", "Approves PRs from the authors below.")
            }
        }
        Section {
            Toggle(isOn: $model.fields.approve.skipDrafts) {
                described("Skip drafts", "Draft PRs are never approved.")
            }
            Toggle(isOn: $model.fields.approve.requireCIGreen) {
                described("Require green CI", "Approve only when every check passed.")
            }
            Toggle(isOn: $model.fields.approve.approveWithoutChecks) {
                described("Approve PRs with no checks", "A PR with no checks counts as green.")
            }
            .disabled(!model.fields.approve.requireCIGreen)
            TextField(text: $model.fields.approve.reviewBody, prompt: Text("None"), axis: .vertical) {
                described("Review body", "A comment on each approval.")
            }
            .lineLimit(1...3)
        }
        ListEditor(title: "Authors", help: "Approve open PRs from these GitHub users.",
                   placeholder: "GitHub login", items: $model.fields.approve.authors, model: model.authors,
                   add: Validation.add(login:to:))
        ListEditor(title: "Owners", help: "Only PRs in repos of these organizations. Empty: all.",
                   placeholder: "Organization", items: $model.fields.approve.owners, model: model.owners,
                   add: Validation.add(login:to:))
        ListEditor(title: "Excluded base branches", help: "PRs into these branches are never approved.",
                   placeholder: "Branch name", items: $model.fields.approve.excludeBases, model: model.bases,
                   add: Validation.add(branch:to:))
    }

    @ViewBuilder private var merge: some View {
        Section {
            Toggle(isOn: $model.fields.merge.enabled) {
                described("Merge my PRs", "Merges the PRs in Ready to merge.")
            }
            .help("Merge when not a draft, CI is green, approvals are met, the merge state is clean and no review thread is open.")
        }
        Section {
            Toggle(isOn: $model.fields.merge.allowWithoutChecks) {
                described("Merge PRs with no checks", "Off: a PR without checks is not green.")
            }
            TextField(text: $model.fields.merge.requireLabel, prompt: Text("None")) {
                described("Required label", "Merge only PRs with this label.")
            }
            Toggle(isOn: $model.fields.merge.deleteBranch) {
                described("Delete the branch", "After a merge. Off keeps the branch.")
            }
        }
        ListEditor(title: "Base branches", help: "Merge only PRs into these branches.",
                   placeholder: "Branch name", items: $model.fields.merge.bases, model: model.mergeBases,
                   add: Validation.add(branch:to:),
                   warning: Self.mergeBasesNote(model.fields.merge.bases),
                   warningIsRisk: model.fields.merge.bases.contains(where: MergeSettings.protectedBases.contains))
    }

    @ViewBuilder private var linear: some View {
        Section {
            TextField(text: $model.fields.linearWorkspace, prompt: Text("None")) {
                described("Workspace", "Keys open linear.app/<name>. Empty: off.")
            }
        }
        ListEditor(title: "Team keys", help: "Only keys of these teams link. Empty: all teams.",
                   placeholder: "Team key", items: $model.fields.linearTeamKeys, model: model.teams,
                   add: Validation.add(teamKey:to:))
    }
}

/// A list of strings under its name and explanation, with a text field to add one and the standard + and - buttons.
struct ListEditor: View {
    let title: String
    let help: String
    let placeholder: String
    @Binding var items: [String]
    @Bindable var model: ListEditorModel
    let add: (String, [String]) throws -> [String]
    var warning: String? = nil
    /// Orange triangle when true, a plain info line when false.
    var warningIsRisk = true

    var body: some View {
        Section {
            // No control beside it, so the explanation takes the full width.
            described(title, help, column: false)
            List(items, id: \.self, selection: $model.selection) { Text($0) }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .frame(height: 96)
                // An empty list says so (DESIGN.md P7).
                .overlay { if items.isEmpty { Text("No \(title.lowercased())").foregroundStyle(.secondary) } }
                .onDeleteCommand(perform: remove)
                .accessibilityLabel(title)
            HStack(spacing: 6) {
                // A grouped Form lays a plain TextField out as label and value, with no room for the field.
                TextField(placeholder, text: $model.input, prompt: Text(placeholder))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addInput)
                Button("Add", systemImage: "plus", action: addInput)
                    .labelStyle(.iconOnly)
                    .help("Add \(placeholder.lowercased())")
                    .disabled(model.input.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Remove", systemImage: "minus", action: remove)
                    .labelStyle(.iconOnly)
                    .help("Remove the selected items")
                    .disabled(model.selection.isEmpty)
            }
            if let warning {
                Label(warning, systemImage: warningIsRisk ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(warningIsRisk ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .font(.callout)
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }
        }
    }

    private func addInput() {
        do {
            items = try add(model.input, items)
            model.input = ""
            model.error = nil
        } catch {
            model.error = error.localizedDescription
        }
    }

    private func remove() {
        items.removeAll { model.selection.contains($0) }
        model.selection = []
    }
}

/// A setting's name and, under it in the secondary colour, what it does. In the label column (`column`), one maximum
/// width on every row keeps the labels one column and the controls another.
@MainActor func described(_ title: String, _ explanation: String, column: Bool = true) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(explanation).font(.callout).foregroundStyle(.secondary)
    }
    .frame(maxWidth: column ? 240 : .infinity, alignment: .leading)
}

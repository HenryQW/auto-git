import AppKit
import Observation
import PRAutoApproveCore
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

    var isDirty: Bool { fields != saved }

    /// Reads config.json again. Unsaved edits stay, so reopening the window does not lose them.
    func load() {
        guard !isDirty else { return }
        do {
            let d = try ConfigDocument.load(from: Job.config)
            doc = d
            fields = d.fields
            saved = d.fields
            loadError = nil
        } catch {
            doc = nil
            loadError = "Cannot read \(Job.config.path): \(error.localizedDescription)"
        }
    }

    func revert() {
        fields = saved
    }

    func save() {
        guard let doc else { return }
        do {
            try doc.save(fields, to: Job.config)
            fields = try Validation.validate(fields)
            saved = fields
            self.doc = try ConfigDocument.load(from: Job.config)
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
    @Bindable var model: SettingsModel

    var body: some View {
        // The author line at the foot of Settings, in every HenryQW app. A Form ignores a bottom safe-area inset
        // and scrolls under it, so the signature goes below the form.
        VStack(spacing: 0) {
            if let error = model.loadError {
                ContentUnavailableView("Cannot Read Settings", systemImage: "exclamationmark.triangle", description: Text(error))
                    .frame(maxHeight: .infinity)
            } else {
                Form {
                    ListEditor(title: "Authors", help: "The script approves open PRs from these GitHub users.",
                               placeholder: "GitHub login", items: $model.fields.authors, model: model.authors,
                               add: Validation.add(login:to:))
                    ListEditor(title: "Owners", help: "Only PRs in repositories of these users or organizations. Empty means all.",
                               placeholder: "User or organization", items: $model.fields.owners, model: model.owners,
                               add: Validation.add(login:to:))
                    Section("Rules") {
                        Toggle(isOn: $model.fields.skipDrafts) {
                            Text("Skip drafts")
                            Text("Draft PRs are never approved.")
                        }
                        Toggle(isOn: $model.fields.requireCIGreen) {
                            Text("Require green CI")
                            Text("Approve only when every check passed.")
                        }
                        Toggle(isOn: $model.fields.approveWithoutChecks) {
                            Text("Approve PRs with no checks")
                            Text("With green CI required, a PR that has no checks counts as green.")
                        }
                        .disabled(!model.fields.requireCIGreen)
                    }
                    ListEditor(title: "Excluded base branches", help: "PRs into these branches are never approved.",
                               placeholder: "Branch name", items: $model.fields.excludeBases, model: model.bases,
                               add: Validation.add(branch:to:))
                    Section {
                        TextField("Workspace", text: $model.fields.linearWorkspace)
                    } header: {
                        Text("Linear")
                    } footer: {
                        Text("My PRs links Linear keys to linear.app/<workspace>/issue/<key>.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ListEditor(title: "Linear team keys", help: "When not empty, My PRs links only keys of these teams.",
                               placeholder: "Team key", items: $model.fields.linearTeamKeys, model: model.teams,
                               add: Validation.add(teamKey:to:))
                    Section {
                        TextField("Review body", text: $model.fields.reviewBody, axis: .vertical)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(2...4)
                    } header: {
                        Text("Review body")
                    } footer: {
                        Text("The comment on each approval.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .formStyle(.grouped)
                .textSelection(.disabled)
                HStack {
                    Spacer()
                    Button("Revert") { model.revert() }.disabled(!model.isDirty)
                    Button("Save") { model.save() }
                        .keyboardShortcut("s")
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.isDirty)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            Signature()
        }
        .frame(width: 480, height: 640)
        .onAppear { model.load() }
    }
}

/// A list of strings with a text field to add one and the standard + and - buttons.
struct ListEditor: View {
    let title: String
    let help: String
    let placeholder: String
    @Binding var items: [String]
    @Bindable var model: ListEditorModel
    let add: (String, [String]) throws -> [String]

    var body: some View {
        Section {
            List(items, id: \.self, selection: $model.selection) { Text($0) }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .frame(height: 96)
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
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }
        } header: {
            Text(title)
        } footer: {
            Text(help).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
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

/// The author's picture and line; "Henry" is a link to henry.wang in the site's cobalt (Evidence Blue in dark mode).
struct Signature: View {
    /// henry.wang's Decisive Cobalt, oklch(0.488 0.217 264.4); in dark mode its Evidence Blue, oklch(0.77 0.116 264.4).
    private static let cobalt = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x8F / 255, green: 0xB3 / 255, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0x1D / 255, green: 0x4E / 255, blue: 0xD8 / 255, alpha: 1)
    }

    var body: some View {
        HStack(spacing: 8) {
            Bundle.main.image(forResource: "henry").map { Image(nsImage: $0).resizable().frame(width: 24, height: 24).clipShape(.circle) }
            Text("Made with [Henry](https://henry.wang) by AI 🤖.").font(.caption).lineLimit(1).fixedSize()
                .tint(Color(nsColor: Self.cobalt))
            Spacer(minLength: 0)
        }
        .padding(8)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }
}

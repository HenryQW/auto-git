import AppKit
import Observation
import PRAutoApproveCore
import SwiftUI

@MainActor @Observable
final class PRsModel {
    var prs: [PullRequest] = []
    var updated: Date?
    var error: String?
    var loading = false
    /// The row under the pointer; kept here because a view cannot own state without @State.
    var hovered: URL?

    var menuText: String {
        if error != nil { return "cannot load" }
        return updated == nil ? "loading" : MyPullRequests.countsText(prs)
    }

    /// One `gh api graphql` call; reads only.
    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await Shell.run("/usr/bin/env", ["gh", "api", "graphql", "-f", "query=\(MyPullRequests.query)"],
                                        env: Job.environment())
            guard r.status == 0 else {
                error = "gh exited with status \(r.status). \(r.message)"
                return
            }
            prs = try MyPullRequests.parse(Data(r.out.utf8))
            updated = Date()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct MyPRsView: View {
    @Bindable var model: PRsModel

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                Divider()
            }
            if model.prs.isEmpty {
                if model.updated == nil && model.error == nil {
                    ProgressView().frame(maxHeight: .infinity)
                } else {
                    ContentUnavailableView("No Open PRs", systemImage: "arrow.triangle.pull").frame(maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.prs) { PRRow(pr: $0, model: model) }
                    }
                    .padding(6)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 200)
        .navigationSubtitle(model.updated.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                .keyboardShortcut("r")
                .disabled(model.loading)
                .help("Load the PRs again")
        }
        .onAppear { Task { await model.refresh() } }
    }
}

/// One dense line: CI dot, title, repo and number, base branch, approvals, age.
struct PRRow: View {
    let pr: PullRequest
    @Bindable var model: PRsModel

    var body: some View {
        Button { NSWorkspace.shared.open(pr.url) } label: {
            HStack(spacing: 8) {
                CIDot(state: pr.ci)
                Image(systemName: pr.isDraft ? "circle.dashed" : "arrow.triangle.pull")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(pr.title)
                    .foregroundStyle(pr.isDraft ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(verbatim: "\(pr.repo.split(separator: "/").last ?? "")#\(pr.number)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 170, alignment: .trailing)
                Label(pr.base, systemImage: "arrow.branch")
                    .labelStyle(BranchLabelStyle())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(width: 96, alignment: .leading)
                ReviewBadge(decision: pr.reviewDecision, approvals: pr.approvals)
                    .frame(width: 52, alignment: .leading)
                Text(verbatim: Self.age(pr.updatedAt))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 36, alignment: .trailing)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(model.hovered == pr.id ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { model.hovered = pr.id } else if model.hovered == pr.id { model.hovered = nil }
        }
        .help("\(pr.repo)#\(pr.number) into \(pr.base). Click to open on GitHub.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(pr.title), \(pr.repo) number \(pr.number)\(pr.isDraft ? ", draft" : "")")
        .accessibilityValue("CI \(pr.ci.rawValue), \(pr.approvals) approvals, into \(pr.base)")
        .accessibilityAddTraits(.isLink)
    }
}

extension PRRow {
    /// Compact age, for example "5m", "4h", "3d". The full date is in the PR on GitHub.
    static func age(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        return switch s {
        case ..<60: "now"
        case ..<3600: "\(s / 60)m"
        case ..<86_400: "\(s / 3600)h"
        default: "\(s / 86_400)d"
        }
    }
}

struct BranchLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 9))
            configuration.title
        }
    }
}

/// A small coloured symbol; the shape differs too, so colour is not the only cue.
struct CIDot: View {
    let state: CIState

    var body: some View {
        let (symbol, color): (String, Color) = switch state {
        case .passing: ("circle.fill", .green)
        case .failing: ("xmark.circle.fill", .red)
        case .pending: ("circle.dotted", .orange)
        case .none: ("circle", .secondary)
        }
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 10)
            .help("CI \(state.rawValue)")
    }
}

/// A compact capsule: a check and the number of approvals. Changes requested shows as an orange mark.
struct ReviewBadge: View {
    let decision: String?
    let approvals: Int

    var body: some View {
        HStack(spacing: 4) {
            if approvals > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold))
                    Text("\(approvals)").monospacedDigit()
                }
                .font(.system(size: 11))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: .capsule)
                .foregroundStyle(decision == "APPROVED" ? .green : .secondary)
            }
            if decision == "CHANGES_REQUESTED" {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help("Changes requested")
            }
        }
    }
}

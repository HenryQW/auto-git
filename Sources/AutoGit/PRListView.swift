import AppKit
import AutoGitCore
import Observation
import SwiftUI

/// The state of one list page: search, selection, folds and hover. The window keeps it while the page is closed.
@MainActor @Observable
final class PRListState {
    var query = ""
    /// The selected row's id.
    var selection: String?
    /// Sections whose fold the user changed from the section's default.
    var toggled: Set<String> = []
    /// Sections whose fold line ("6 skipped") the user opened.
    var openFolds: Set<String> = []
    /// The row, header or fold line under the pointer, which then shows the grey hover fill.
    var hovered: String?
    /// The mark in a row under the pointer; the row keeps its own hover fill.
    var hoveredMark: String?

    /// A search shows every match, so nothing is folded while it runs.
    func isFolded(_ s: PRSection) -> Bool { query.isEmpty && s.folded != toggled.contains(s.id) }
    func isOpen(_ s: PRSection) -> Bool { !query.isEmpty || openFolds.contains(s.id) }

    /// The rows that show, top to bottom: the arrow keys move through them.
    func visibleRows(_ sections: [PRSection]) -> [PRRow] {
        sections.flatMap { s in isFolded(s) ? [] : s.rows + (isOpen(s) ? s.foldedRows : []) }
    }

    func hover(_ id: String, _ inside: Bool) {
        if inside { hovered = id } else if hovered == id { hovered = nil }
    }
}

/// A page's own item in the row menu, after Open on GitHub and Copy Link.
struct RowCommand: Identifiable {
    let title: String
    let action: () -> Void
    var id: String { title }
}

/// The one list view of My PRs, Dry Run and Activity (D15): the toolbar's title, subtitle and search (the page adds its
/// one primary action), sections that fold, and rows that select (arrow keys), open (Return or double-click), copy
/// their link (Command-C) and have a row menu. Edges as in Rounds: 16 pt for the chevron, 40 pt for the section name and
/// the row mark, 60 pt for the row title; fills start 8 pt from the edge.
struct PRListView<Empty: View>: View {
    let title: String
    let subtitle: String
    /// Every section; the view applies the search.
    let sections: [PRSection]
    @Bindable var state: PRListState
    private let empty: Empty
    private let commands: (PRRow) -> [RowCommand]
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool

    init(title: String, subtitle: String, sections: [PRSection], state: PRListState,
         commands: @escaping (PRRow) -> [RowCommand] = { _ in [] }, @ViewBuilder empty: () -> Empty) {
        self.commands = commands
        self.title = title
        self.subtitle = subtitle
        self.sections = sections
        self.state = state
        self.empty = empty()
    }

    var body: some View {
        let shown = PRSection.search(sections, state.query)
        Group {
            if !shown.isEmpty {
                list(shown)
            } else if state.query.trimmingCharacters(in: .whitespaces).isEmpty {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView.search(text: state.query)
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .searchable(text: $state.query, placement: .toolbar, prompt: "Search")
        .modifier(SearchFocus(focused: $searchFocused))
        // Command-F: the search field takes the keyboard focus. A key equivalent in the window comes before the menus.
        .background {
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f")
                .focusable(false)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    private func list(_ shown: [PRSection]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: a list holds at most a few hundred rows, and the selection can scroll to any of them.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { section($0) }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onChange(of: state.selection) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .focusable()
        .focused($listFocused)
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1, shown) }
        .onKeyPress(.upArrow) { move(-1, shown) }
        .onKeyPress(.return) {
            guard let row = selected(shown), row.url != nil else { return .ignored }
            open(row)
            return .handled
        }
        .onCopyCommand {
            guard let url = selected(shown)?.url else { return [] }
            return [NSItemProvider(object: url.absoluteString as NSString)]
        }
    }

    /// A section's header and, unless it is folded, its rows and its fold line. A click on the header folds it.
    @ViewBuilder
    private func section(_ s: PRSection) -> some View {
        let folded = state.isFolded(s), hoverID = "section " + s.id
        Button {
            state.toggled.formSymmetricDifference([s.id])
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").rotationEffect(.degrees(folded ? 0 : 90)).frame(width: 16)
                // At narrow widths the note moves under the title, so neither is cut.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        sectionTitle(s)
                        Spacer(minLength: 8)
                        sectionNote(s)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        sectionTitle(s)
                        sectionNote(s)
                    }
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(state.hovered == hoverID ? 0.08 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .onHover { state.hover(hoverID, $0) }
        .help(folded ? "Show the rows" : "Hide the rows")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([s.title, s.count.map(String.init), s.note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(folded ? "Folded" : "Unfolded")
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityAction { state.toggled.formSymmetricDifference([s.id]) }
        if !folded {
            ForEach(s.rows) { row($0) }
            if !s.foldedRows.isEmpty {
                // A search shows every match, so its fold line would do nothing and count rows that do not show.
                if state.query.isEmpty { foldLine(s) }
                if state.isOpen(s) { ForEach(s.foldedRows) { row($0) } }
            }
        }
    }

    private func sectionTitle(_ s: PRSection) -> some View {
        HStack(spacing: 8) {
            // A small tracked label: section names are taxonomy, not titles.
            Text(s.title).tracking(0.4)
            if let count = s.count { Text("\(count)").monospacedDigit().foregroundStyle(.tertiary) }
        }
        .fixedSize()
    }

    @ViewBuilder private func sectionNote(_ s: PRSection) -> some View {
        if let note = s.note { Text(note).fontWeight(.regular).fixedSize() }
    }

    /// One line for the rows behind the fold ("6 skipped"); a click shows or hides them.
    private func foldLine(_ s: PRSection) -> some View {
        let open = state.isOpen(s), hoverID = "fold " + s.id
        return Button {
            state.openFolds.formSymmetricDifference([s.id])
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                Text(s.foldLabel)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, 32)
            .padding(.trailing, 8)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(state.hovered == hoverID ? 0.08 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { state.hover(hoverID, $0) }
        .accessibilityLabel(s.foldLabel)
        .accessibilityValue(open ? "Shown" : "Hidden")
    }

    /// A row: a click selects it, a double-click opens it. Selection is the accent fill; hover is the grey fill.
    private func row(_ row: PRRow) -> some View {
        let selected = state.selection == row.id, hovered = state.hovered == row.id
        return PRRowView(row: row, state: state)
            .padding(.leading, 24)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .environment(\.backgroundProminence, selected ? .increased : .standard)
            .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(hovered ? 0.08 : 0)),
                        in: .rect(cornerRadius: 6))
            .contentShape(.rect)
            .onTapGesture {
                state.selection = row.id
                listFocused = true
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { open(row) })
            .onHover { state.hover(row.id, $0) }
            .contextMenu { menu(row) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(row.mark.name), \(row.title)")
            .accessibilityValue(row.subtitle)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { open(row) }
            .accessibilityActions { menu(row) }
            .id(row.id)
    }

    /// The row menu. Return and Command-C work on the selected row without it.
    @ViewBuilder
    private func menu(_ row: PRRow) -> some View {
        if let url = row.url {
            Button("Open on GitHub") { NSWorkspace.shared.open(url) }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
        ForEach(row.issues, id: \.key) { issue in
            Button("Open \(issue.key) in Linear") { NSWorkspace.shared.open(issue.url) }
        }
        let own = commands(row)
        if !own.isEmpty {
            Divider()
            ForEach(own) { c in Button(c.title, action: c.action) }
        }
    }

    private func selected(_ shown: [PRSection]) -> PRRow? {
        state.visibleRows(shown).first { $0.id == state.selection }
    }

    private func open(_ row: PRRow) {
        if let url = row.url { NSWorkspace.shared.open(url) }
    }

    /// Down from no selection picks the first row; up picks the last.
    private func move(_ step: Int, _ shown: [PRSection]) -> KeyPress.Result {
        let rows = state.visibleRows(shown)
        guard !rows.isEmpty else { return .ignored }
        let next = rows.firstIndex { $0.id == state.selection }.map { $0 + step } ?? (step > 0 ? 0 : rows.count - 1)
        state.selection = rows[min(max(next, 0), rows.count - 1)].id
        return .handled
    }
}

/// `searchFocused` is new in macOS 15; on macOS 14 Command-F does nothing.
private struct SearchFocus: ViewModifier {
    let focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.searchFocused(focused) } else { content }
    }
}

/// Rounds row anatomy: the mark, the title (body, medium) and the subtitle (caption, secondary), then the time (caption2
/// monospaced) and the grey marks under it. At narrow widths the time and the marks move under the text, in one line.
struct PRRowView: View {
    let row: PRRow
    let state: PRListState
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        // The mark centres on the middle of the title's capitals, not on its baseline.
        let capMiddle = NSFont.preferredFont(forTextStyle: .body).capHeight / 2
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: row.mark.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(prominence == .increased ? .white : row.mark.tone.color)
                // A symbol wider than the 12 pt column (Skipped) shrinks to fit, so it never pushes into the title.
                .scaleEffect(Self.fit(row.mark.symbol))
                .frame(width: 12)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capMiddle }
                .help(row.mark.name)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    text
                    Spacer(minLength: 4)
                    metadata
                }
                .frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    text
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        time
                        marks
                    }
                    .fixedSize()
                }
            }
        }
    }

    /// The scale that fits a mark in 12 pt at its caption size: 1 for every symbol that already fits.
    private static func fit(_ symbol: String) -> CGFloat {
        let config = NSImage.SymbolConfiguration(pointSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .semibold)
        let width = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)?.size.width ?? 0
        return width > 12 ? 12 / width : 1
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title)
                .fontWeight(.medium)
                .lineLimit(1)
                .foregroundStyle(row.dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            if !row.subtitle.isEmpty {
                Text(row.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(row.wraps ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metadata: some View {
        VStack(alignment: .trailing, spacing: 2) {
            time
            marks
        }
        // The marks are never cut: the title gives way first.
        .fixedSize()
    }

    @ViewBuilder private var time: some View {
        if let time = row.time { Text(Self.text(time)).font(.caption2.monospaced()).foregroundStyle(.secondary) }
    }

    @ViewBuilder private var marks: some View {
        if row.approvals != nil || !row.issues.isEmpty {
            HStack(spacing: 8) {
                if let n = row.approvals {
                    HStack(spacing: 2) {
                        Image(systemName: "checkmark")
                        Text("\(n)")
                    }
                    .help("Approvals")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(n) approvals")
                }
                ForEach(row.issues, id: \.key) { IssueMark(issue: $0, hoverID: row.id + " " + $0.key, state: state) }
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
        }
    }

    private static func text(_ time: RowTime) -> String {
        switch time {
        case .age(let date): RowTime.ageText(date, now: Date())
        case .clock(let date): date.formatted(date: .omitted, time: .shortened)
        }
    }
}

/// A Linear key under a row's time: grey text with the grey hover fill; a click opens the issue.
private struct IssueMark: View {
    let issue: IssueLink
    let hoverID: String
    let state: PRListState

    var body: some View {
        Button(issue.key) { NSWorkspace.shared.open(issue.url) }
            .buttonStyle(.plain)
            .background {
                // Outside the layout, so the mark stays aligned under the time.
                RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(state.hoveredMark == hoverID ? 0.08 : 0)).padding(-2)
            }
            .onHover { inside in
                if inside { state.hoveredMark = hoverID } else if state.hoveredMark == hoverID { state.hoveredMark = nil }
            }
            .help("Open \(issue.key) in Linear")
            .accessibilityLabel("Linear issue \(issue.key)")
    }
}

extension RowMark.Tone {
    /// The Rounds colour roles (DESIGN.md P4).
    var color: Color {
        switch self {
        case .running: .blue
        case .ready: .green
        case .failed: .red
        case .muted: Color(nsColor: .secondaryLabelColor)
        case .merged: .purple
        }
    }
}

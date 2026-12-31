import IndexKit
import SwiftUI
import VaultKit

/// A note's related notes, as the Mac's margin lists them (links and recall made one): first last
/// time and what's still open (or a weekly note's or a draft's own groups), then the notes sharing its tags or people, all of them first, then fewer, newest first in each; then
/// the notes linking to it, grouped by what they are to it (articles by this person, meetings
/// with them…). Type chips at the top narrow both. Each group folds. It opens half way, with the
/// note above still scrolling, and goes up to the whole screen.
struct RelatedSheet: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: NoteSession
    @State private var folded: Set<String> = []
    /// Groups of lines showing every one, not only the first few.
    @State private var showingAll: Set<String> = []

    private static let shown = 4
    private var hasRecall: Bool { session.found.lastTime != nil || session.found.openCount > 0 || !session.found.groups.isEmpty }

    var body: some View {
        let related = session.related
        NavigationStack {
            List {
                recallSections
                // The type chips, above what they narrow and scrolling with it. (Kept at the top, the
                // list showed between them.)
                if !related.types.isEmpty {
                    Section {
                        TypeChips(types: related.types, selection: $session.relatedType)
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                    .listSectionSpacing(0)
                }
                ForEach(related.tiers) { tier in
                    tierSection(tier, related: related)
                }
                ForEach(related.links.groups) { group in
                    linkSection(group)
                }
            }
            .listStyle(.sidebar)
            // (The list's own room above its first section is for a heading, not chips.)
            .contentMargins(.top, related.types.isEmpty || hasRecall ? nil : 0, for: .scrollContent)
            .navigationTitle("Related notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .overlay {
                if session.relatedIsLoaded, related.isEmpty, !hasRecall {
                    ContentUnavailableView("Nothing related", systemImage: "link")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    // MARK: What came before

    @ViewBuilder private var recallSections: some View {
        let found = session.found
        if let last = found.lastTime { lastTimeSection(last) }
        if found.openCount > 0 { openSection }
        ForEach(found.groups) { group in
            if group.rows.contains(where: { $0.line != nil }) {
                linesSection(group.title, lines: group.rows.compactMap { row in
                    row.line.map { Line(noteID: row.noteID, text: $0.text, range: $0.range, from: RelatedLabels.from(store.note(row.noteID)?.title, $0.kind)) }
                })
            } else {
                Section(isExpanded: expanded(group.title)) {
                    ForEach(group.rows) { row in
                        Button { session.openRelated(row.noteID) } label: {
                            RelatedRow(title: store.note(row.noteID)?.title ?? row.noteID, date: row.day.flatMap(Recall.dayDate), context: row.why)
                        }
                    }
                } header: {
                    heading(group.title, count: group.rows.count)
                }
            }
        }
        if hasRecall, !found.notDownloaded.isEmpty {
            Text("Some earlier notes aren’t downloaded, so this may not be everything.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    /// Last time, with what's worth seeing again in it, and the note itself.
    private func lastTimeSection(_ last: RecallFindings.LastTime) -> some View {
        Section(isExpanded: expanded("last time")) {
            let lines = last.highlights.lines
            ForEach(showingAll.contains("last time") ? lines : Array(lines.prefix(shown(of: lines.count)))) { line in
                lineRow(line.text, from: RelatedLabels.label(line.kind)) { session.openRelated(last.id, at: line.range) }
            }
            showAll("last time", count: lines.count)
            Button("Open note") { session.openRelated(last.id) }
                .foregroundStyle(.tint)
        } header: {
            heading(last.isSameMeeting ? "Last time" : last.title, detail: last.day.map { Recall.shown(day: $0) })
        }
    }

    /// What's still open in the weekly notes, then in the earlier meetings. Not to be ticked
    /// here: that would change an old note from outside it. A tap opens its note at the line.
    private var openSection: some View {
        let weekly = session.found.weeklyOpen.map { found in
            Line(noteID: found.item.noteID, text: found.item.text, range: found.item.range,
                 from: store.note(found.item.noteID)?.title ?? "Weekly note")
        }
        let meetings = session.found.stillOpen.map { carried in
            Line(noteID: carried.noteID, text: carried.line.text, range: carried.line.range, from: RelatedLabels.from(store.note(carried.noteID).map { note in
                Recall.day(note.name).map { "From " + Recall.shown(day: $0) } ?? note.title
            }, carried.line.kind))
        }
        return linesSection("Still open", lines: weekly + meetings)
    }

    /// A line of another note, and where it's from.
    private struct Line: Identifiable {
        var noteID: Note.ID
        var text: String
        var range: NSRange
        var from: String?
        var id: String { "\(noteID)#\(range.location)" }
    }

    private func linesSection(_ title: String, lines: [Line]) -> some View {
        Section(isExpanded: expanded(title)) {
            ForEach(showingAll.contains(title) ? lines : Array(lines.prefix(shown(of: lines.count)))) { line in
                lineRow(line.text, from: line.from) { session.openRelated(line.noteID, at: line.range) }
            }
            showAll(title, count: lines.count)
        } header: {
            heading(title, count: lines.count)
        }
    }

    private func lineRow(_ text: String, from: String?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text(RelatedLabels.shown(text)).foregroundStyle(.primary).lineLimit(4)
                if let from { Text(from).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .accessibilityHint("Opens the note at this line.")
    }

    /// The first few, unless that would leave out only one.
    private func shown(of count: Int) -> Int { count <= Self.shown + 1 ? count : Self.shown }

    @ViewBuilder private func showAll(_ key: String, count: Int) -> some View {
        if count > shown(of: count), !showingAll.contains(key) {
            Button("Show all \(count.formatted())") { showingAll.insert(key) }
                .foregroundStyle(.tint)
        }
    }

    // MARK: Related notes

    /// The notes sharing as many of this note's tags or people.
    private func tierSection(_ tier: RelatedNotes.Tier, related: RelatedNotes) -> some View {
        let key = "shared \(tier.sharedCount)"
        // Which of them, unless it's all or there's only one.
        let showsNames = tier.sharedCount < (related.recall?.names.count ?? 0)
        let isLast = tier.id == related.tiers.last?.id
        return Section(isExpanded: expanded(key)) {
            ForEach(tier.notes) { (shared: RelatedNotes.Shared) in
                Button { session.openRelated(shared.noteID) } label: {
                    RelatedRow(title: shared.title, type: session.relatedType == nil ? shared.type : nil, date: shared.date,
                               context: showsNames ? shared.names.joined(separator: " · ") : nil)
                }
            }
            // A folding section has no footer.
            if isLast, related.sharedBeyondLimit > 0 {
                Text("And \(related.sharedBeyondLimit.formatted()) more, sharing less")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            heading(tier.heading, count: tier.notes.count)
        }
    }

    /// The notes linking here that are one thing to it (by, about, with…).
    private func linkSection(_ group: LinkGroups.Group) -> some View {
        let key = "links \(group.relation.label)"
        let title = Self.capitalized(RelatedNotes.phrase(for: group, ownType: session.ownType))
        return Section(isExpanded: expanded(key)) {
            ForEach(group.backlinks) { (backlink: Backlink) in
                Button { session.open(backlink) } label: {
                    RelatedRow(title: backlink.title, type: session.relatedType == nil ? backlink.type : nil, date: backlink.date,
                               context: group.relation == .mentioned ? backlink.context : nil)
                }
            }
        } header: {
            heading(title, count: group.backlinks.count)
        }
    }

    static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private func expanded(_ key: String) -> Binding<Bool> {
        Binding(get: { !folded.contains(key) }, set: { isOpen in
            if isOpen { folded.remove(key) } else { folded.insert(key) }
        })
    }

    /// A group's heading, bold and in the text colour, with how many it holds. (The list's own
    /// chevron, beside it, folds it.)
    private func heading(_ title: String, count: Int) -> some View { heading(title, detail: count.formatted()) }

    private func heading(_ title: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // In the text colour, not the list's grey for headings (decided for the Mac's panel).
            Text(title)
                .font(.headline)
                .foregroundStyle(Color(uiColor: .label))
                .lineLimit(2)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
}

/// One related note: its title, then its type and date, then what it shares or the line its
/// link is on.
private struct RelatedRow: View {
    let title: String
    var type: String?
    var date: Date?
    var context: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .foregroundStyle(.primary)
                .lineLimit(2)
            let details = [type, date.map { $0.formatted(.dateTime.day().month(.abbreviated).year()) }].compactMap { $0 }
            if !details.isEmpty {
                Text(details.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let context, !context.isEmpty {
                Text(context)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
    }
}

/// The types among the related notes, with how many of each, to narrow them to one: All first,
/// in a line that scrolls sideways.
private struct TypeChips: View {
    let types: [(type: String, count: Int)]
    @Binding var selection: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("All", count: nil, isOn: selection == nil) { selection = nil }
                ForEach(types, id: \.type) { item in
                    let isOn = selection?.caseInsensitiveCompare(item.type) == .orderedSame
                    chip(item.type, count: item.count, isOn: isOn) { selection = isOn ? nil : item.type }
                }
            }
            .padding(.horizontal, 4)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, count: Int?, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if let count { Text("\(count)").monospacedDigit().foregroundStyle(isOn ? .primary : .secondary) }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(Capsule().fill(isOn ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

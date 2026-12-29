import IndexKit
import SwiftUI
import VaultKit

/// Everyone the notes name: those in the newest notes, then all of them, by name, with letters
/// down the side to jump to. Then what else is in the vault's folder for people.
struct PeopleScreen: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        let people = store.vaultPeople, others = others(than: people)
        List {
            // (In a short list they'd only be there twice.)
            if people.people.count > 12 {
                Section("Lately") {
                    ForEach(people.lately(5)) { person in link(person, date: person.last) }
                }
            }
            ForEach(people.byLetter, id: \.letter) { letter, people in
                Section(letter) { ForEach(people) { link($0) } }
                    .sectionIndexLabel(Text(letter))
            }
            if !others.isEmpty {
                Section("Notes") { ForEach(others) { NoteLink(note: $0, inFolder: true) } }
            }
        }
        .listSectionIndexVisibility(people.people.count > 30 ? .visible : .hidden)
        .pageTitle(store.look(of: .people).title)
        .overlay { if people.people.isEmpty { ContentUnavailableView("No people", systemImage: "person.2",
            description: Text("Those in a note’s people property show here.")) } }
    }

    private func link(_ person: VaultPeople.Person, date: Date? = nil) -> some View {
        NavigationLink(value: Route.person(person.name)) {
            HStack {
                Text(person.name)
                if let date {
                    Spacer(minLength: 8)
                    Text(HomeScreen.day(for: date)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .homePlaceMenu(.person(person.name))
    }

    /// The notes in the people folder that aren't anyone's.
    private func others(than people: VaultPeople) -> [Note] {
        guard let folder = store.peopleFolder else { return [] }
        let own = Set(people.people.compactMap(\.note))
        return store.notes(in: folder).filter { !own.contains($0.id) }
    }
}

/// Someone's page, as on the Mac: their own note, the notes with them and by them, then those
/// that only mention them, in the chosen order.
struct PersonScreen: View {
    @EnvironmentObject private var store: PhoneStore
    let name: String
    @State private var showsAllWith = false
    @State private var showsAllBy = false
    @State private var showsMentions = false
    /// Nil until they've been looked for.
    @State private var mentioning: [Note.ID]?

    private static let folded = 5

    var body: some View {
        let person = store.vaultPeople.person(named: name)
        let shown = person?.name ?? name
        let byID = Dictionary(store.notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let found = { (ids: [Note.ID]) in ids.compactMap { byID[$0] }.sorted(by: store.sort) }
        let mentions = found(mentioning ?? [])
        List {
            if let note = person?.note.flatMap({ byID[$0] }) {
                Section {
                    NavigationLink(value: Route.note(note.id)) { PlaceRow(title: "\(shown)’s note", symbol: "person.text.rectangle", count: nil) }
                }
            }
            notes(found(person?.with ?? []), title: "With \(shown)", showsAll: $showsAllWith)
            notes(found(person?.by ?? []), title: "By \(shown)", showsAll: $showsAllBy)
            if !mentions.isEmpty {
                Section {
                    Button { withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .default) { showsMentions.toggle() } } label: {
                        HStack {
                            Text("Mentioned in").foregroundStyle(.primary)
                            Spacer()
                            Text("\(mentions.count)").foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(showsMentions ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(showsMentions ? "Hides them" : "Shows them")
                    if showsMentions { ForEach(mentions) { NoteLink(note: $0) } }
                }
            }
        }
        .pageTitle(shown)
        .task(id: store.indexUpdates) {
            guard let person = store.vaultPeople.person(named: name) else { return }
            mentioning = await store.mentions(of: person)
        }
        .overlay {
            if person?.note == nil, person?.with.isEmpty != false, person?.by.isEmpty != false, mentioning?.isEmpty != false {
                ContentUnavailableView("No notes", systemImage: "person")
            }
        }
    }

    @ViewBuilder private func notes(_ notes: [Note], title: String, showsAll: Binding<Bool>) -> some View {
        if !notes.isEmpty {
            // (No "Show all" for one more.)
            let isCut = !showsAll.wrappedValue && notes.count > Self.folded + 1
            Section(title) {
                ForEach(isCut ? Array(notes.prefix(Self.folded)) : notes) { NoteLink(note: $0) }
                if isCut { Button("Show all \(notes.count)") { showsAll.wrappedValue = true } }
            }
        }
    }
}

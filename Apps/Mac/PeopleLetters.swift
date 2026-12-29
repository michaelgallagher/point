import AppKit
import IndexKit
import SwiftUI

// People from A to Z: letters down the list's side, to go straight to someone.

extension VaultModel {
    /// The ways to sort People, for a menu.
    var peopleSortChoices: [(title: String, isOn: Bool, choose: @MainActor (VaultModel) -> Void)] {
        [("Most Mentioned", PeopleSort.mentions), ("Name", .name), ("Surname", .surname)].map { title, sort in
            (title, store.peopleSort == sort, { $0.store.peopleSort = sort })
        }
    }
}

/// How the letters beside People reach the list: it says how to go to one.
@MainActor final class LetterJump {
    var go: ((String) -> Void)?
}

/// The letters down the side of People: held and drawn along, the list goes to each, shown large.
struct LetterScrubber: View {
    let people: LetteredNames
    let jump: (String) -> Void
    @State private var held: String?

    /// As wide as the room beside the rows.
    static var width: CGFloat { SidebarTableView.rowInset }
    /// How much narrower the rows are beside them: a selected row's highlight reaches further
    /// than its words, and would be under the letters.
    static let room: CGFloat = 8

    var body: some View {
        let letters = PeopleIndex.alphabet + (people.letters.last == PeopleIndex.noLetter ? [PeopleIndex.noLetter] : [])
        GeometryReader { space in
            let each = min(20, space.size.height / CGFloat(letters.count))
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .font(.system(size: min(10, each * 0.75), weight: .semibold))
                        // Paler, one nobody's under.
                        .foregroundStyle(letter == held ? AnyShapeStyle(Color.accentColor) : people.letters.contains(letter) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
                        .frame(width: Self.width, height: each)
                        .overlay(alignment: .trailing) { if letter == held { bubble(letter) } }
                }
            }
            .overlay {
                PressArea { y in
                    if let y { go(to: letters[min(max(Int(y / each), 0), letters.count - 1)]) } else { held = nil }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: Self.width)
        .accessibilityElement()
        .accessibilityLabel("Jump to a letter")
        .accessibilityValue(held ?? "")
        .accessibilityAdjustableAction { direction in
            let at = held.flatMap { letters.firstIndex(of: $0) } ?? -1, next = direction == .increment ? at + 1 : at - 1
            if letters.indices.contains(next) { go(to: letters[next]) }
        }
    }

    private func go(to letter: String) {
        guard letter != held else { return }
        held = letter
        jump(letter)
    }

    private func bubble(_ letter: String) -> some View {
        Text(letter)
            .font(.system(size: 26, weight: .semibold))
            .frame(width: 48, height: 48)
            .background(.regularMaterial, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator) }
            .fixedSize()
            .offset(x: -(Self.width + 10))
            .allowsHitTesting(false)
    }
}

/// Tells how far down it the mouse is while it's held, then nil. (Not a gesture: those let the
/// first press on a window that's behind go by.)
private struct PressArea: NSViewRepresentable {
    let pressed: (CGFloat?) -> Void

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.pressed = pressed }

    final class Area: NSView {
        var pressed: ((CGFloat?) -> Void)?
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private func tell(_ event: NSEvent) { pressed?(convert(event.locationInWindow, from: nil).y) }
        override func mouseDown(with event: NSEvent) { tell(event) }
        override func mouseDragged(with event: NSEvent) { tell(event) }
        override func mouseUp(with event: NSEvent) { pressed?(nil) }
    }
}

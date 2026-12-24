import AppKit
import SwiftUI

// The new one-column sidebar's rows, each drawn from plain values, so they can be drawn (and
// looked at) without the app. `ColumnRow`, in ColumnSidebar.swift, makes them from the model.

/// Where things are: everything starts at one left edge.
enum ColumnMetrics {
    static let edge: CGFloat = 20
    /// How far in a selected row's shape is, and its corners.
    static let rowInset: CGFloat = 10
    static let rowRadius: CGFloat = 9
    static let placeHeight: CGFloat = 34
    static let headingHeight: CGFloat = 40
    /// Set apart from the places before it: Inbox from the rest, and the trash.
    static let gap: CGFloat = 14
    static let personHeight: CGFloat = 30
    /// Above the first name under a letter.
    static let letterGap: CGFloat = 7
    static let personStart: CGFloat = 46
    static let iconWidth: CGFloat = 20
    static let arrowWidth: CGFloat = 12
    static let tagIndent: CGFloat = 18

    static func tagArrow(depth: Int) -> CGFloat { edge + CGFloat(depth) * tagIndent }
    static func tagName(depth: Int) -> CGFloat { tagArrow(depth: depth) + arrowWidth + 6 }
    static func tagHeight(depth: Int) -> CGFloat { depth == 0 ? 34 : 29 }

    // A note's row.
    @MainActor static let titleFont = NSFont.systemFont(ofSize: 14, weight: .medium)
    static let titleLine: CGFloat = 18
    static let titleLines = 2
    /// Its unread dot's room, at the row's right.
    static let dotRoom: CGFloat = 16
    static let markRoom: CGFloat = 20

    static func noteHeight(lines: Int, hasSecondLine: Bool, compact: Bool) -> CGFloat {
        CGFloat(min(max(lines, 1), titleLines)) * titleLine + (hasSecondLine ? 18 : 0) + (compact ? 10 : 18)
    }
    static func titleWidth(rowWidth: CGFloat, marks: Int) -> CGFloat {
        max(rowWidth - edge * 2 - dotRoom - CGFloat(marks) * markRoom, 20)
    }
}

/// A selected row's shape: soft, with the text still dark on it.
struct ColumnSelection: View {
    var inWhite = false
    /// Room kept at its right (for the letters beside People).
    var trailing: CGFloat = ColumnMetrics.rowInset
    var body: some View {
        RoundedRectangle(cornerRadius: ColumnMetrics.rowRadius, style: .continuous)
            .fill(inWhite ? ColumnColors.selectedCard : ColumnColors.selected)
            .shadow(color: .black.opacity(inWhite ? 0.12 : 0), radius: 1, y: 1)
            .padding(.leading, ColumnMetrics.rowInset)
            .padding(.trailing, trailing)
            .padding(.vertical, 1)
    }
}

private struct ColumnCount: View {
    let count: Int
    var body: some View {
        Text(count.formatted()).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(ColumnColors.grey).fixedSize()
    }
}

/// A place: a folder, Tags, a saved filter.
struct ColumnPlaceRow: View {
    let symbol: String
    let hue: ColumnColors.Hue
    let name: String
    /// Only where it says there's something to do (Inbox, a saved filter).
    var count: Int?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(hue.color).frame(width: ColumnMetrics.iconWidth)
            Text(name).font(.system(size: 14)).foregroundStyle(ColumnColors.ink).lineLimit(1)
            Spacer(minLength: 0)
            if let count { ColumnCount(count: count) }
        }
        .padding(.horizontal, ColumnMetrics.edge)
        .frame(height: ColumnMetrics.placeHeight)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// A heading over notes: a month, or a section.
struct ColumnHeadingRow: View {
    let title: String
    /// Folded or not, if it folds.
    var isOpen: Bool?

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if let isOpen { ColumnArrow(isOpen: isOpen) }
        }
        .foregroundStyle(ColumnColors.ink)
        .padding(.horizontal, ColumnMetrics.edge)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityAddTraits(.isHeader)
    }
}

struct ColumnArrow: View {
    let isOpen: Bool
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(ColumnColors.grey)
            .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: ColumnMetrics.arrowWidth)
    }
}

/// A row that unfolds something kept out of the way: older notes, tags with no place.
struct ColumnFoldRow: View {
    let title: String
    let count: Int?
    let isOpen: Bool

    var body: some View {
        HStack(spacing: 6) {
            ColumnArrow(isOpen: isOpen)
            Text(title).font(.system(size: 13)).foregroundStyle(ColumnColors.grey).lineLimit(1)
            Spacer(minLength: 4)
            if let count { ColumnCount(count: count) }
        }
        .padding(.horizontal, ColumnMetrics.edge)
        .frame(height: ColumnMetrics.placeHeight)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// A tag in the tree, or found by its name (with what it's in beneath it).
struct ColumnTagRow: View {
    let name: String
    var also: String?
    /// How deep in the tree; nil away from it.
    var depth: Int?
    var isOpen: Bool?
    let count: Int
    var path: [String] = []
    var isSelected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(name)
                    .font(.system(size: 14, weight: depth == 0 ? .semibold : .regular))
                    .foregroundStyle(isSelected ? ColumnColors.selectedInk : ColumnColors.ink)
                    .lineLimit(1).layoutPriority(1)
                if let also { Text("also \(also)").font(.system(size: 12.5)).foregroundStyle(ColumnColors.grey).lineLimit(1) }
                Spacer(minLength: 0)
                ColumnCount(count: count).layoutPriority(2)
            }
            if !path.isEmpty {
                Text(path.joined(separator: " › ")).font(.system(size: 12.5)).foregroundStyle(ColumnColors.grey).lineLimit(1).truncationMode(.head)
            }
        }
        .padding(.leading, depth.map(ColumnMetrics.tagName) ?? ColumnMetrics.edge)
        .padding(.trailing, ColumnMetrics.edge)
        .overlay(alignment: .leading) {
            if let isOpen, let depth { ColumnArrow(isOpen: isOpen).padding(.leading, ColumnMetrics.tagArrow(depth: depth)) }
        }
        .frame(maxHeight: .infinity)
    }
}

/// Someone, with their letter in the margin if they're the first under it.
struct ColumnPersonRow: View {
    let name: String
    var letter: String?
    var isSelected = false

    var body: some View {
        Text(name)
            .font(.system(size: 14))
            .foregroundStyle(isSelected ? ColumnColors.selectedInk : ColumnColors.ink)
            .lineLimit(1)
            .padding(.leading, ColumnMetrics.personStart)
            // Clear of the letters down the side.
            .padding(.trailing, 34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: ColumnMetrics.personHeight)
            .overlay(alignment: .leading) {
                if let letter {
                    Text(letter).font(.system(size: 14, weight: .bold)).foregroundStyle(ColumnColors.blue)
                        .padding(.leading, ColumnMetrics.edge).accessibilityHidden(true)
                }
            }
            .background { if isSelected { ColumnSelection(inWhite: ColumnLook.shared.selectsInWhite, trailing: 26) } }
            .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// A note: its title, and a quiet line under it.
struct ColumnNoteRow<Second: View>: View {
    let title: String
    let titleWidth: CGFloat
    var isUnread = false
    var isList = false
    var isInCloud = false
    var isSelected = false
    @ViewBuilder let second: Second

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Font(ColumnMetrics.titleFont))
                    .foregroundStyle(isSelected ? ColumnColors.selectedInk : ColumnColors.ink)
                    .lineLimit(ColumnMetrics.titleLines)
                    .frame(width: titleWidth, alignment: .leading)
                second
                    .font(.system(size: 12.5))
                    .foregroundStyle(isSelected ? ColumnColors.selectedGrey : ColumnColors.grey)
                    .lineLimit(1)
                    .frame(width: titleWidth, alignment: .leading)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if isInCloud { mark("icloud.and.arrow.down", "In iCloud, not yet downloaded") }
                if isList { mark("list.bullet", "A list") }
                if isUnread { Circle().fill(ColumnColors.blue).frame(width: 7, height: 7).accessibilityLabel("Unread") }
            }
            .frame(height: ColumnMetrics.titleLine)
        }
        .padding(.horizontal, ColumnMetrics.edge)
        .frame(maxHeight: .infinity)
    }

    private func mark(_ symbol: String, _ help: String) -> some View {
        Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(ColumnColors.grey).frame(width: 14).help(help)
    }
}

/// The letters down the side of People: held and drawn along, the list goes to each, shown large.
struct LetterScrubber: View {
    let letters: [String]
    /// Those somebody's name starts with; the rest are grey.
    let used: Set<String>
    @State var held: String?
    let jump: (String) -> Void

    var body: some View {
        GeometryReader { space in
            let each = min(21, space.size.height / CGFloat(max(letters.count, 1)))
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .font(.system(size: min(11, each * 0.75), weight: .semibold))
                        .foregroundStyle(letter == held ? ColumnColors.bubbleInk : used.contains(letter) ? ColumnColors.blue : ColumnColors.grey.opacity(0.6))
                        .frame(width: 16, height: each)
                        .background { if letter == held { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ColumnColors.bubble) } }
                        .overlay(alignment: .trailing) { if letter == held { bubble(letter) } }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard !letters.isEmpty else { return }
                    let letter = letters[min(max(Int(drag.location.y / each), 0), letters.count - 1)]
                    guard letter != held else { return }
                    held = letter
                    jump(letter)
                }
                .onEnded { _ in held = nil })
            .frame(maxHeight: .infinity)
        }
        .frame(width: 16)
        .accessibilityElement()
        .accessibilityLabel("Jump to a letter")
        .accessibilityValue(held ?? "")
        .accessibilityAdjustableAction { direction in
            let at = held.flatMap(letters.firstIndex) ?? -1, next = direction == .increment ? at + 1 : at - 1
            guard letters.indices.contains(next) else { return }
            held = letters[next]
            jump(letters[next])
        }
    }

    private func bubble(_ letter: String) -> some View {
        Text(letter)
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(ColumnColors.bubbleInk)
            .frame(width: 50, height: 50)
            .background(ColumnColors.bubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .fixedSize()
            .offset(x: -28)
            .allowsHitTesting(false)
    }
}

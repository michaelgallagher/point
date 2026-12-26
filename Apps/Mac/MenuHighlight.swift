import AppKit
import SwiftUI

/// The one row lit in a list to pick from, shared by the pointer and the keyboard: whichever
/// was used last has it, and Return takes what's lit. (Each kept its own, so two rows could be
/// lit, touching, with no telling which Return would take.)
struct MenuPointing {
    /// The row the pointer lit, what was lit before it, and when.
    private var pointed: Int?
    private var before: Int?
    private var since: TimeInterval = 0

    /// The pointer's on a row, having moved: what's lit now.
    mutating func enter(_ row: Int, lit: Int?, at time: TimeInterval) -> Int? {
        guard lit != row else { return lit }
        if pointed == nil || lit != pointed { before = lit }
        (pointed, since) = (row, time)
        return row
    }

    /// It's left the row: what was lit before is again, unless a key's been pressed since, which
    /// chose what's lit itself.
    mutating func leave(_ row: Int, lit: Int?, lastKey: TimeInterval) -> Int? {
        guard pointed == row else { return lit }
        pointed = nil
        return lit == row && lastKey < since ? before : lit
    }
}

@MainActor enum MenuPointer {
    /// (One for all: the pointer's in one list at a time.)
    fileprivate static var pointing = MenuPointing()

    private static func last(_ type: CGEventType) -> TimeInterval {
        ProcessInfo.processInfo.systemUptime - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
    }
    fileprivate static var lastKey: TimeInterval { last(.keyDown) }
    /// Whether it has moved since a key was pressed. Rows that come and go under it while
    /// something's typed aren't pointed at; nor does a list scroll itself to a row that is.
    static var isInUse: Bool { last(.mouseMoved) > lastKey }
}

extension View {
    /// Lights this row of a list to pick from when it's pointed at.
    func lightsWhenPointedAt(_ row: Int, _ lit: Binding<Int?>) -> some View {
        onContinuousHover { phase in
            switch phase {
            case .active:
                guard MenuPointer.isInUse, lit.wrappedValue != row else { return }
                lit.wrappedValue = MenuPointer.pointing.enter(row, lit: lit.wrappedValue, at: ProcessInfo.processInfo.systemUptime)
            case .ended:
                let now = MenuPointer.pointing.leave(row, lit: lit.wrappedValue, lastKey: MenuPointer.lastKey)
                if now != lit.wrappedValue { lit.wrappedValue = now }
            }
        }
    }

    /// For a list that has −1 for no row.
    func lightsWhenPointedAt(_ row: Int, _ lit: Binding<Int>) -> some View {
        lightsWhenPointedAt(row, Binding<Int?>(get: { lit.wrappedValue < 0 ? nil : lit.wrappedValue }, set: { lit.wrappedValue = $0 ?? -1 }))
    }
}

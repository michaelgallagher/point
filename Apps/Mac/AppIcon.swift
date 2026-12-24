import AppKit
import SwiftUI

/// The app's icon, as chosen in Settings: shown in the Dock (and the app switcher) while Point
/// runs. While it isn't running, the Dock tile plug-in shows it, if Point is kept in the Dock.
/// Finder and Launchpad always show the app's own icon: changing that would mean changing
/// the app's files, which breaks its signature.
@MainActor
enum AppIcon {
    static func applyChosen() {
        #if DEBUG
        // A debug build is a plain orange square in the Dock and the app switcher, whatever's
        // chosen, so it can't be mistaken for the release build running beside it.
        NSApplication.shared.applicationIconImage = debugIcon
        #else
        let name = AppIconOptions.chosen
        // The app's own icon is left to the system, which draws it for light and dark.
        NSApplication.shared.applicationIconImage = name == AppIconOptions.standard ? nil : NSImage(named: name)
        #endif
    }

    static func choose(_ name: String) {
        AppIconOptions.choose(name)
        applyChosen()
    }

    #if DEBUG
    /// A solid orange rounded square, the size and shape of a Mac app icon on its grid.
    private static let debugIcon = NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in
        NSColor.systemOrange.setFill()
        NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
        return true
    }
    #endif

    static func image(_ name: String) -> NSImage {
        NSImage(named: name) ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }
}

/// The icons side by side, the chosen one ringed.
struct AppIconPicker: View {
    @State private var chosen = AppIconOptions.chosen

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            ForEach(AppIconOptions.all, id: \.name) { option in
                Button {
                    AppIcon.choose(option.name)
                    chosen = option.name
                } label: {
                    VStack(spacing: 6) {
                        Image(nsImage: AppIcon.image(option.name))
                            .resizable()
                            .frame(width: 72, height: 72)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(chosen == option.name ? Color.accentColor : .clear, lineWidth: 3))
                        Text(option.title)
                            .font(.callout)
                            .foregroundStyle(chosen == option.name ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(NoFocusRing()) // The chosen icon is ringed already.
                .accessibilityAddTraits(chosen == option.name ? .isSelected : [])
            }
        }
    }
}

private struct NoFocusRing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14, *) { content.focusEffectDisabled() } else { content }
    }
}

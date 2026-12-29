#if canImport(AppKit)
import AppKit

/// The alert sound, for a command that can't do anything. Use this, not `NSSound.beep()`.
/// Only an app makes it: the tests try many such commands, and would beep over whatever else
/// the Mac is being used for.
enum Beep {
    private static let isApp = Bundle.main.bundleURL.pathExtension == "app"

    static func play() {
        if isApp { NSSound.beep() }
    }
}
#endif

import Foundation

/// The folders left out of a vault's places: where its templates and attachments go, and a folder
/// holding nothing but those (no notes or images of its own, and no other folders). As the Mac's
/// sidebar does.
public enum SpecialFolders {
    /// - Parameters:
    ///   - special: the templates folder and the attachments folder, as Obsidian's settings have
    ///     them: "" for none, `./…` for attachments kept beside each note.
    ///   - folders: every folder in the vault.
    ///   - holding: the folders with notes or images directly in them.
    public static func hidden(_ special: [String], among folders: [String], holding: Set<String>) -> Set<String> {
        let all = Set(folders), inside = Dictionary(grouping: folders) { ($0 as NSString).deletingLastPathComponent }
        var hidden = Set(special.filter { !$0.hasPrefix("./") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
            .filter(all.contains))
        // Up from each, the folders left with nothing showing once it's gone.
        for folder in hidden {
            var parent = (folder as NSString).deletingLastPathComponent
            while !parent.isEmpty, !holding.contains(parent), (inside[parent] ?? []).allSatisfy(hidden.contains) {
                hidden.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        return hidden
    }
}

import Foundation

extension Notification.Name {
    /// Asks the open note for its card's last row, to add a property: the object is the window's model.
    static let pointAddProperty = Notification.Name("PointAddProperty")
    /// Unfolds a note's properties into the card, or folds them into a line: `userInfo` has "pane".
    static let pointToggleProperties = Notification.Name("PointToggleProperties")
    /// Asks the open note to set a property: `userInfo` has "key", "values" and "isList".
    static let pointSetProperty = Notification.Name("PointSetProperty")
    /// Writes a list's properties: `noteID`, and `list`, a `ListDefinition`.
    static let pointWriteList = Notification.Name("PointWriteList")
    /// What notes embed has changed (an image loaded, a list found more notes): they restyle.
    /// Opens a list's filter window (debug): `target`, "new" or "condition:<index>".
    static let pointOpenListFilter = Notification.Name("PointOpenListFilter")
    static let pointEmbedsChanged = Notification.Name("PointEmbedsChanged")
    /// Asks a note's editor to do a Format menu command: `userInfo` has "noteID" and
    /// "action" (the command's selector, by name).
    static let pointEditorCommand = Notification.Name("PointEditorCommand")
}

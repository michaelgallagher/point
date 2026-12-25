# Plan: fixes and ideas from Unsung

*24 December 2026. Parts 1 to 5 were built the same day, as pieces 3 and 5 of [Refining Point](refining.md), where what's left to try is listed. Findings and sources are in [Unsung](unsung.md).*

## 1. Formatting a mixed selection (small; do first)
- Making a checklist keeps the ticks on lines that are already tasks. Now they're unticked.
- Bold, highlight and the other inline styles absorb the same style inside the selection. Now `**one** two` becomes `****one** two**`.
- Fix both copies of `toggleList`: `MarkdownEditing.swift` (iPhone) and `MarkdownTextView+Formatting.swift` (Mac). Inline styles are shared, in `MarkdownEditing.toggleInline`.
- Done when: every formatting command has mixed-selection tests, and one undo takes each change back.

## 2. Undo for each note on the Mac
- Give each note its own undo manager, kept while the app is open, not the window's shared one.
- Take care with: views rebuilt on each switch (undo steps must not point at a view that's gone), files changed outside Point, renames, and ⌘Z for a trashed note or closed tab.
- Done when: type, switch away and back, and ⌘Z still works; and neither side of a split affects the other.

## 3. Earlier versions on the Mac
- Reuse `NoteVersions` and match the iPhone's behaviour, including forgetting notes deleted for good.
- Also keep a version before a large replacement, and when typing after an undo discards the redo steps.

## 4. Search results open at the match
- For a match in the text, open there and flash it; for a title match, open as now. Mac and iPhone.
- Reuse `EditorSession.reveal` and `revealRange`. Opening must be no slower.

## 5. Small fixes, in one batch
- The sidebar button's tooltip follows a changed shortcut; "Show All Properties" says "Hide" when it should.
- List table tooltips only when text is cut short; animations respect Reduce Motion; no "Show all" for one more item.
- ⌘-click on a bullet is listed in the ⌘/ sheet.

## Later, each needing its own plan
- Paste that keeps links and lists; places kept after quitting; "No results" that says why; repeat the last choice; search inside images.

## For Mike to decide
- ~~Should ⌘S go on hiding the note list?~~ Yes, it stays (24 December).
- Which of the five principles in `plan/unsung.md` belong in `decisions.md`?

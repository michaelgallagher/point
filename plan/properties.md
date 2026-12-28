# Properties, redesigned (25 October 2026)

Part of [the plan](../PLAN.md).

**The Mac has moved on from the rows below:** see "The card, and the card folded" at the end.

**Why:** a property couldn't be deleted (the edit existed but nothing called it) or have its type changed, and tags behaved differently from note to note. YAML has two ways to write a list (`tags: [a, b]` on one line, or `tags:` followed by `- a` lines); Point read both but wrote only the second, and read `tags: work` as text, so typing "work, ideas" there saved one quoted string.

**Decided (Mike):** rows like Obsidian's; lists as tokens; types from Obsidian's own file; lists always written with `-` lines.

**Built:**
- **Types** come from `.obsidian/types.json`, as Obsidian keeps them, so a property has the same type in every note and in Obsidian (`PropertyTypes` in VaultKit). `tags` is always Tags and `aliases` Aliases; a key with no type is guessed from the note (a list, a date, a date and time, true or false, a number, else text). Changing a type writes the file (keeping everything else in it, including types Point doesn't know) and carries the note's value over: text split into items at commas, items joined into text, anything that doesn't fit left empty. Renaming a property takes its type to the new name.
- **Each row:** the type's icon (click it to change the type), the name (click to rename, drag to reorder), the value, edited to suit the type, and a ⋯ menu on hover (Rename, Change Type, Delete), also on right-click. Clicking a row's empty space selects it (tinted); ⌫ or ⌦ deletes it, Escape lets it go.
- **Values:** text and numbers in a field (a number that doesn't read as one goes back); a checkbox; the system's date, or date and time, picker (an empty one offers "Empty", which sets it to now); lists, tags and aliases as tokens, each with a remove button, and a field after them where Return or a comma adds an item (⌫ with the cursor at the start of the field, or in an empty one, removes the token just before it, as its remove button does, and undoes the same way; from macOS 14. It had never worked: SwiftUI's `.delete` is the backspace character, and the Mac's ⌫ key types DEL, so the handler is matched on both). Tags offer up to six matching tags from the vault while typing. Tags written on one line (`tags: work ideas`) show as separate tokens.
- **Suggestions under a value** (from macOS 14): the first is highlighted, and Tab takes it; ↓ and ↑ move the highlight along them, and Tab takes the highlighted one. Return takes it too, but only once ↑ or ↓ has moved the highlight, so Return on its own still saves what's typed. Escape puts them away until what's typed changes. The highlight goes back to the first whenever the suggestions change. Not on the iPhone: its token field sits on its own line under the tokens (there's no token "before the cursor"), it has no Tab completion to extend, and its suggestions are buttons to tap.
- **Writing:** every list Point writes uses `-` lines, whichever way the note had it.
- **Add Property:** every type, starting from the vault's type for the name typed (or tags, or date for date-like names); a new name's type is recorded for the vault.
- **Checked:** VaultKit tests for types (guessing, the vault's type winning, converting, saving without losing the rest of the file) and for rewriting lists; a picture of a note with one property of each type. Not tried by hand yet: every interaction (Point's windows couldn't be clicked while Mike's own copy was running).

# The card, and the card folded (26 December 2026)

**Why:** the quiet line under the title suited a note with a few properties. But one with many (a source) was a crowd, an empty property was hidden, and adding one took a window.

**Decided (Mike):** a card under every note's title, and the line is that card folded up. Sources and blog posts start open, and everything else folded.

**Built, on the Mac:**
- **One outline, always there (decided 27 December, Mike):** the line and the card are the same box, thin and grey with a 10-point corner, like a note's card on a tag's page. It's exactly as wide as the text, never wider. What's related (the recall line) and bookmarks are outside it. No lines between rows: beside tags, which have outlines, they'd be a grid.
- **Even inside:** a row's shading is 5 points from the box on every side, and its words 13 from the sides. Rows are 28 points and tags 20, so tags in neighbouring rows are well apart (both Mike's suggestions). Filters are 20 too (28 December), so every chip is one height.
- **Opening and folding moves:** the box grows or shrinks over 0.2 seconds with the text below in step, the arrow turns, and what's arriving fades in. Only when it's opened or folded by hand, never as notes are switched, and not with Reduce Motion on (`EditorSession.foldingProperties`, `FoldingLayout`).
- **The card (`PropertyCard`):** a name and value a row, empty ones too ("Add"): the type first, then the note's own order, then `created` and `updated`, all one size, and a row to add one. A `title` that only repeats the note's name is left out. Click a value to edit it where it is; dates, choices and tags open a pop-out that points at the middle of the value. Links open; beside them edits. After what can have more than one (tags, people, authors), a + adds another: bare, on a square shade while it's pointed at (an outline made it too prominent).
- **Tags are a warm grey, here and in the text (27 December, Mike):** blue is for links and filters in use. One colour, in `ChipLook`, on the iPhone too. (Grey looked disabled, and green is what's published.)
- **Status always has its picker**, however few statuses the vault has used, with each one's dot there and in the card.
- **The line (`PropertyChipsRow`):** the type first, then the rest, with a + after the tags. One or two empty properties are named ("+ people"), more are counted ("+ 4 empty"). A note of a type that's read, and hasn't been, says "Unread": a click marks it read. Clicking anything else unfolds that note, for now, at that row.
- **Folding:** the arrow after the title, or Show or Fold Properties (⌥⌘P), folds or unfolds every note of that type, and is remembered on that Mac for the vault. Escape or Tab to the text folds a note that was only unfolded for now.
- **Which start open (`PropertyFolding`):** a type whose first template has 8 properties or more. To say otherwise, give the kind `"properties": "open"` or `"folded"` in `.point/kinds.json`. There's no setting for it in the app. Changing how a type starts there drops what the arrow had remembered for it.
- **Adding:** type a name (this type's own come first, then the vault's) and Return goes to its value; or `published: 2019` at once. A web address alone is the note's source. Add Property anywhere (menu, palette, `/`) goes to this row, leaving the reader or Markdown if need be.
- **Keys:** Tab from the title goes in; Tab and Return go on a row, Shift-Tab back, arrows move, Return edits, Escape stops editing, then goes to the text.
- **Only the note on screen takes commands:** a note left for another can be kept in memory for a while (the one open at launch is), and heard Show or Fold Properties too, so the two undid each other. The same went for templates, inserted links and text, tags, properties, Format commands, Earlier Versions, Save Web Images and opening at a search's match: with the note open again and the old editor still holding its text, both made the change, which ended in a conflict copy (nothing lost). `EditorSession.isShowing` checks it's in a window, and `EditorSession.editing` only gives one that is, so a note that isn't on screen is changed in its file. Saving and noticing changed files still go to every editor. Checked with `-PointLeftNoteTest` (28 December).
- **Gone:** the ⋯ pop-out and the Add Property window.

**A list note (decided 27 December, Mike):** what's about the note comes first (the card, bookmarks, the recall line), then a gap, then the filters right on top of their table. The filters look as they did. Framing the list in a box, and putting the filters in its bar, were sketched and turned down.
- Lines of filters are 7 points apart, and filters on a line 6, which looks even (28 December). The same over the notes list.
- **Its headings over its rows (fixed 28 December):** a long list opened with its bar and headings drawn down over the rows, until the note was scrolled. The header starts out 2,000 points tall, and a list taller than that was centred in it for a moment, so the headings were held down from the wrong place. The header now always starts from its top, and the headings are placed again when anything above the list changes height, not only as the note scrolls (`ListStick.moved`). (Placing them again without keeping the header at the top wasn't enough: one opening in three still went wrong.)

**Unchanged:** the reader's own header, and the iPhone.

# What Point can learn from Unsung

*24 December 2026. Research and ideas, as found that day. "Fix first" and most of the small things have since been built (see [the fixes](unsung-fixes.md)); "Worth building" isn't started. Part of [the plan](../PLAN.md).*

[Unsung](https://unsung.aresluna.org/) is Marcin Wichary's blog about craft and quality in software. This comes from its feed: 679 posts, from 4 December 2025 to 23 December 2026. I read 260 in full, chosen by title and opening, and only skimmed the titles and openings of the rest. The feed has no pictures or videos, and many posts rely on them.

Each claim about Point is marked:
- **Tested:** run against `EditorKit` in a throwaway package, not in the app itself.
- **Read:** seen in the code, not run.
- **Check:** not looked into yet.

## Fix first

### 1. Undo doesn't last long enough
The blog's strongest theme. One post is about [losing six hours of work](https://unsung.aresluna.org/i-just-nuked-6-hours-of-work-by-a-single-macro-misclick) because Bear forgets undo when you switch notes. Point does the same, and on the Mac it goes further:

- **Opening a note clears undo for the whole window** (tested). `MarkdownTextView.load` calls `removeAllActions()` on the window's undo manager, which every note in the window shares. In a split, opening a note on the right loses undo for the note still showing on the left.
- **⌘Z on one side of a split undoes typing on the other** (tested), if that was the last thing typed.
- **⌘Z stops bringing back a trashed note once you open another** (read). It's registered with the same undo manager. The notice's own Undo isn't affected.
- **The iPhone clears undo on opening a note too** (read), but it has Earlier versions to fall back on. The Mac has nothing (read).

**Suggestion:**
1. Give each note its own undo manager, kept while the app is open.
2. Bring Earlier versions to the Mac. `NoteVersions` is already in VaultKit.
3. Keep a version when a lot of text is replaced or deleted at once, and when typing after an undo throws away the redo steps ([Who undoes the undoers](https://unsung.aresluna.org/who-undoes-the-undoers)).

Undo is for the last few minutes and versions are for everything older, so restoring a version should add to the history, never rewind it.

### 2. Formatting a mixed selection goes wrong
[A mixed blessing](https://unsung.aresluna.org/a-mixed-blessing) is about what a command should do when only part of the selection already has the style. Point gets two cases wrong:

- **Making a checklist unticks finished items** (tested). `- [x] done` and `- plain`, selected together, both become `- [ ]`. That loses information. The cause is `toggleList`, in both `MarkdownTextView+Formatting.swift` and `MarkdownEditing.swift`, so the iPhone has it too.
- **Bold over partly bold text nests the markers** (tested). `**one** two` becomes `****one** two**`, and highlight does the same with `==`. That breaks principle 3: one bold run, no stray markers.

**Suggestion:** a line that's already a task keeps its tick; a style absorbs any of the same style inside the selection. Add tests for mixed selections to every formatting command.

### 3. A search result opens at the top of the note
[System Settings and its last mile](https://unsung.aresluna.org/system-settings-and-its-last-mile-problem): finding something should take you to it. Search shows the matching words, but choosing the result opens the note without going to them, on the Mac and iPhone (read). Links and backlinks already do this, through `EditorSession.reveal` and `revealRange`.

**Suggestion:** when the match was in the text, open there and flash it briefly. When it was in the title, open as now. ⌘G could then carry on to the next match.

## Worth building

### 4. Paste and copy that keep meaning
[Paste And Match Style is not the answer](https://unsung.aresluna.org/paste-and-match-style-is-not-the-answer): keep links, lists, emphasis and headings, and drop fonts and colours. Point pastes plain text only, so a paragraph from a web page loses its links (read). Copying offers only the Markdown source (tested), so bold text pasted into Mail arrives with its asterisks.

**Suggestion:** turn pasted HTML into clean Markdown, and offer rich text beside the Markdown when copying. Keep a way to paste as plain text. The clipper already makes Markdown from web pages, but in a web view, which may be too slow for a paste.

A smaller companion: text from a terminal or coding agent arrives [broken into short lines](https://unsung.aresluna.org/when-you-prefer-72-to-infinity). Join Lines exists; it could be offered just after such a paste.

### 5. Find words inside images
[Bear's text recognition](https://unsung.aresluna.org/bears-seamless-ocr-integration) makes screenshots searchable with nothing to set up. Point has none (read). Apple's Vision does it on the device. It would run in the background, be kept in the index and never be written to the vault.

### 6. Come back exactly where you were
[The vision of persistence](https://unsung.aresluna.org/the-vision-of-persistence): a notebook left open stays open at that page, and people rarely report it when software doesn't. The Mac keeps each tab's place in memory only, so quitting loses it, except in the reader (read). **Suggestion:** save the scroll position and cursor with the tabs. On the iPhone, check what happens after iOS has closed the app.

### 7. "No results" should say why
[No results doesn't mean no results](https://unsung.aresluna.org/no-results-doesnt-mean-no-results-pt-1). The iPhone's empty search shows the system's standard message (read). It could mean nothing matches, notes are still downloading from iCloud, or the index isn't finished. **Suggestion:** say which, and offer "New note “…”" with what was typed, as the Mac's palette does.

The same idea covers a quiet [peace-of-mind](https://unsung.aresluna.org/limitations-of-magic) line in Settings: notes indexed, notes waiting for iCloud, last change seen.

### 8. Repeat the last choice
Wichary thinks ["recent"](https://unsung.aresluna.org/recency-bias-non-derogatory) is undervalued, and that it belongs [beside the normal options](https://unsung.aresluna.org/making-repetitive-things-less-tedious), not in a submenu. After moving a note to a folder, offer "Move to [that folder]" as one command, and likewise for the last tag or template. It suits clearing out an inbox, and "little filing".

### 9. Teach the hidden gestures
[If a feature falls in a forest](https://unsung.aresluna.org/if-a-feature-falls-in-a-forest): a helpful thing nobody knows about feels worse than not having it. The ⌘/ sheet already lists most of Point's, but not ⌘-clicking a bullet or checkbox for its colours (read). **Suggestion:** add that, and also name each gesture where the slower way is, such as the context menu and the palette's rows.

## Small things
- **⌘S hides the note list.** People press ⌘S [out of habit, as a pause](https://unsung.aresluna.org/deterministic-vs-idempotent), and shortcuts pressed without looking [should be safe to repeat](https://unsung.aresluna.org/fingers-dont-look-around). [Arc uses it for the sidebar too](https://unsung.aresluna.org/arcs-good-keyboard-shortcuts), so this is a judgement: keep it if you've never hit it by accident.
- **The sidebar button's tooltip always says ⌘S** (read), even after the shortcut is changed.
- **"Show All Properties" is a toggle that never says "Hide"** (read), though its neighbours do. See [present or future](https://unsung.aresluna.org/the-adjective-of-the-present-or-the-verb-of-the-future).
- **List table tooltips repeat text you can already read** (read). Show them [only when the text is cut short](https://unsung.aresluna.org/finders-elite-eliding).
- **Reduce Motion is checked in one place** (read): `NoteEditor`. The other animations don't ask.
- **"Show all" for one more item** takes [as much room as the item](https://unsung.aresluna.org/less-doesnt-need-more). On the iPhone, a list of 11 in a note shows 10 and "Show all 11" (read).
- **Things moving under the pointer:** controls that appear on hover [mustn't shift what you're about to click](https://unsung.aresluna.org/accidental-ui-calming). Check filter chips and tabs.

## Principles to consider
For `decisions.md`, in the words Point would use:

1. **Nothing you wrote is ever out of reach.** Undo, then versions, then the trash. Losing text is the worst bug there is.
2. **Fingers can trust it.** The same keys do the same thing every time; nothing moves, steals focus or waits for an animation.
3. **Reliable before fast.** Speed is already a principle, but [reliability is harder and matters more](https://unsung.aresluna.org/not-slow-and-not-steady).
4. **The page is yours.** The app doesn't talk in the space where you write: no jokes, tips or suggested text. Even [ignored suggestions shift what people think](https://unsung.aresluna.org/their-attitudes-about-the-issues-still-shifted), which bears on any later AI feature.
5. **At most one unfamiliar idea at a time** ([Max one weird thing](https://unsung.aresluna.org/max-one-weird-thing)). Tags, types, lists, saved filters and places are a lot of nouns. Turning topics into tags is a step the right way.

## Ways of working
- **Sanding** ([Repeat until smooth](https://unsung.aresluna.org/repeat-until-smooth)): do one thing twenty times in a row and fix what grates.
- **Think of the slow way, the fast way, then [a third](https://unsung.aresluna.org/slow-fast-third-thing).**
- **Test with** [scroll bars always showing](https://unsung.aresluna.org/testing-tip-always-show-scrollbars), [key repeat at its fastest](https://unsung.aresluna.org/testing-tip-make-your-keyboard-fast) and [the screen zoomed](https://unsung.aresluna.org/testing-tip-enable-the-zoom-peek-gesture).
- **Latency targets:** he uses [10ms for touch, 30 for the mouse, 50 for typing](https://unsung.aresluna.org/if-you-use-your-computer-to-do-important-work-you-deserve-fast-software). [Tabs kept alive](tabs-kept-alive.md) measured 65–370ms for a tab switch.
- **A switch for comparing designs** ([Linear's toolbar](https://unsung.aresluna.org/linears-clever-internal-redesign-ui)): flip old and new in place, instantly. It would suit the unmerged design experiments better than separate branches.

## Case studies worth reading in full
- [Photoshop's dialogs](https://unsung.aresluna.org/photoshops-challenges-with-focus-pt-2): what's lost when standard controls are rebuilt. Relevant to Point's own tabs, tables and property fields.
- [Safari's tab bar](https://unsung.aresluna.org/safari-and-system-design-pt-1): one exception teaches people not to trust a gesture anywhere.
- [ForkLift's sync window](https://unsung.aresluna.org/accidental-ui-calming): polish that slowed down the people who used it most.
- [Edit history for one cell](https://unsung.aresluna.org/tactical-version-history): version history made small. A model for versions of a paragraph.
- [I trust in TextEdit](https://unsung.aresluna.org/i-trust-in-textedit): why people stay with a plain, steady app.

## What Point already does well
- ⌥⌘1–9 for tabs, with ⌘1–6 left for headings.
- Every menu shortcut can be changed.
- Search learns, but never puts a weak match above a clearly better one, and ties keep their order.
- ⌘⌫ still deletes to the start of the line in a note.
- Closing a tab by mistake is a ⌘Z away.
- The palette offers to make the note it couldn't find.

## Not for Point
- **Undo for selections**, as in Figma: a text selection is quick to make again.
- **An Essentials tab for shortcuts:** the palette and the ⌘/ sheet cover it.
- **Tab to fix spelling:** appealing, but Tab already moves between table cells, and one key with several jobs is harder to trust.

## Suggested order
1. The two formatting bugs: small, and one loses ticks.
2. Undo for each note, then Earlier versions on the Mac.
3. Search results that open at the match.
4. The small things, in one batch.
5. Paste that keeps links and lists.
6. Then choose between images, places and repeats.

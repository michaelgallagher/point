# Refining Point

*24 December 2026. Agreed as the next stretch of work, to go through a piece at a time. Piece 1 is built, not yet tried by hand. Part of [the plan](../PLAN.md).*

Brings together Mike's notes of 24 December on tags, properties and the sidebar; [the fixes from Unsung](unsung-fixes.md); and what was left over from [folders and filters](folders-and-filters.md).

## Order

| | Piece | Branch | Why here |
|---|---|---|---|
| 1 | Finish tags | `folders-and-filters` | Better to change over to something that feels finished |
| 2 | Change over the real vault, then merge | `folders-and-filters`, into `main` | Everything after starts from what's in daily use |
| 3 | Nothing you wrote is lost | `nothing-lost` | The only bugs here that lose work |
| 4 | One column | `one-column` | **Shelved 24 December.** An experiment, not to be merged |
| 5 | Search that lands, and small fixes | `small-fixes` | Independent, and quick to judge |
| 6 | Tags on the iPhone | `iphone-tags` | After the Mac's design has settled |

**Sketches for piece 4 can start while piece 3 is being built.** They don't touch the same code.

## Branches

- **`folders-and-filters` is long:** 64 commits ahead of `main`, which has nothing it lacks, so it merges cleanly. Finish piece 1 on it, change over, use it for two or three days, then merge.
- **After that, one short branch for each piece,** from `main`, merged as soon as Mike has judged it right. No more long branches with several ideas in them.
- **Compare designs with a switch, not a branch.** The sidebar's candidates go behind a setting in the Debug menu, so they can be flipped in place on real notes. The losers are deleted before merging.
- **Old branches:** `collections`, `inline-lists`, `list-settings`, `header-one-row` and `clipper` have nothing that isn't here already, so they can be deleted once this is merged. Ask first.

## 1. Finish tags

Built 24 December; ticked here once Mike has tried each by hand.

**The list**
- [ ] The arrow is to the left of the name, as in the sidebar and in notes.
- [ ] Every level steps in below its parent, including the first. The top level stays bold.
- [ ] Counts always show, in quiet grey.
- [ ] Dragging: onto a tag puts it in that one; between two, in whatever they're in; at the top level or below the last, at the top level (the whole list lights up). "Not placed yet" can be dragged from. A folded tag opens when held over. The order stays alphabetical.
- [ ] Unfold all and Fold all: one button in the list's bar, in one column or two. With anything open, it folds.
- [ ] A tag found by another name says which, such as "also Lettings".

**A tag's page**
- [ ] With no description, a faint "Add a description" shows under the title when the header is pointed at.

**A note's properties**
- [ ] The full list and its Done button are gone (agreed 24 December, to bring back if it's missed). "…" opens a small pop-out with what the line leaves out (type, created, other names); click one to edit it, click away to close. ⌥⌘P does the same. Changing a property's type is in its right-click menu. Renaming and reordering are done in Markdown mode.
- [ ] Markdown mode: less space above the properties.
- [ ] **Headings without their date,** a setting under Notes, off by default (agreed 24 December, as a trial). When a name starts with its date and the line below shows the same date, the heading leaves it out. The name, tabs and lists don't change, and clicking the heading to rename shows the whole name. If Mike doesn't like it, take out `leavesDateOutOfHeadings`, its switch and `dayBelow`.

**Done when:** each has been tried by hand on the test copy, light and dark, in a narrow window.

## 2. Change over

- [x] Write the step that puts the rehearsed result in the vault, and try it on a copy.
- [x] Rehearse on that day's vault; Mike approves; snapshot; change; check. (One command, for Mike to run.)
- [x] New Mac and iPhone builds the same day, as Point now reads `tags` only. (Done 24 December, and both installed.)
- [ ] Upload the three updated Claude skills. (The clipper needs no change: it never wrote topics.)
- [ ] After two or three days of use, merge into `main`.

The exact changes and steps are kept privately, with the scripts.

## 3. Nothing you wrote is lost

From [Unsung fixes](unsung-fixes.md), parts 1 to 3, in that order:
- [x] Making a checklist keeps ticks; bold and the other styles don't nest their markers. Mac and iPhone.
- [x] Undo for each note, kept while the app is open, and separate for each side of a split.
- [x] Earlier versions on the Mac, as the iPhone has. In File and the "…" menu. One is also kept before a lot of text is replaced, and when typing after an undo ends the chance to redo a lot.
- [ ] Mike tries all three by hand.

**Done when:** the tests in that plan pass, and typing, switching away and back, then ⌘Z works.

## 4. One column (shelved)

**An experiment, shelved by Mike on 24 December 2026.** Folders and notes want to be radically different widths: a list of folders is happy narrow, a list of notes' titles isn't. One column has to be one width, so it's wrong for one or the other, and that breaks the idea.

Don't merge this branch. What follows is how it stood.

**Why now.** Folders are few and hardly overlap, so notes are rarely dragged between them, which was the main reason to see two columns at once.

**What's wrong with today's:** grey background, black and grey text, and little else. The headings, filters, dividers and lists each start at a different left edge, and almost everything is the same size.

**To sketch first,** at real size with invented notes, in three versions:
- **Plain:** the page's own white, larger type, and the folder's name as a proper title. Colour only from icons and what's selected.
- **Tinted:** a soft tone of its own rather than the system grey.
- **Cards:** each note a card with its title and a line of its text.

**Each version shows:** the top level, a work folder, Tags, People, Sources, search, and going in and back out. At 240 and 320 points wide, light and dark.

**Decided 24 December:** Tinted, but much paler than sketched. People is everyone named, authors included, so "what have I read by…" is one jump. Two columns stay as an option; their left column takes these colours later.

**Then:**
- [x] Built behind the Debug switch (Debug › One Column…), with the tint's strength and colour to set by eye. Not yet tried in a window.
- [x] **People, A to Z,** with a letter scrubber. What's plainly no one's name (an organisation, a website) comes after Z under its own heading, not hidden: it can only be guessed.
- [ ] Mike tries it, and picks the tint and how a selected row looks.
- [ ] In the everyday app: a setting, or simply what one column looks like.
- [ ] Later: the two-column view's left column in the same colours.

**Done when:** it's Mike's everyday sidebar for a week without going back.

## 5. Search that lands, and small fixes

- [ ] A search result opens at the match. Mac and iPhone.
- [ ] The small fixes in [Unsung fixes](unsung-fixes.md), part 5. ("Show All Properties" is gone already.)
- [ ] Accessibility below a note's text, which VoiceOver can't reach.

## 6. Tags on the iPhone

- [ ] The list of tags and a tag's page. It has neither yet; recall and related notes already use tags.
- [ ] The new header, if it suits the phone.

## Later, each needing its own plan
- [Designed views](designed-views.md): meetings by date, sources, blog by stage.
- The Settings panel, and Spaces.
- "Reference" as a type, and the names that are really types.
- From Unsung: paste that keeps links, places kept after quitting, "No results" that says why, repeating the last choice, words in images.
- Removing the code kept for systems before macOS 26.

## For Mike to decide
1. Should ⌘S go on hiding the sidebar? *(Before piece 5.)*
2. Which of the five principles in [Unsung](unsung.md) belong in [decisions](decisions.md)?

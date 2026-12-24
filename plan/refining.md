# Refining Point

*24 December 2026. Agreed as the next stretch of work, to go through a piece at a time. Nothing here is started. Part of [the plan](../PLAN.md).*

Brings together Mike's notes of 24 December on tags, properties and the sidebar; [the fixes from Unsung](unsung-fixes.md); and what was left over from [folders and filters](folders-and-filters.md).

## Order

| | Piece | Branch | Why here |
|---|---|---|---|
| 1 | Finish tags | `folders-and-filters` | Better to change over to something that feels finished |
| 2 | Change over the real vault, then merge | `folders-and-filters`, into `main` | Everything after starts from what's in daily use |
| 3 | Nothing you wrote is lost | `nothing-lost` | The only bugs here that lose work |
| 4 | One column | `one-column` | The biggest change to how Point feels; needs sketches first |
| 5 | Search that lands, and small fixes | `small-fixes` | Independent, and quick to judge |
| 6 | Tags on the iPhone | `iphone-tags` | After the Mac's design has settled |

**Sketches for piece 4 can start while piece 3 is being built.** They don't touch the same code.

## Branches

- **`folders-and-filters` is long:** 64 commits ahead of `main`, which has nothing it lacks, so it merges cleanly. Finish piece 1 on it, change over, use it for two or three days, then merge.
- **After that, one short branch for each piece,** from `main`, merged as soon as Mike has judged it right. No more long branches with several ideas in them.
- **Compare designs with a switch, not a branch.** The sidebar's candidates go behind a setting in the Debug menu, so they can be flipped in place on real notes. The losers are deleted before merging.
- **Old branches:** `collections`, `inline-lists`, `list-settings`, `header-one-row` and `clipper` have nothing that isn't here already, so they can be deleted once this is merged. Ask first.

## 1. Finish tags

**The list**
- [ ] The arrow goes to the left of the name, as in the sidebar and in notes. (It was on the right so that names lined up without indenting. With indenting, there's no reason for it.)
- [ ] Every level steps in below its parent, including the first. The top level stays bold.
- [ ] Counts always show, in quiet grey.
- [ ] Dragging: a tag can already be dropped on another to nest it, but it hasn't been tried by hand. Add dropping at the top level, dropping from "Not placed yet", folded tags opening when held over, and a clear mark of where it will land. The order stays alphabetical.
- [ ] Unfold all and Fold all: one button in the list's bar. (⌥-click on an arrow already unfolds everything inside.)
- [ ] A tag found by another name says which, such as "also Lettings".

**A tag's page**
- [ ] Descriptions are still there, under the title, but adding one is hidden in the "…" menu. Show a faint "Add a description" when the header is pointed at.

**A note's properties**
- [ ] **Take out the full list and its Done button.** *Proposed; needs Mike's yes.* The line and tags can already be edited, added to and cleared where they are. "…" would open a small pop-out with what the line leaves out (type, created, other names), closed by clicking away. Renaming and reordering properties would be done in Markdown mode.
- [ ] Markdown mode: close the gap above the properties, about 60 points left for things that mode doesn't show.

**Done when:** each has been tried by hand on the test copy, light and dark, in a narrow window.

## 2. Change over

- [ ] Write the step that puts the rehearsed result in the vault, and try it on a copy.
- [ ] Rehearse on that day's vault; Mike approves; snapshot; change; check.
- [ ] New Mac and iPhone builds the same day, as Point now reads `tags` only.
- [ ] Update the three Claude skills, and check what the clipper writes.
- [ ] After two or three days of use, merge into `main`.

The exact changes and steps are kept privately, with the scripts.

## 3. Nothing you wrote is lost

From [Unsung fixes](unsung-fixes.md), parts 1 to 3, in that order:
- [ ] Making a checklist keeps ticks; bold and the other styles don't nest their markers. Mac and iPhone.
- [ ] Undo for each note, kept while the app is open, and separate for each side of a split.
- [ ] Earlier versions on the Mac, as the iPhone has.

**Done when:** the tests in that plan pass, and typing, switching away and back, then ⌘Z works.

## 4. One column

**Why now.** Folders are few and hardly overlap, so notes are rarely dragged between them, which was the main reason to see two columns at once.

**What's wrong with today's:** grey background, black and grey text, and little else. The headings, filters, dividers and lists each start at a different left edge, and almost everything is the same size.

**To sketch first,** at real size with invented notes, in three versions:
- **Plain:** the page's own white, larger type, and the folder's name as a proper title. Colour only from icons and what's selected.
- **Tinted:** a soft tone of its own rather than the system grey.
- **Cards:** each note a card with its title and a line of its text.

**Each version shows:** the top level, a work folder, Tags, People, Sources, search, and going in and back out. At 240 and 320 points wide, light and dark.

**Then:**
- [ ] Mike picks, and the choice is built behind the Debug switch.
- [ ] **People, A to Z,** with a letter scrubber, built for this column. Agreed 24 December.
- [ ] Decide who belongs in People. Everyone who's ever been an author is in it now, including organisations and a few names that aren't names. Suggested: people with a note or who are in `people` first, and authors only when asked for.
- [ ] Decide whether two columns stay as an option.

**Done when:** it's Mike's everyday sidebar for a week without going back.

## 5. Search that lands, and small fixes

- [ ] A search result opens at the match. Mac and iPhone.
- [ ] The small fixes in [Unsung fixes](unsung-fixes.md), part 5. ("Show All Properties" goes if piece 1 removes the list.)
- [ ] Headings that repeat the date: see below.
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
1. Can the full properties list go, with a small pop-out for what's left over? *(Before piece 1.)*
2. When a meeting's heading starts with its date, and the line below says the date too, should the heading leave it out? *(Before piece 5.)*
3. Should ⌘S go on hiding the sidebar? *(Before piece 5.)*
4. Which of the five principles in [Unsung](unsung.md) belong in [decisions](decisions.md)?

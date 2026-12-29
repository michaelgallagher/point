# Refining Point

*24 December 2026. Agreed as the next stretch of work, to go through a piece at a time. Updated 25 December: pieces 1 to 3, 6 and most of 5 are built, for Mike to try; piece 4 is shelved. Updated 29 December: what's next, and in what order, is in the plan. Part of [the plan](../PLAN.md).*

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
| 7 | Ticking nested tags in a filter | | Small, and changes what filters do. Next, now people are worked out once (under piece 4) |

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
- [x] Markdown mode: less space above the properties.
- [ ] **Headings without their date,** a setting under Notes, off by default (agreed 24 December, as a trial). When a name starts with its date and the line below shows the same date, the heading leaves it out. The name, tabs and lists don't change, and clicking the heading to rename shows the whole name. If Mike doesn't like it, take out `leavesDateOutOfHeadings`, its switch and `dayBelow`.

**Done when:** each has been tried by hand on the test copy, light and dark, in a narrow window.

### Polish, 24 and 25 December

From Mike using it. Built; ticked once he's seen each in his own app.
- [x] A × on a tag in the header.
- [ ] A tag icon, not a hash, on pills and tag pages; a tag page's description that doesn't move when clicked into; evener spacing in the header.
- [ ] Add property suggests names, then values, and won't replace a value the note has.
- [ ] One × for every pill, on hover: people and lists as well as tags.
- [ ] No focus rings in the header's pop-outs, the date's included.
- [ ] The palette centred on the window, or on its own side of a split.

**To decide:** a tag icon in place of the hash on a tag page's tab too. **To look into:** a faint smudge under the tab bar, above the folder's name.

## 2. Change over

- [x] Write the step that puts the rehearsed result in the vault, and try it on a copy.
- [x] Rehearse on that day's vault; Mike approves; snapshot; change; check. (One command, for Mike to run.)
- [x] New Mac and iPhone builds the same day, as Point now reads `tags` only. (Done 24 December, and both installed.)
- [x] Upload the three updated Claude skills. (Done 25 December. The clipper needs no change: it never wrote topics.)
- [x] Merge into `main`. (Done 24 December, with pieces 1 to 3 and most of 5.)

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

The branch `one-column` keeps what was built, unmerged: a pale tint, one left edge, larger titles, and People from A to Z with letters down the side. The one-column sidebar stayed as it was, for narrow windows, until 29 December.

**Removed, 29 December** (Mike): the one-column layout, its setting and its commands. The sidebar is two columns at every width, and hides once the window's too narrow for it and 420 points of note (or under 800). To look into it again, start afresh rather than from the old code.

**Worth keeping in mind for two columns:** the tint and the coloured icons, and People as everyone named, authors included, to answer "what have I read by…". The tint isn't planned.

**People, brought to the ordinary sidebar** (built 28 December, for Mike to try):
- [ ] Sorted by how many notes name each, most first; or by name. From the list's sort button, or View › Sort People By.
- [ ] By name, letters down the side to press or draw along, as on the branch.
- [ ] Or by surname, in heavier type, with names written as they are. Read by the system's name parser, with its known slips caught; "de la Cruz" is under D. If some need putting right by hand, a `surname` property could do it: not built.
- [ ] By name or surname, people are under their letters, and the letter stays at the top as the list scrolls, as months do.
- [ ] What's plainly no one's name (organisations, websites) is in its own section after the people, which folds.
- [ ] Filtered, the count is of people ("3 of 40 people"), not notes.

**People, worked out once** (built 29 December, for Mike to try). `VaultPeople` (IndexKit) says who the people are and which notes are with or by each; `PeopleIndex` puts them in order. Both apps read those, for the list, someone's page, links to them, and who's suggested. Before, the Mac had its own rules in three places and the iPhone in two.
- [x] The two sets of rules compared on a copy of the real vault's index: the same names on both. The Mac counted a template as a meeting, and now doesn't.
- [ ] On the Mac, someone's page has the notes that name them by another of their names (`aliases`), as the iPhone's does.
- [ ] The iPhone sorts People by name, surname or most mentioned, from the button at the top right, with "Organisations and others" in its own section, which folds.
- [ ] Suggestions while typing are the same people as the list: `@` in a note's text, and `people`, `author` and `authors` in its properties. Those named most in that property come first; organisations are only offered as authors. `@` used to offer only people with a note of their own.
- [ ] A person's tab, open from last time, shows their note if one's been made since on another device. It showed an empty page; what was typed there never replaced the note, and was kept as a draft.
- [x] No slower: on a large vault and one ten times its size, the work after a save takes as long as before, off the main thread.

Properties of the person type with other names (`attendees`) are suggested for, but don't count towards who's on the list.

## 5. Search that lands, and small fixes

- [x] A search result opens at the match, marked for a moment. Mac (the palette, and "In text" in the sidebar) and iPhone. A note found by its title opens as before. The cursor goes just before the match, not selecting it, so typing can't replace it.
- [x] The small fixes in [Unsung fixes](unsung-fixes.md), part 5: the sidebar button's tooltip follows a changed shortcut; list tables show a tooltip only when text is cut short; animations respect Reduce Motion; no "Show all" for one more; ⌘-click on a bullet is in the ⌘/ sheet.
- [x] Search tried by Mike, 24 December.
- [x] Inbox and All notes can have another icon, as folders can.
- [ ] Accessibility below a note's text, which VoiceOver can't reach.

## 6. Tags on the iPhone

Built 25 December; ticked once Mike has tried it on his phone.
- [ ] The list of tags, as they're arranged, each opening out to those nested in it, with "Not placed yet" below.
- [ ] A tag's page: what it's in and about, the note with its name, nested tags (five, then Show all), the notes about it, and those that only mention it.
- [ ] Adding a tag finds it by its other names too.
- Tags are arranged and described on the Mac only, for now. What's on a tag's page is worked out by the same code on both (`TagNotes`).
- [ ] The new header, if it suits the phone.

## 7. Ticking nested tags in a filter

Found by Mike, 26 December: with a tag ticked, it's hard to tell what ticking one inside it does. The rule below is agreed (Mike, 26 December), to build on its own. (It was waiting for [lightness](lightness.md), which is in `main` now.)

**Now:** a ticked tag brings in everything under it, and those get a pale tick. Ticking one of them too adds "or this", which changes nothing, as it was in already: the filter says "design or type-design", with the same notes. Matching "all", the same click narrows to that one.

**Ticking inside a ticked tag narrows to it.**
- [ ] The tag inside takes the place of the one above, which shows a dash: some of it. The filter says just "type-design".
- [ ] Ticking another beside it adds that one.
- [ ] Clicking the dash goes back to the whole tag, and unticks those inside.
- [ ] No pale ticks: they look like ticks to take off.
- [ ] A tag and one inside it are never both ticked, so it's the same for "any" and "all".

## Later, each needing its own plan
- [Designed views](designed-views.md): meetings by date, sources, blog by stage.
- The Settings panel, and Spaces.
- "Reference" as a type, and the names that are really types.
- From Unsung: paste that keeps links, places kept after quitting, "No results" that says why, repeating the last choice, words in images.
- Removing the code kept for systems before macOS 26.

## For Mike to decide
1. ~~Should ⌘S go on hiding the sidebar?~~ Yes, it stays (24 December).
2. Which of the five principles in [Unsung](unsung.md) belong in [decisions](decisions.md)?

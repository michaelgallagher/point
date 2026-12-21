# Collections and the margin: a new shape for the Mac app

*21 December 2026. Agreed in outline with Mike; nothing built. Mockups of each screen were made alongside, kept outside the repo.*

Part of [the plan](../PLAN.md).

## Why

Point works, but doesn't feel done. Two reasons:

- **The shape is Obsidian's, rebuilt natively.** A folder sidebar, a note, tabs and a palette. Most design work since October has gone into the chrome inside that shape (about 50 branches on headers, tabs, glass and bars), not into the shape itself. The details are polished; the whole isn't distinctive.
- **The things only Point can do have no face.** Kinds, recall, links grouped by relation and list notes with a real query language are tucked into a line under the properties, a panel sliding up from the bottom, or a special kind of note.

And finding things has too many overlapping routes: folders, tags, types, pins, list notes and browsing in the palette. None is primary, so none feels right. Single-column layouts and leaning on the palette alone were tried and didn't work well enough. Two columns of folders and notes still beat anything automated.

**What folders get right** is that they don't move. Automated views reorder themselves, so you can't find things by where they are. That's also what made Arc good: things stay where you put them. **What folders get wrong** is that a note lives in exactly one.

**What Rex shows** (a Mac terminal app that feels very Mac-like while departing from standard layout): being "Mac-assed" lives in the small vocabulary (keys, text, selection, menus, popovers, the system font and colours), not in the stock window layout. Rex has no toolbar, puts its tabs in the title bar, sits each pane in an inset card with its own controls, and has workspaces in a "Filter or create…" popover. It still feels entirely native.

## The idea

Two big ideas. Everything else stays a normal Mac app.

1. **Collections, not folders,** as the places you go.
2. **Each note with a margin** that shows what Point knows about the note.

The mockups drew notes as white cards on a grey window, after Rex. That look isn't part of the idea: it may be too trendy, and the note could just as well sit flat in the window as it does now. What matters is the note, its margin, and how they fold at narrow widths. The look is decided later (step 6).

## 1. Collections

- **A collection is a place you made.** It can be a saved query (`topics` is Housing), notes added by hand, or both. A note can be in several.
- **They don't move.** The collections column is in the order you set, and never reorders itself. Inside a collection, notes sort by the date that matters for its kind (created for most, `date` for meetings, `finished` for reading), never by last edited, so editing a note doesn't reshuffle the list. Notes can be pinned to the top.
- **Stored as list notes,** which already have the query engine (`ListDefinition`, `NoteQuery`), so everything stays plain files.
- **Adding a note to a collection writes the property that puts it there.** Add a note to Housing, and Point writes `topics: Housing`; take it out, and Point removes it. You place notes, as you would drag a file into a folder, and the right property follows. Where a collection is hand-picked, membership is the list note's own list of links.
- **Which collections a note is in** shows in the palette's Add This Note to Collection… submenu, with a tick and the reason for each ("by topic", "by type").
- **Now:** a small shelf above the collections for the handful of notes in use this week (today that's the vault's top level). Hand-ordered, stored as a plain note listing links, so reordering doesn't touch the notes. A gentle check at the start of a week could ask whether anything that's sat there a while is still active.
- **Inbox:** new notes not yet in any collection, and notes missing what their kind needs (a meeting with no people). It's triage, done occasionally, not on every note as it's written.
- **Spaces** (Work, Personal), in a popover at the top left, as Rex has, each with its own collections and Now.
- **Folders become storage,** not navigation. To migrate without losing anything, each folder starts as a collection whose query is "in folder X", and moves to topics or kinds in its own time.
- **Templates and attachments** aren't in any collection, so they never show while browsing. They're reached from the palette and Settings.

**First, a trial with no new interface:** define 8 to 12 collections as list notes on the real vault and use them in today's two-column layout for a week. That tests whether finding things without folders works before anything is built.

## Metadata: Point does the legwork

Collections only work if the frontmatter is right, and filling it in by hand takes time. So Point fills it, in two tiers that never mix:

- **Rule-based, written automatically.** These must be correct every time, so each is a fixed rule with tests:
  - `type` from the template or the collection a note was made in
  - `date` from when the note was made, for dated kinds
  - `people` from links to Person notes in the text
  - `topics` from adding the note to a collection
  - dates stamped when status changes (below)
- **Inferred, from the text or by AI.** Only ever suggestions, drawn differently, accepted with one click. Never written on their own.

**Before the rules are turned on,** run them over a copy of the vault as a dry run that reports every change they would make, as the [live vault safety](live-vault-safety.md) tests did. `scripts/vault-snapshot.sh changes` checks what was actually written afterwards.

**Each kind says which fields it has** (in `.point/kinds.json`): a meeting has people and a date, a post has topics and a status, a person has neither. Fewer fields, each with a job.

**Topics are a controlled vocabulary.** They're Topic notes, so "Housing" and "housing" can't both exist, and renaming one renames it everywhere.

**`created` and `updated` stop being properties.** The file already knows them.

### Dates that mean something

Some dates record an event, not when a note was made: when an article was saved, when a book was finished. Each kind says which dates it has and what sets them, so a change of status stamps its date:

- **Media:** `saved` when the note is made, whether by the clipper or by hand (as with notes on a book being read); `started` when status becomes Reading; `finished` when it becomes Finished (or Abandoned). A Mark as Finished command sets both.
- A stamped date can be changed by hand afterwards, to record that a book was finished last week.
- Each collection sorts by the date its kind cares about, and its rows show that date ("Article · finished 2 Dec").

### Properties as chips

- **Read as one line of chips** under the title (Meeting · 18 December · Sam Lee · Housing). The kind sets their order. People are tinted, a status has a colour (Draft in orange), the rest are grey.
- **Click a chip to edit it** in a small popover: a date picker, the people field with its suggestions.
- **A field the kind expects but the note lacks** shows as a dashed placeholder ("+ people"). That's the gentle prompt.
- **An inferred value** shows dashed, with the AI mark, and one click accepts it.
- **"+"** adds a property; **Show All Properties** (a menu command, with keys) opens today's full table.
- **Tab** from the end of the title moves into the chips.
- "Bookmarked" and the links count move to the margin.

### File names

A name like `2026-11-22-2026-11-22-a-over-b.md` happens when the date is added to a name that already starts with one. Simpler:

- Name the file from the title alone.
- Add the date only for dated kinds (meetings, weekly notes), where it helps sorting outside Point.
- Never add a date that's already there.
- Add `-2` when two names clash.

This revises [Titles and file names](structure.md#titles-and-file-names), which put the date in every name.

### Icons

A note's icon comes from its kind, not its collection, since a note can be in several. `kinds.json` already gives each kind a symbol. Media can use its `format` (book, article, video). A note with no type gets the plain document icon. Collections have icons of their own, picked by hand, with a default from their query.

## 2. Notes with a margin

- **Each open note has a small header of its own:** its icon and title, then split, open in its own window and close, dim until needed. Whether the note sits flat in the window or on an inset card is a matter of look, left open; the mockups show cards, but that's one option, not the plan.
- **A split** is two notes side by side. The notes column steps aside to make room, and the two notes share one pill in the title bar.
- **The title bar** holds the space switcher, the open notes as pills, and the palette. No toolbar, no tab strip of its own.

### The margin

Beside the text, the margin answers a few questions about this kind of note, at most three or four items each. It's grouped by question, not by how a link was made: today's links list (By, About, With, Mentioned) lists everything and answers nothing in particular.

| Kind | Questions |
|---|---|
| Meeting | What did we agree last time? What's still open? When did we last meet? |
| Post | What are my sources? What have I already published on this? Which unused ideas fit? |
| Person | When did we last meet? What's open? What did they write? |
| Project or topic | What's new in it? What's open? |

**How "Last time" works now** ([Recall](recall.md), `Recall` in IndexKit): notes of the same type, sharing any person, dated earlier, newest first, each shown by its first line. The newest is "last time". Its first line is rarely the useful part.

**Making it useful:**

1. **The useful part of last time,** found by rules: unchecked `- [ ]` items; sections headed Next time, Actions or For next time; lines with "agreed" or "decided".
2. **Still open:** unchecked items from every earlier meeting with these people, carried forward, each saying which meeting it came from. This is what makes the margin worth having.
3. **A summary by Apple Intelligence** (Foundation Models, so the M3 only), because notes taken during a call won't always capture everything. AI text is tinted and marked "Summary", says which notes it came from, and has "Show the lines it used". Anything found by rules is drawn plainly. Summaries are cached on the Mac, outside the vault; the iPhone shows the rule-based parts.
4. **Updates as you write.** Type [[Sam Lee]] or add a topic and the margin refreshes, off the main thread and debounced, so typing never waits.
5. **Later:** related notes that aren't linked, once embeddings exist (planned in [decisions](decisions.md#ai-on-device-only), not built).

**Long lists.** The margin never lists everything:

- At most three or four items a question, then "Show all".
- Show all opens a panel with a search field, chips by type, and grouping by year.
- Ranking is by relevance, not date alone: how many people or topics are shared, then links, then how recent. A meeting with many people puts those sharing the most first.

## Widths

Notes are often taken in a narrow window, beside a video call and a browser. So the layout collapses by window width, in three classes:

| | Navigation | Margin |
|---|---|---|
| **Wide** (about 1,200+) | Collections and notes as two columns | Beside the text |
| **Medium** (about 800–1,200) | One column: collections, then a collection's notes with a back arrow | Folded into one line under the chips ("Last time 4 Dec · 2 still open · 6 earlier") |
| **Narrow** (under about 800) | The note alone. The collection's name in the note's header opens Now and the collections over the note. | The same line, opening as a popover |

- **The text never narrows to make room for the margin.** The margin shows only while the text can stay at least about 460 points wide.
- **At narrow widths nothing widens the window:** the navigation slides over the note, and Escape or a click on the note puts it away. [The sidebar widens the window](sidebar-widens-window.md) stays for wide windows.
- **At narrow widths the title bar's pills** shrink to the current note's title and a count of open notes.

**All of it is tunable** in a Widths panel in the Debug menu, beside the blur tuner: the two thresholds, the column widths, the narrowest text before the margin folds, and a switch for each collapse, so a step can be turned off to compare.

## The palette

After Rex: one field for collections, notes and commands, ranked by what's picked (as [One palette](one-palette.md) already decided). A chevron means an item opens a submenu beside the palette rather than replacing the list. Change Keybinding (⌘↩) works on any command. Menu commands keep title case, as in the menus.

## Order of work

Each step is useful on its own, and the early ones test the idea before the interface is rebuilt.

1. **The collections trial:** collections as list notes, used in today's layout for a week.
2. **The metadata rules,** as a dry run on a copy of the vault, then on.
3. **The margin's rule-based parts:** last time's useful part, still open, the caps and Show all. Shown in today's recall line and links panel first.
4. **The Widths debug panel,** then the three width classes.
5. **The collections column, Now and Inbox.**
6. **The look:** the note's header, the title bar's pills and splits. Try it flat first; cards only if flat doesn't work.
7. **Chips** in place of the properties table.
8. **AI summaries** in the margin.

## Open questions

- Spaces: needed from the start, or once collections have settled?
- Now: what prompts a note to leave it, if anything?
- The look: flat in the window, or something else? Not cards just because the mockups used them.
- How a collection that's both a query and hand-picked shows which is which.
- The iPhone: collections map naturally onto its home screen, but nothing here is designed for it yet.

# Collections and the margin: a new shape for the Mac app

*21 December 2026. Agreed in outline with Mike. The collections trial and the margin's recall parts are built, in today's layout (see [Where things stand](#where-things-stand)). Mockups of each screen were made alongside, kept outside the repo (the "Point: collections and cards" design artifact: Main, Medium, Narrow, NarrowNav, Split, Palette).*

Part of [the plan](../PLAN.md).

## Where things stand

*For picking this up in a new session: updated 21 December 2026.*

**Branch `collections`, committed and pushed** (up to "record collections as settings and the recall work in the plan"), not merged. (`directions-links.md` at the repo root isn't part of this work.)

**Built:**
- **Collections as settings** (`.point/collections.json`, `VaultCollections` in IndexKit; `CollectionSettings.swift` on the Mac): the sidebar's flat list, the Settings page, the SF Symbols icon picker, drag to reorder, folding older notes per collection, Tags as one place, the breadcrumb. See [1. Collections](#1-collections).
- **Recall in the related notes panel,** step 3 of the [order of work](#order-of-work) and the first of step 8: see [What's built](#whats-built-in-todays-related-notes-panel) below. New in IndexKit: `RecallHighlights`, `WeeklyTodos`, `RecallLastTime` (each tested); on the Mac: `RecallSummary.swift`, and `RelatedPanel.swift` (`Connections`, `RelatedList`).

**Checked:** IndexKit's 141 tests pass; the Mac and iPhone apps build. The rules were measured on a copy of the real vault, and the summary tried on its meetings from the command line. **Not yet looked at in the running app:** the recall sections, the summary's look, Settings › Collections, the icon picker, Tags grouping, breadcrumbs. Real-vault details of the trial (where the copies are, what was measured) are in `.claude/collections-trial.md`.

**Before Mike uses it for real** (agreed 21 December), in this order:
1. **Width classes and a Widths panel** in the Debug menu: each window, and each side of a split, knows whether it's wide, medium or narrow, with the thresholds tunable live. See [Widths](#widths). *Built 21 December (`Widths.swift`): `Widths.shared` holds the thresholds (wide from 1,200, medium from 800), the columns (212, 300), the margin (236, gap 40, the text at least 460) and a switch for each collapse; Debug › Widths… tunes them, shows the front window's width and class, and keeps them between runs in a debug build only. Each window's `VaultModel.widthClass` changes only as a threshold is crossed; `Widths.marginFits(in:)` says whether a side has room for the margin. Nothing uses them yet.*
2. **The margin,** beside the text, in place of the bottom and side panels (Mike: the margin replaces them). What it shows is what the panel shows now, at most four items a question, then Show all.
3. **The sidebar by width** (*dropped 29 December: it's two columns at every width, then hides*): two columns when wide, one column with a back arrow at medium, over the note when narrow. Done before the margin, at Mike's request. *First part built 21 December: the layout chosen in Settings shows only in a wide window; medium and narrow are always one column (`VaultModel.browsingStyle`). The sidebar hides as the window narrows past the medium threshold (800), in place of Settings' own width (760, now gone). The window's minimum is the notes' alone while narrowing hides the sidebar (a minimum doesn't change mid-drag). The layout is kept while the sidebar is hidden by hand (`VaultModel.layoutClass`), and chosen before ⌘S shows it again, for the width the window will open to, so it never slides in as two columns and becomes one. After a layout change mid-resize, the sidebar is put back at that layout's saved width. In a narrow window, ⌘S (and the sidebar button, menu and palette, all through `VaultModel.toggleNoteList`) slides the one-column sidebar over the note (`SidebarOverlay`), leaving the window its width; Escape, a click on the note, opening a note or widening out of narrow puts it away. Mike tried it: it works, but the panel looks ugly (to fix later). Not yet: the panel's look; the one column's look against the Medium mockup; Now at the top of the panel.*
4. **Splits:** the notes column steps aside; each side keeps its margin only if it has room.
5. **The properties' look:** [chips](#properties-as-chips) in place of the table.

Then the palette ([The palette](#the-palette)).

**Not decided yet:**
- **When the window is too narrow for the margin.** The line under the properties that opens a popover (the Narrow mockup) is a starting point, not the answer: Mike wants something better than today's panels.
- **How the margin scrolls.** Its own scrolling is fine in theory, but two scroll bars side by side could look ugly. Try it in the app before deciding.

Smaller things noted along the way: sorting and grouping options in the sort menu (grouping by date is wanted for some collections, but not by default); a detail line for each collection's rows, set by hand; New Note in a collection, a + in the sidebar, and Make Collection from a tag; collections on the iPhone; [places that unfold](#later).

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

**Ready for the trial** (21 December, branch `collections`): a list note can now pick notes by hand in `list-notes`, a list of links. Picked notes come first, in the order written, then whatever the list's query finds, so Now is a list note with `list-notes` alone, and a query collection can pin a few notes to its top. `list-notes` shows in the properties view, so notes are added and reordered there, or in the Markdown. 

**The collections column** (21 December, same branch): the Mac sidebar has a Collections section, above Pinned and Folders, in one column and two. It lists the collections a list note named Collections picks in its `list-notes`, in that order, so Now is whichever comes first, and reordering is editing one note. Clicking one shows its notes in the notes column as a folder's are, in the list's own order (no date headings, no sort menu). Folders stay below; fold the section to keep them out of the way.

**Add to Collection…** (21 December, same branch): in the palette, as a command for the note being viewed and as an action on any note (⌘K). It lists the collections, ticking those the note is in with why ("By topics", "By hand"). Picking one puts the note in it; picking a ticked one takes it out. The rules are in `CollectionMembership` (IndexKit), tested:

- **Adding writes the properties the collection's query asks for,** only if that puts the note in it: a value added to a list property (`topics`), a property the note doesn't have, a tag. It never changes a value already there (a note's `type`) and never moves a note to another folder. Otherwise the note is added by hand, to the collection's `list-notes`. A notice says which, and which properties.
- **Taking out** removes the link if it was added by hand, or a value from a list property or tag, if that's enough to take it out. It won't remove a single value (a `type`), and says so.
- The note's edited date is kept, so adding doesn't reorder lists sorted by it.

**Inbox** (21 December, same branch): first in the Collections section, the notes in none of the collections, newest as the notes list sorts. List notes, templates and attachments are left out. It's worked out from what each collection finds, kept until the notes or the collections change, and empty for a moment until every collection's notes are known. Not yet: notes missing what their kind needs (a meeting with no people).

**The sidebar, for the trial** (21 December, same branch):

- Settings › Sidebar has switches for All notes and Folders (beside Tags and the rest), so collections can be the only way in.
- Drag a collection to reorder it: its link moves in the Collections note, every other line as it was. The Collections note is storage; it isn't meant to be edited by hand.
- Drop notes on a collection to add them, by the same rules as Add to Collection….

**How the old places fit** (agreed in outline): types, lists and pins become collections (a kind stays as icon, template and detail line, not a sidebar section); Bookmarks folds into Now, which is mostly picked by hand (the weekly note's links might feed it later, but won't be all of it); Recent, Properties, Templates and Attachments move to the palette and Settings; Tags stays, switchable, until the trial says otherwise. Collections are defined in the vault (list notes), changed in the sidebar (drag, and later right-click to rename, hide or edit, and + for a new one), with a Settings pane only for which places show.

**Folder rules** (`FolderRules`, IndexKit, tested): what a vault's folders mean, as JSON (`.point/folder-rules.json`): topics added to a folder's notes (and, unless `"inherits": false`, those in folders inside it), properties set on a folder's own notes where they have none, values renamed, and folders named Archive left as they are, their notes archived. Each change is checked: the text after a note's properties must be exactly as it was. Dry run, then applied, on a copy of the real vault (21 December): every note checked against the snapshot afterwards, none changed below its properties.

**Older notes, the old places, headings and the breadcrumb** (21 December, same branch):

- No archive. A collection shows its recent notes, then "Show 240 older" for the rest: notes edited (or, sorted by date created, created) more than 3 months ago, or as far back as its `list-recent` says (`6 months`, `2 weeks`, `all`). Notes picked by hand are never older. Inbox folds the same way. Status, where a note has one (published, done), is information about it, not a place.
- Once a vault has a Collections note, the sidebar lists only All notes (if shown), the collections, Folders (if shown) and Trash: Recent, Bookmarks, the types chosen, Lists, templates, attachments and pins aren't listed beside them. A vault without collections is as before.
- `list-group: topics` heads a collection's notes by a property: each note under its first value besides any the collection asks of all of them (so a Work collection's notes go under their topic other than Work), headings in alphabetical order, notes without one last.
- The breadcrumb above a note shows its collection: the one it was opened from, else the first it's in, else Inbox; then "+2" for the others it's in, a menu of them. With no collections, the folder path as before.
- Sub-collections (a collection inside another, narrowing it) are possible as `list-in`, but wait until grouping has been tried.

**Flattening the folders** (planned): every note to the top level, but for the attachments and templates folders, which stay. Names must be unique first (rename or merge the few that clash); links by path are rewritten; a kind's folder for new notes, and Obsidian bases and Dataview queries that ask by folder, are fixed by hand. Dry run on a fresh copy of the trial vault, then applied to it, 21 December: every moved note checked against the copy before, none changed but the links rewritten and the one merge. Not done on the real vault.

**Filtering and the one list** (21 December): filter chips for the same property, or two tags, are either one (status draft or idea); different properties still narrow. With collections the sidebar is one list, no headings or dividers.

**Collections as settings** (21 December): collections are no longer list notes. They're kept in `.point/collections.json` (`VaultCollections`, IndexKit, tested), synced with the vault so the iPhone can have them: each a name, an icon, and what a list note's properties said (conditions in words, sort, notes picked by hand, group, how far back). A note picked by hand is kept by its path (in a vault with no folders, its file name) and followed when Point renames it. In the sidebar, right-click a collection to rename it, change its icon, edit its conditions (the list conditions sheet) or remove it, and New Collection… on any collection or Inbox; drag to reorder. Adding a note that its conditions can't take picks it by hand in the file. If the file can't be read, Point leaves it alone rather than writing over it.

**Settings › Collections, icons, Tags** (21 December): Settings has a Collections page: the collections in order (drag to reorder, + and −), and for the one picked its name, icon, what it finds (Edit Conditions…), its order, and when older notes fold (never, unless set: 1 month to 1 year; Inbox folds after 3 months). Icons come from every SF Symbol the Mac has, read from the system's own lists in the SF Symbols app's order and categories, with a suggested set first and search by name. With collections, Tags is one place in the list: every tagged note, under its first tag (filter with a #tag chip for a tag's notes exactly); the tag tree and the vault's own row in the folders are gone from the sidebar. The breadcrumb shows above every note in a vault with collections, not only notes in folders.

Not yet: Undo for either; New Note in a collection makes a note at the vault's top level, not in it; the iPhone has no collections.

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

*Built 22 December; replaced 1 January 2027 by [File names that match titles](file-names.md).* This revises [Titles and file names](structure.md#titles-and-file-names), which put the date in every name.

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

**Before this work,** recall ([Recall](recall.md), `Recall` in IndexKit) listed notes of the same type sharing any person, dated earlier, newest first, each by its first line. The newest was "last time", and its first line was rarely the useful part.

**What was learnt on a copy of the real vault:**
- Most meetings are written freely: few have to-do boxes or a next-steps heading, so rules find something in only a small share of them. "Need to" and questions are common but mostly discussion and agenda, too noisy to show.
- **To-dos are kept in the weekly note, not the meeting,** where they'll be seen again; so a to-do often doesn't say which person or topic it's about. A template asking for next steps in each meeting wouldn't be used (Mike: don't add one).
- So still open comes from the weekly notes, and last time leans on the AI summary.

### What's built, in today's related notes panel

For a note with recall, the panel now starts with two sections, before the related notes. Each shows four lines, then Show all; each line opens its note at that line.

**1. Last time** (or the earlier meeting's own title):
- **Which meeting** (`RecallLastTime`): of the earlier notes of the same type, the newest of *the same meeting*, the same title without its day ("Design review") or exactly the same people ("Catch-up with Sam" counts for "Sam Lee"); else the most people in common, then the most topics; then the newest. It needs a type, a day, and people or topics, so a meeting about a project, with no people, has one. The newest 300 earlier notes of its type sharing anything are weighed, plus any with the same title. On the copy, every recent meeting with people or topics has one, over half by title.
- **Its heading:** only the same meeting is called "Last time · 14 December". Any other pick goes by its own title without its day: "Steering group · 18 September".
- **A summary by Apple Intelligence** (`RecallSummary`, Mac only, Foundation Models): up to five points, tinted and marked "Summary", each opening the note at the line it came from, with "Show the lines it used". Made only when the panel shows the section (3 to 8 seconds), then kept in Application Support (`Point/Summaries.json`, the newest 500) by the note's text, so each version of a note is summarised once. Not made for notes under 25 words, or without Apple Intelligence. The model sometimes quotes a heading and its item as one line; the line is then found by the quote's parts. On the copy's meetings it never failed; the points were sensible, with the odd stray question picked up.
- **Lines found by rules** (`RecallHighlights`), listed plainly after the summary, without those it already used: unticked to-dos; lines under a heading naming next steps (with "next time", "next step", "action", "follow up", "to do", "decision", "agreed", "outcome", "takeaway" or "blocker" in it, as a Markdown heading, a bold line or a short line ending in a colon); lines saying "agreed" or "decided", but not questions or "not agreed", "nothing decided", "can be decided".

**2. Still open:**
- **From the weekly notes first** (`WeeklyTodos`): notes of type "Weekly note", or with "weeknote", "weekly note" or "week note" in their name if they have the type Log or none (Log since 30 December), newest first by the day in the name. Only the **4 newest** are read: an item left unticked in an older week and not carried forward was dropped, not still open. An item is done if the newest week that has it has ticked it. It's about the note's people if it links to one or has the whole name, or for a person's name, the first name as written ("Feedback for Sam", saying "by first name"); a group's name ("Ops SLT") isn't matched by its first word, nor a first name in lower case. For a note recalled by topics, items naming the topics. Reading takes under 20 ms.
- **Then unticked items from the 20 newest earlier meetings** with the same people, each once, saying which meeting it's from.

**The line under the properties** leads with last time and adds what's open: "Last time 14 December · 4 earlier meetings · 2 still open", or "Before: Steering group, 18 September · …".

**Not done from the list above:** the margin itself (it's the related notes panel for now); updating as you write beyond what the panel already does; ranking within Show all; the iPhone (rule-based parts only, when it comes).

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
- *(Dropped 22 December: the sidebar shows beside the note at every width.)* **At narrow widths nothing widens the window:** the navigation slides over the note, and Escape or a click on the note puts it away. [The sidebar widens the window](sidebar-widens-window.md) stays for wide windows.
- **At narrow widths the title bar's pills** shrink to the current note's title and a count of open notes.

**All of it is tunable** in a Widths panel in the Debug menu, beside the blur tuner: the two thresholds, the column widths, the narrowest text before the margin folds, and a switch for each collapse, so a step can be turned off to compare.

## The palette

After Rex: one field for collections, notes and commands, ranked by what's picked (as [One palette](one-palette.md) already decided). A chevron means an item opens a submenu beside the palette rather than replacing the list. Change Keybinding (⌘↩) works on any command. Menu commands keep title case, as in the menus.

## Order of work

Each step is useful on its own, and the early ones test the idea before the interface is rebuilt.

1. **The collections trial:** collections as list notes, used in today's layout for a week. *Built; collections then moved into settings (`.point/collections.json`).*
2. **The metadata rules,** as a dry run on a copy of the vault, then on.
3. **The margin's rule-based parts:** last time's useful part, still open, the caps and Show all. Shown in today's recall line and links panel first. *Built 21 December, with the summary from step 8.*
4. **The Widths debug panel,** then the three width classes.
5. **The collections column, Now and Inbox.**
6. **The look:** the note's header, the title bar's pills and splits. Try it flat first; cards only if flat doesn't work. Splits, and how the sidebar steps aside for them, go with the widths work (step 4), as the Medium and Narrow mockups show.
7. **Chips** in place of the properties table.
8. **AI summaries** in the margin. *Last time's summary built 21 December, in the related notes panel.*

## Later

- **Places that unfold in the sidebar.** Any sidebar place, collections included, could unfold to show what's inside it as a sublist; clicking an item shows just its notes, with no filter to set. Tags unfold to the tags. A collection unfolds by a property chosen for it (topics, say, or people), showing only the values picked for it, so the sublist stays short. How many is up to whoever sets it up (the six most important topics, say): no fixed limit.

## Open questions

- Spaces: needed from the start, or once collections have settled?
- Now: what prompts a note to leave it, if anything?
- The look: flat in the window, or something else? Not cards just because the mockups used them.
- How a collection that's both a query and hand-picked shows which is which.
- The iPhone: collections map naturally onto its home screen, but nothing here is designed for it yet.

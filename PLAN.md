# Point — plan

A simple, fast, native Markdown notes app for Mac and iPhone that feels like Apple Notes and Things. Its notes are plain Markdown files, readable anywhere. It opens an existing Obsidian vault and, until the iPhone app is in daily use, works alongside Obsidian on the same files. From 6 November 2026 it goes its own way where that's better (see [Beyond text](plan/structure.md)).

The plan is in several documents, in [`plan/`](plan/). This page says where things stand and what's in each.

## Where things stand (2 January 2027)

**Point is the daily notes app on both devices:** the Mac on the real vault since 29 October, the iPhone since 11 November. Everything in use is on `main`; what isn't merged is experiments ([below](#branches-not-merged)).

**Since 11 November, on `main`:**
- **Lists:** in notes of their own or written in a note, edited on the Mac and the iPhone; slash commands.
- **The Mac's shape:** folders with filters in place of the collections trial, properties as a line of facts and tags, a margin beside each note showing what came before and what's still open, and a compact palette ([Folders and filters](plan/folders-and-filters.md)).
- **Tags** are what notes are about, in a tree, each with a page of its own. The real vault changed over from topics, and its tags were tidied, on 24 December.
- **Nothing you wrote is lost:** undo for each note, earlier versions on the Mac as well as the iPhone, and search that opens at the match.
- **The day a note is about** comes from its file name when it has no `date`, in filters, lists, sorting and recall ([step 1 of doing more with metadata](plan/metadata.md#order)).
- **Polish, 24 and 25 December:** see [Refining Point](plan/refining.md#polish-24-and-25-december).

- **Tags on the iPhone, people offered from a title, and a daily copy of the vault,** built 25 December, for Mike to try.
- **The Mac, 26 to 29 December:** a lighter look ([Lightness](plan/lightness.md)), properties as a card that folds ([Properties](plan/properties.md)), notes under months, People sorted three ways, a template for each folder, and tables on a tag's page.
- **The iPhone, 29 December:** a new Home, tags as a sorted tree, and pages for people ([M4](plan/m4-iphone.md)). Home and the reader's menus have been redone since, for Mike to try ([step 7](plan/iphone-catch-up.md)).
- **The Mac, 30 December:**
  - **Log,** one type for any record of a stretch of time (a day, a week, a review). Point tells a weekly one by its name ([Folders and filters](plan/folders-and-filters.md)). Built, for Mike to try.
  - **⇧⌘C** copies a wiki link to the note (tried by Mike), and "Link copied" shows for a moment (for Mike to try).
  - **Filters and bookmarks:** searching the notes list finds notes first, each filter is one chip, and a note's bookmark is a ribbon beside its title.
- **File names, 1 January:** on both devices, a note's file is named exactly as its title, and a `title:` property always wins ([File names](plan/file-names.md)). Tried by Mike on the Mac, on a test vault; the iPhone is for him to try.
- **The Mac, 1 and 2 January,** built, for Mike to try:
  - **Search** takes about half the time or less for each key typed (5,000 made-up notes: 70 ms to 27 for "design meeting"), and finds the same.
  - **Notices** for what can't be seen where it's done: a note moved, with Undo; the palette's actions on a note that isn't open; a bookmark removed from the palette, whichever note it's on; tags copied.
  - **Moving several notes at once** updates the links in all of them: those that moved after the first couldn't be read, and were left.
  - **Settings:** Reader and Clipper have pages, Templates is in rows as the others are, and Shortcuts has a search.
  - **The sidebar** leaves room for arrows only when a place has one.
  - **Dark mode** is darker and slightly blue (Ink, chosen by Mike from sketches on 2 January), in place of the system's grey. Settings' symbols stay as they are, in one colour.
- **Lists inside notes look and work as list notes do,** on both devices: a slim bar, the note's text size, text that wraps, and New ([Lists written in a note](plan/inline-lists.md#as-list-notes-are)). Built 2 January; tried by Mike on the Mac, and on the iPhone for Mike to try.

**In progress:** [Refining Point](plan/refining.md). Most of it is built and waiting for Mike to try. Left to build: nested tags in a filter, and VoiceOver below a note's text.

## Next, in the order suggested

*Agreed 25 December, updated 2 January.*

1. **Claude, when asked for:** running the weekly review from Point first, then working with agents more widely. Not started. First, how the released app, which is sandboxed, can start Claude Code ([Decisions](plan/decisions.md#ai-on-device-unless-asked-for)).
2. **Bringing the iPhone up to date,** ahead of the full screen bug ([the steps](plan/iphone-catch-up.md)). Recall is the first big piece.
3. **Full screen on the Mac:** the oldest open bug (7 November), and how blog posts get written. The title bar and tabs have been rebuilt since, so see first whether it still happens.
4. **Nested tags in a filter:** picking a tag inside a picked one narrows to it, for both apps, as part of the iPhone's filters ([Refining Point](plan/refining.md#7-ticking-nested-tags-in-a-filter)).
5. **Finish refining:** VoiceOver below a note's text.

**Done:** people, worked out once for both apps (29 December, for Mike to try; [Refining Point](plan/refining.md), under People). Meetings by date, on the Mac (28 December): sorted by the day they're about, under months ([decisions](plan/decisions.md)). Two ideas that went with it are separate, for later: **"last met"** for a person, which can be built now people are worked out in one place, and **Sources by date,** unread first ([Designed views](plan/designed-views.md)).

Meanwhile, try what's waiting in [Refining Point](plan/refining.md), and fix what turns up.

**Not placed yet:** renaming the notes already named as slugs, later ([File names](plan/file-names.md)); paste that keeps links, and places kept after quitting ([Unsung](plan/unsung.md)). **Waiting on whether Point is for other people:** a page for each property, and an editor for types.

**Bugs and checks still open:**
- Full screen on the Mac, filed 7 November ([Investigations](plan/investigations.md)).
- Thin lines left after selecting a lot of text: a fix is in, not yet checked by eye ([Investigations](plan/investigations.md)).
- By hand on the Mac, from the 17 November review: tiling by dragging to a screen edge, Stage Manager, a trackpad's sideways swipe on the tabs, VoiceOver on the tabs, and a long row of tabs.
- The formatting commands may write `**` or `*` where Markdown doesn't read it (a selection's edge inside a word, or against punctuation), as highlighting did.
- Comparing how Point reads every note with a standard parser (cmark-gfm); links whose text runs over lines are known to differ.
- Removing the code kept for systems before macOS 26: about 20 `#available` checks.
- VaultKit's tests quit once, just after starting (1 January 2027, in a full `scripts/check.sh`): no test had finished or failed, and there was no crash report. Cause not found. They passed about 250 times after, including many at once and once with the thread sanitizer. If it happens again, keep `build/check/logs/VaultKit.log` before running the checks again.

**The developer account** stays a free one for now (30 December). On it, the iPhone build of 30 December stops opening on 6 January, at about 4:25pm. Installing again only moves the date with a new signing profile: move Point's own out of `~/Library/Developer/Xcode/UserData/Provisioning Profiles`, then do a clean build with `-allowProvisioningUpdates`. The paid one would end the 7-day builds and bring Siri; [quick capture](plan/quick-capture.md) may be the reason to pay.

**Keeping the vault safe:** the Mac app copies the whole vault once a day while it's open, and keeps the last 14, in its own storage (Settings › Sidebar › Daily copies). `scripts/vault-snapshot.sh take`, by hand, before anything that changes many notes. There's no Time Machine backup, so these are the only copies outside iCloud, and they're on the same Mac: an external disk would be better still. Obsidian stays installed as the fallback.

**Later:** comparing drafts ([Beyond text](plan/structure.md)), daily notes as a meeting log ([Investigations](plan/investigations.md)), search by meaning, once Mike has described what's wanted ([Investigations](plan/investigations.md)), and the milestones meaning (M5) and extras (M6). See [Milestones](plan/milestones.md).

### Branches not merged
Design experiments, kept to look back at: `animating-the-cursor`, `capsules`, `folder-pages`, `header-scroll-tabs`, `one-column` (shelved 24 December), `one-column-sidebar`, `simple-but-bigger`, `skinny-bar`, `sliding-tabs`, `tighter-and-lighter`.

## The documents

**Foundations**
- [Principles and decisions](plan/decisions.md): what Point is for, and the decisions so far, by area (platforms, vault and sync, editor, sidebar, note list, focus mode, search, AI, capture, shortcuts).
- [Architecture and risks](plan/architecture.md): how the app is built, and what could go wrong.
- [Milestones](plan/milestones.md): M0 to M6.

**Work, newest first**
- [File names that match titles](plan/file-names.md) (1 January 2027, built on the Mac and iPhone; tried by Mike on the Mac, not yet on the iPhone): the rule, and renaming the notes already named as slugs, as a later job.
- [Bringing the iPhone up to date](plan/iphone-catch-up.md) (30 December, in progress): what the phone is for, and the steps: small gaps, recall, filters, lists.
- [Refining Point](plan/refining.md) (24 December, in progress): six pieces in order: finish tags, change over the real vault, nothing lost, one column (shelved), search and small fixes, tags on the iPhone.
- [Doing more with metadata](plan/metadata.md) (24 December, step 1 built): what to take from Datasette, the rule for what Point may write by itself, and five steps.
- [What Point can learn from Unsung](plan/unsung.md) (24 December): ideas from Marcin Wichary's blog, and [the fixes](plan/unsung-fixes.md) that came of it, all built.
- [Folders and filters](plan/folders-and-filters.md) (22 to 24 December, built): folders with filters in place of collections, the header, the margin, the palette, and topics becoming tags.
- [Collections and the margin](plan/collections-and-margin.md) (21 December; the margin is built, collections gave way to folders and filters): a new shape for the Mac app. Collections replace folders as the places you go, and Point writes the properties that put notes in them; each note has a margin showing what Point knows (last time, what's still open); the layout collapses in three widths, tunable in the Debug menu.
- [Designed views for each type of note](plan/designed-views.md) (24 December, ideas; meetings by date is built): how opinionated Point is about types of note, whether views should be configurable, and four shapes (nested, A to Z, by date, by stage) that types could share.
- [Editing lists on the iPhone](plan/iphone-list-editing.md) (20 November, built): a list note's or a `list` block's filters, sort and columns changed on the phone, in a sheet, written as one undoable edit.
- [Slash commands](plan/slash-commands.md) (20 November, built): typing `/` opens a menu at the cursor, on the Mac and the iPhone, of things to put in (a list, table, callout, date, link…); and fences close themselves on Return.
- [Lists written in a note](plan/inline-lists.md) (20 November, built): a ```` ```list ```` block partway through a note, holding a list's filters, shown as its table; the first 10 rows, then Show all unfolding in place.
- [Branches: what's active](plan/branches-2026-11-16.md) (16 November, 07:43): the branches not merged into `main`, mostly the flat-header experiments, and what each is for.
- [The 13 November batch](plan/batch-2026-11-13.md): the iPhone after two days on the real vault: your notes in a box, mark read and file in Sources, near misses when clipping, what each note is in lists, recent notes in Search, property chips, and the reader's bars.
- [Reader mode on the iPhone](plan/reader-mode.md) (11 November, built; steps 1–3): reading clipped Media notes with type set for reading, your place kept on the phone, highlights, and a notes sheet that writes above the `==---- Text ----==` marker; in four steps.
- [The 8 November batch](plan/batch-2026-11-08.md): Mike's list of fixes and changes for the Mac and the iPhone.
- [The iPhone on the real vault](plan/iphone-real-vault.md) (8 November): what's needed to use the iPhone app on the real notes, and in what order.
- [Links and recall](plan/links-and-recall.md) (8 November): links and recall become one function, a panel sliding up from the bottom opened from the recall line; what's decided and what's left.
- [Types, links and lists](plan/types-and-links.md) (8 November): links grouped by relation and type, Person and Project kinds, types and Lists in the sidebar, properties in Settings.
- [Recall: what came before](plan/recall.md) (7 November): under a note's properties, its earlier meetings with the same people, or the notes on a post's topics.
- [Beyond text: structure, names and Obsidian](plan/structure.md) (6 November): how images, comparing drafts, lists from properties, and people and types fit together. Decided: plain files readable anywhere, not Obsidian compatibility; titles from a `title:` property, with dated file names; a typed index under it all; lists as notes; and the order of work.
- [Images: where to store them](plan/images.md) (6 November): the options, from Obsidian's one attachment folder to a folder for each note, and a recommendation: one folder, images named after their note, and Point looking after them as notes are renamed and deleted.
- [Search that learns](plan/search-learning.md) (3 November, merged): ranking the notes you open and pick higher, kept on each device, outside the vault.
- [Tables: where things stand](plan/tables-status-2026-11-03.md) (3 November): why tables became a grid view over hidden Markdown, how it works, the rough edges fixed, and the limits left.
- [Live vault safety](plan/live-vault-safety.md) (26–27 October): testing, then fixing, what Point writes to a real vault; the results, and the trial still to come.
- [M4, the iPhone app](plan/m4-iphone.md) (27 October): what it's for, two screens and a button, what it leaves out, how it's built, and the steps.
- [Code review](plan/code-review-2026-11-17.md) (17 November): `main` and `header-one-row`, looking most closely at the custom interface pieces and data security: `point://clip` from anywhere, sidebar drops, tab drag edge cases, and what's kept and logged.
- [Code review](plan/app-review-2026-10-27.md) (27 October): an external review of note safety, stability and performance; what's fixed, and what's still open.
- [App review](plan/app-review-2026-10-25.md) (25 October): the review's findings by severity, and the fixes since, including the close flash.
- [The 25 October batch](plan/batch-2026-10-25.md): the links panel, templates, the properties view, palette defaults, tags and the home button, sorting in two columns, splits that slide, and the small fixes after.
- [The sidebar widens the window](plan/sidebar-widens-window.md) (25 October): the design, the attempts, and the bugs fixed.
- [Properties, redesigned](plan/properties.md) (25 October).
- [Exploration: a flatter header](plan/exploration-flat-header.md) (13 November): no glass, row-shaped tabs above a path bar, the compact title bar.
- [Narrow-window tabs, for the glass header](plan/narrow-tabs-for-glass.md) (15 November): the narrow-tab strategies from the flat header (branch `header-narrow-tabs`), tried on the glass header (branch `glass-narrow-tabs`).
- [Exploration: no visible tabs](plan/exploration-no-visible-tabs.md) (25 October): tabs without a tab bar.
- [Lightness](plan/lightness.md) (25 December): feeling ultra-light while staying powerful. Its first version is the Mac app's look.
- [Exploration: radically minimal](plan/exploration-minimal.md) (19 October).
- [M3.5, Mac refinements](plan/m3.5-mac-refinements.md) (18–24 October): parts A to H.

**Ideas**
- [Quick capture on the iPhone](plan/quick-capture.md) (30 December): getting a thought down from the home or Lock Screen, and Point working out later what it relates to.
- [Investigations and open questions](plan/investigations.md): daily notes as a meeting log, and questions still open.
- [Answers and actions, apart from their views](plan/answers-and-actions.md) (25 December): what Point knows and can do, usable in the margin, in a note, from the palette or by Claude; not scheduled.
- [Optional: tabs kept alive](plan/tabs-kept-alive.md) (5 November): keeping each open tab's editor so switching tabs is instant; for later, if switching feels slow again.

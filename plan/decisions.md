# Principles and decisions

Part of [the plan](../PLAN.md).

# Principles

**Reliable first, then fast** (29 December 2026, Mike). Reliability is more important than speed, but good software is fast software. Point must be reliable above all else, and that alone doesn't make it good. When the two conflict, reliability wins, and the slowness left over is still a bug to fix.

1. **The file is the truth.** Notes are plain `.md` files in a folder that is also an Obsidian vault. Every unchanged byte stays unchanged, including frontmatter key order, whitespace, and syntax we don't render.
   - **"Last modified" means the user changed the note** (7 November 2026, Mike). Writes that aren't the user editing a note keep its date: properties, values or tags renamed across the vault (and their undo), links following a note renamed or moved, image links following an image renamed, a title set by renaming, and a mention linked from another note's backlinks. Saving what was typed or edited in a note, its properties included, moves the date as usual. A kept date moves on by one second, because Point's index, Obsidian's cache and other devices only notice a change when the date moves (`NoteWriter.write(keepingDate:)`).
   - **Plain files, readable anywhere** (6 November 2026). Point no longer aims to be compatible with Obsidian. Point can add things of its own, but each must still read sensibly, and lose nothing, in a text editor, Obsidian or Claude. No bundles, no properties outside the note, no database in the vault. Editing side by side with Obsidian stays supported until the iPhone app is in daily use. See [Beyond text](structure.md).
2. **Never see Markdown.** Editing feels like rich text. Markdown decides what formatting is possible. A raw-source toggle exists for emergencies.
3. **The Markdown Point writes is well formed.** Whatever the editing, the file reads as a person would have written it by hand: one `**bold run**`, not `**a** **b**`; no empty or stray markers; tables neat. It's valid at every keystroke, not only once typing stops. Feeling like rich text never excuses messy Markdown underneath.
4. **Little filing.** Search, links and tags do most of the finding. Folders exist for the few broad areas that need them (as in Obsidian), but filing is never required.
5. **Capture is instant.** One press on the iPhone gets you to a blank note with the keyboard up.
6. **Fast software is good software.** Open instantly, and stay responsive with 10,000 notes. Speed wins over features that would slow things down.
7. **Native.** Use platform conventions and the system's own controls.
8. **As minimal as possible, but no more.** Show as little interface as we can, without making common actions hard to do.
9. **Know what you need to know.** Half of the app's job is managing knowledge: surfacing what matters, connecting related notes and making it easy to find things again, not just storing text.
10. **The command palette is the main way to do things.** Every action is reachable from it. Menus, buttons and shortcuts are secondary ways to get there.

# Decisions so far

## Platforms

| Machine | OS | Role |
|---|---|---|
| M3 MacBook Pro | macOS 26 | Primary. Full experience. |
| iPhone 13 | iOS 26 | Full experience except generated AI text: the iPhone 13 can't run Apple Intelligence. iPad is not in scope. |

- **Minimum systems (17 November 2026):** macOS 26 and iOS 26. The 2017 Intel MacBook Pro (macOS 13.7.8, the last it can run) is no longer supported: holding the Mac app to macOS 13 kept it off the newer SwiftUI scrolling and observation APIs, and every Liquid Glass piece needed a second, older version.
- **Audience:** just Mike for now.
- **Developer account:** staying on the free one for now (30 December 2026), on which iPhone builds stop opening after 7 days. Mike will think again if [quick capture](quick-capture.md) needs the paid one.
- **What the iPhone is for** (30 December 2026): quick capture, looking things up on the go, and notes in meetings away from the laptop. Not everything the Mac does. Properties stay as chips and a sheet there, even if that hides some detail.
- **Sketches before building** (30 December 2026): where a piece of interface could be designed in different ways, the options are drawn on art boards for Mike to choose from first.
- **Involvement:** Mike reviews at milestone boundaries.

## Vault, storage and sync

- **Location:** the existing Obsidian vault moves into iCloud Drive. Turn off Obsidian Sync for it, because two sync engines on one folder cause conflicts.
- **Access:** the user picks the vault folder once, and the app keeps a security-scoped bookmark to it. On iPhone the folder is picked through the Files app. This needs no iCloud entitlement.
- **Folders:** real folders on disk, shared with Obsidian. The sidebar browses them (see "Sidebar navigation"). New notes go to the folder you're in, or the vault root.
- **Dot-folders:** `.obsidian/` and other dot-folders are ignored, except for the Obsidian settings we read (below).
- **Attachments:** follow Obsidian's configured attachment folder (`.obsidian/app.json`).
  - **Images (6 November 2026):** named after their note (`2026-11-06-meeting-1.png`), renamed with it, and trashed with it when no other note shows them. Shown above their embeds on the Mac, with the embed as a caption. See [Beyond text](structure.md).
- **Daily notes:** compatible with Obsidian. Read the folder, date format and template from `.obsidian/daily-notes.json`.
- **Templates:** compatible with Obsidian's core Templates plugin. Read the template folder from `.obsidian/templates.json`, and support `{{title}}`, `{{date}}` and `{{time}}`, including custom date formats. New notes and daily notes can start from a template.
- **Note names:** a file is named exactly as its note's title, and a `title:` property, on any note, always wins over the file name. Point adds one only for a title a file can't be named as, or that another note has, and takes it out when it's no longer needed (1 January 2027, built; tried by Mike on the Mac, not yet on the iPhone: see [File names](file-names.md)). From 22 December 2026 until then, files were slugs of their titles, `a-over-b.md`, with the day first for meetings, daily and weekly notes; from 6 November, all had the day. Until it has a title, a note is `2026-11-10-untitled-213809.md`, shown as Untitled; when you leave it, its first line becomes its title. Never rename while typing. Existing notes keep their names. Links are `[[Title]]`, or `[[file|Title]]` where the two differ.
- **Links:** `[[wikilinks]]` everywhere. New links are always wikilinks.
- **Renames:** update all `[[links]]` to the note across the vault, honouring Obsidian's link-format settings. An open note renamed in Point stays open as it is, with its cursor, scroll and unsaved typing (30 December 2026, built, for Mike to try; until then its editor was made again). One moved to another folder, or renamed outside Point, still opens again.
- **Side by side with Obsidian:** Obsidian edits the same files concurrently. The app watches the vault and reloads externally changed notes without losing your cursor. iCloud conflict versions are surfaced, never silently dropped.

## Editor

- **Display:** a custom native text view. The underlying string is always the exact Markdown. Rendering hides syntax characters and applies styles. We never convert to rich text and serialise back, which is what makes byte-for-byte preservation possible.
- **Commands:** formatting commands edit the Markdown directly. For example, ⌘B wraps the selection in `**`.
- **Syntax visibility:** never shown. A menu command toggles raw source.
- **Rich editing:** headings, bold, italic, highlight, links, wiki links, tags, lists, checklists, quotes, images, code blocks, callouts; and on the Mac, tables.
- **Tables** are edited in place on the Mac, in a grid over the Markdown (3 November 2026; they were read-only). On the iPhone they're Markdown, in a monospaced font.
- **Embeds and footnotes** have no rich editing yet ([M6](milestones.md)). Their contents are always preserved.
- **Properties:** on the Mac, a card under the title that folds to a line (26 December 2026), described in [Properties](properties.md). Unknown keys and their formatting are preserved. The points below are from the rows it replaced, where they still apply.
  - **Adding properties:** a note without frontmatter needs a visible way to add one ("Add Property"). Typing YAML into the note doesn't create frontmatter, because `---` on its own line is a horizontal rule until the closing `---` exists.
  - **Dates:** date properties get a date picker, so dates never have to be typed.
  - **Web addresses:** a value that's a whole `http` or `https` address shows in the link colour, with an arrow after it (as web links in notes have) that opens it in the browser. The address itself stays an ordinary field, to select and edit. In a list, an address is a link, as a `[[wikilink]]` is (29 October 2026).
  - **Links in properties:** typing `[[` in a text or list property suggests notes by title, as chips under the field, as tags are suggested. Click one, or Tab for the first, to finish the link (29 October 2026).
- **Headings:** H1 26pt bold. H2 18pt semibold. H3 body size, bold. H4 body size, italic, not bold. H5 and H6 match H4.
- **Links:** wikilinks look as they do now. Web links get a small `arrow.up.right.circle` symbol after them, so the two are easy to tell apart. The symbol takes up space in the line, which slightly changes how text flows.
- **Dark mode on the Mac** is darker than the system's grey and slightly blue (2 January 2027, chosen by Mike from sketches): the page `#14171C`, the sidebar `#1B1F26`, and what floats over the page `#1E232B` (`Surfaces.swift`). Light mode, Settings and the iPhone keep the system's colours.
- **Tags:** shown as pills in a warm grey, in the text and the properties, as blue is for links and filters in use (27 December 2026; they were tinted with the highlight colour). A tag in the text can come straight after an opening parenthesis, `(#garden)`, as well as after a space, and on the Mac tags have no spelling marks (31 December 2026).
- **What tags mean** (24 December 2026; the two were one set before): a tag in the `tags` property says what the note is about; one in the text says that it comes up. A tag's page lists them apart. Tags added with a command go in the property.
- **Pasting links:** pasting a URL over selected text makes that text a link.
- **Completing wikilinks:** typing after `[[` lists matching note titles, but none is chosen until you pick one (arrow keys then Return or Tab, or a click). Typing on keeps what you typed. Before, the first title went into the text as you typed and a space kept it, so links to notes named by date came out wrong (28 October 2026).
- **Nested list items** are drawn a level in from the item they're nested in, whether the file uses two spaces, four or a tab, and outdenting goes up one level (31 December 2026; four spaces were taken for a level, so the third level of a two-space list looked like the second). Indenting still adds a tab.
- **List item colours:** ⌘-click a bullet or a checkbox for the colour menu. A plain click ticks a checkbox and just places the cursor on a bullet. Before, a plain click on a bullet opened the menu, and checkboxes had no way in (28 October 2026).
- **Scroll position:** each tab keeps its place in a note (and the cursor) when you switch to another tab and back, and through back and forward, for as long as the app is open. When the window or the sidebar changes the note's width, the line at the top stays at the top (28 October 2026).

## Sidebar navigation (decided October 2026)

*Replaced 22 December 2026 by [Folders and filters](folders-and-filters.md), which has the detail. The first version, one column that browsed into folders and back out, is gone.*

- **Two columns** at every width: places, then the notes in the one chosen. The sidebar hides when the window is too narrow (29 December 2026, when the one-column layout was removed).
- **Places are one list,** with no headings: Inbox, All notes, Recent, saved filters, pins, Tags, folders, Trash. Settings adds or hides some. Folders unfold, and the top level can be dragged into any order, but for Inbox and Trash.
- **Inbox** is the notes that aren't in a folder. New notes start there, unless a folder is open.
- **Filters** find things inside a folder, and can be saved in the sidebar.
- **Tags** are in a tree that's arranged in Point. (Tags nested with slashes, as in other vaults, are read as nested.) Each has a page.
- **What's kept where:** saved filters, icons, folder templates and the order are in the vault (`.point/sidebar.json`). Pins are in Point's own settings, for each vault. The iPhone has its own (1 January 2027).
- **Moving notes:** drag a note onto a folder, or use "Move to Folder…". Links that spell out a path are updated, and so are the moved note's own relative links.
- **Renaming and moving folders** (renaming built 29 December 2026, for Mike to try): Rename Folder… is in a folder's right-click menu and the palette on the Mac, and in the folder page's menu on the iPhone. Whatever names the folder by path follows, for a move too (which left links and settings as they were before): links, lists, saved filters, pins, bookmarks, kinds, the People folder, where trashed notes go back to, and Obsidian's daily notes, templates and attachments folders. Links by name alone are left. A name that's taken is refused, never merged (`FolderMove`, `NoteFiles.renameFolder`).

- **Room for arrows** (1 January 2027; built, for Mike to try): places leave room for an unfolding arrow only if one of them has one. When the first appears, or the last goes, the rows slide over.

## Note list

- **Rows:** the filename is the main thing. No preview line.
- **Sort:** most recently edited first by default. Can switch to alphabetical, or to date created.
- **Optional row details:** a date (last edited by default, or date created) and tags. Both are off unless turned on.
- **Dates in groups** (28 October 2026): in a narrow list the dates crowded the titles, so by default the notes go under headings instead: Today, Yesterday, Previous 7 Days, each month of this year, then each year. The headings follow the date the list is sorted by. Sorted by title, there are no groups and the date shows beside each title. Settings has In groups, Beside each title, or Not shown. Anyone who had dates turned off keeps them off. The notes under a heading are indented 12 points, so the headings stand out (29 October 2026).
- **Groups are months, by day** (28 December 2026; replaces the headings above on the Mac, the iPhone keeps them): Today, Yesterday, then each month, with its year if it isn't this one. The month is the size of the folder's name, in grey, and stays at the top of the list until the next pushes it up. There's a little space between one day's notes and the next's. A list with fewer than four notes to a month, on average (going by the notes shown, so after a search too), has years for headings instead, without the spaces: in a small folder there were nearly as many months as notes. A note whose title doesn't start with a date has its day in the small line under it. Meetings, daily and weekly notes are sorted by the day they're about, unless another sort is chosen there; the sort is said after the count of notes. Tried and dropped: the day's number (with its name, at first) down the side, as it repeated the title and took its room; and leaving the date off titles, as they no longer matched the files' names.

## Focus mode (Mac)

- A near-blank window with almost all interface chrome hidden.
- Keeps a button to show the note list. A few other icons may stay; which ones is to be decided.
- **Removed** (22 November 2026). Taking the top bar away fought the window's own title bar: on macOS 26 it draws a blur and line over whatever scrolls under it, and hiding them broke the bars' buttons or moved the window buttons. Hiding the sidebar (⌘S) already gives a single, quiet note, so focus mode wasn't worth the trouble.

## Search and connections

- **Search:** handles typos and partial words, word forms (run, running, ran), filters by tag, date and links without a query language, and, later, meaning (semantic search, in M5).
- **Connections:** backlinks, unlinked mentions (one click to link), a related-notes panel, and tag suggestions. No graph view.

## AI (on-device, unless asked for)

*Changed 1 January 2027: it was on-device only. Point may use Claude when Mike asks it to, for one task at a time (running the weekly review, say). Anything Point does by itself stays on the device. Nothing that uses Claude is built yet. To work out first: how the released app, which is sandboxed, starts it. A snapshot of the vault is taken before it runs, and it only adds notes unless an edit is approved.*

*Built so far: summaries of an earlier note, on the Mac, for "Last time". Related notes and tag suggestions work too, but by shared words, tags and people, not embeddings. The rest is for [M5](milestones.md).*

- **Outputs:** a weekly digest, topics over time, and clusters of related but unlinked notes.
- **Embeddings** (Natural Language framework; macOS 14+ and iOS 17+, so the M3 and the iPhone 13). These power semantic search, related notes, tag suggestions (from the tags of similar notes) and clusters.
- **Generated text** (Apple Foundation Models; needs Apple Intelligence, so **the M3 only**). This writes the weekly digest and names topics and clusters. The iPhone 13 can't run it.
- **Storage:** the M3 writes digests and topic summaries as ordinary Markdown notes in the vault, so every device sees them. Each has a deterministic filename (for example `Digest 2026-W42.md`) so a note is never written twice.

## Quick capture (iPhone)

*Not built. Filed with more thought in [Quick capture](quick-capture.md) (30 December 2026): a widget, and Point working out later what a capture relates to. Siri needs the paid developer account; a widget may not.*

- **Entry points:** a Lock Screen and Control Center control (also usable on the Action button), Siri phrases and dictation, the share sheet, and Apple Watch.
- **Destination:** each capture is a new note, and a link to it is added to today's daily note.
- **Mac:** no global hotkey for now.

## Mac keyboard shortcuts

| Keys | Action |
|---|---|
| ⌘E | Search Vault: the one palette, to find notes, folders and tags and use commands (`>` for only commands); a folder picked there is browsed in it, ← and → to go up and in (22 November 2026; was ⌘F, with Browse Folders on ⌘E and Run Command on ⇧⌘E) |
| ⌘F | Find in Note (22 November 2026; was ⌥⌘F) |
| ⌘G, ⇧⌘G | Find Next, Find Previous in the note, from its find bar or the text (22 November 2026; there were none, as Point has no standard Find menu) |
| ⇧⌘F | The note list's search field (was ⌘F) |
| ⌘B / ⌘I / ⌘U | Bold / italic / highlight |
| ⌘1 … ⌘6 | Heading level |
| ⌥⌘0 | Body Text (2 January 2027; was ⌘0) |
| ⌘K | Link selected text |
| ⌘L | List |
| ⌥⌘→ / ⌥⌘← | Indent / outdent. (⌘→ / ⌘← are back to the system default: end and start of line.) |
| Tab / ⇧Tab | Indent / outdent in lists |
| ⌘[ / ⌘] | Back / forward through visited notes |
| ⌘↑ | Up to the enclosing folder or parent tag |
| ⌥⌘↑ / ⌥⌘↓ | Move the line up / down (was previous / next note in the list) |
| ⌘+ / ⌘− | Bigger / smaller note text |
| ⌘0 | Actual Size: note text back to its usual size, as in most apps (2 January 2027; was Body Text) |
| ⌘S | Hide or show the sidebar |
| ⌘T | New tab |
| ⇧⌘C | Copy Link to Note: a wiki link to the note, to paste in another (30 December 2026, tried by Mike). "Link copied" shows at the bottom of the window for a moment (built, not yet tried by Mike) |
| ⇧⌘N | New folder, inside the folder being browsed (also "New Folder Inside…" on a folder's right-click menu) |
| ⇧⌘T | Apply a template to the note (2 November 2026; was ⌥⌘T. The tab list it showed went, as the tabs are shown again) |
| ⌘-click | Open a link in a new tab. On a bullet or checkbox: the colour menu. In the note list, pick several notes, as in Finder (⇧-click picks a run); the list's menu, the File menu's Move to Folder, Mark as Read, bookmarks and Move to Trash, and a drag onto a folder then act on them all (22 November 2026; it opened the note in a new tab before, which right-click › Open in New Tab still does) |
| ⌘, | Settings |

These are the main ones: ⌘/ lists them all, and Settings changes them.

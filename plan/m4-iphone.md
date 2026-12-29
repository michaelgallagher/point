# M4: the iPhone app (sketched 27 October 2026)

Part of [the plan](../PLAN.md). Replaces the outline under M4 in [Milestones](milestones.md).

Simple, fast and obvious. It doesn't do everything the Mac app does: it does three things well.

1. **Writing a new note**, fast: one tap to a blank page with the keyboard up.
2. **Looking something up**, most likely a note from the last few days, or one of a handful looked at again and again.
3. **Editing one note through the day**, at a workshop or event: always one tap away, never losing a word.

Syncing waits: the first versions work on a vault folder on the phone, to get the mechanics right. (Picking the iCloud vault comes after; see "Later".)

## What it is

Two screens and a button.

**Home** is the app. It opens here (or back in the note being worked on; see "Coming back").

```
┌─────────────────────────────┐
│ 🔍 Search                    │  Search field, always at the top.
│                             │
│ Workshop notes          ›   │  The note being worked on, if one was
│ Edited 4 minutes ago        │  edited today.
│                             │
│ BOOKMARKS                   │  The handful looked at regularly.
│ Reading list                │
│ People                      │
│ Current projects            │
│                             │
│ RECENT                      │  Everything else, newest first:
│ Team sync           14:02   │  edited (or opened) most recently.
│ Idea for the talk   Mon     │
│ Ann Smith           Sun     │
│ …                           │
│                        ╭──╮ │
│                        │✎ │ │  New note, always in reach of the thumb.
│                        ╰──╯ │
└─────────────────────────────┘
```

- **Search:** typing narrows the list in place: titles first, then text, as on the Mac (IndexKit), with `#tags` as filters. Nothing to choose, no scopes.
- **Bookmarks:** the regulars, from Obsidian's bookmarks (see "Decided"). Long-press a note to bookmark it, drag to reorder.
- **Recent:** by date edited, and opened on this phone. No folders, no tags, no sorting choices. (Folders and tags can come later, if search plus recent isn't enough.)
- **New note:** the round button. One tap, a blank note with the keyboard up.

**The note** fills the screen. Back (or a swipe from the left edge) goes home.

```
┌─────────────────────────────┐
│ ‹                       ⋯   │  Back; a menu with Find, Properties, Bookmark, Share, Delete.
│                             │
│ Workshop notes              │  The title is the file name.
│                             │
│ - Opening: why services fail│  The note, styled as on the Mac, Markdown
│ - Ann: "start with the..."  │  hidden.
│ - [ ] follow up with Bo     │
│ █                           │
│─────────────────────────────│
│ • ☐ ⇥ ⇤  # [[  ⌄           │  Above the keyboard: list, checkbox,
│ q w e r t y u i o p         │  indent, outdent, tag, link, hide keyboard.
└─────────────────────────────┘
```

- **Saving** is automatic and constant (a second after typing stops, and whenever the app leaves the screen), with the Mac's safety: never over a change made elsewhere, and edits that can't be saved kept as a draft.
- **A new note's title** comes from its first line, as on the Mac. An empty note is removed when left.
- **Properties** show as a single line under the title ("3 properties · #work"), not editable at first.
- **Links** open their note; `[[` suggests notes as you type; `#` suggests tags.

**Coming back:** opened the same day as last editing a note (and without going home or opening another note since), the app goes straight back into it, where the cursor was. Otherwise it opens home. This is what makes a day at a workshop work: unlock, tap, keep typing.

**Getting to a new note even faster:** pressing and holding the app icon offers New Note (a home screen quick action, which needs no extension). With the paid developer account: a Lock Screen and Control Center control (also the Action button), and Siri, as [decided](decisions.md#quick-capture-iphone).

## What it leaves out (at first)

Folders and the tag tree, the properties editor, templates and daily notes, the links panel and unlinked mentions, renaming (other than by the first line), moving, the trash list, tabs and splits, the command palette, Settings. Each is worth adding only if its absence is felt.

## How it's built

- **Shared, as is:** MarkdownKit and IndexKit build for iOS already. VaultKit builds except for its file watcher, which uses FSEvents (Mac only). On iOS, file coordination with `NSFilePresenter` replaces it; that's needed for iCloud later anyway.
- **The editor is the work.** EditorKit is about 3,000 lines of AppKit. Most of it (the styler, the hidden markers, the drawing of lists and checkboxes, the cursor rules) is logic that UIKit can share: TextKit 1 is on iOS too (`UITextView(usingTextLayoutManager: false)`), with the same `NSLayoutManager` hooks. The plan: split EditorKit into a shared core (styling and layout, with colours and fonts behind small platform aliases) and two thin views, `NSTextView` on the Mac and `UITextView` on iOS. Selection and the cursor differ most: touch, the magnifier, and the keyboard's own cursor movement.
- **The app:** SwiftUI, a navigation stack with two screens; the editor wrapped from UIKit. iOS 26, on the iPhone 13.
- **The vault on the phone, for now:** a folder in the app's own Documents, visible in the Files app. Copy notes in through Finder or Files (a copy of the real vault, or part of it), so the phone app can be judged on real notes without touching them.
- **The search index:** built on the phone, outside the vault, as on the Mac.

## Steps

Each ends with a build on the iPhone to try. Free-account builds work for steps 0 to 4; they expire after 7 days and can't have extensions.

0. **The spike (the risk first):** an iOS target; VaultKit's watcher made Mac only; the editor showing a note in a `UITextView` with the Markdown hidden. Measure on the iPhone 13: opening the longest note, and typing in it. If TextKit 1 on iOS fights back, this is where we find out.
1. **Looking up:** home with search, bookmarks and recent, opening notes to read. The vault in the app's Documents folder.
2. **Writing:** the new-note button, the first line as the title, saving as on the Mac (with drafts), the empty note removed, the quick action.
3. **Editing through the day:** the bar above the keyboard, link and tag suggestions, coming back to the note being worked on, the cursor kept, undo.
4. **Making it feel right:** Dynamic Type, dark mode, haptics, large notes, the keyboard never covering the cursor, VoiceOver.
5. **Then:** the real vault through the Files app (iCloud), and with the paid account, the control, Siri and the share sheet.

## Step 0, the spike (27 October 2026)

**Built:**
- **The shared packages run on iOS:** VaultKit's file watcher is Mac only, and one expression in IndexKit was split up so the iOS compiler could type-check it.
- **EditorKit is split:** the styler, decorations and layout manager are shared, with `Platform.swift` mapping colours, fonts, paths and symbol images between AppKit and UIKit. The Mac's text view is unchanged.
- **The iPhone view:** `PhoneTextView`, a `UITextView` on TextKit 1 with the shared layout manager and styler. It restyles as you type, but doesn't yet have the Mac's folding, cursor rules or formatting commands.
- **A spike app (`Point-iOS`, `Apps/iOS`):**
  - It lists the notes in a vault folder in the app's Documents (shown in Files).
  - It opens a note in the editor and saves as the Mac does.
  - Its timings show above the note.
- **A typing test, `-SpikeTypeTest YES`:** it opens a generated long note and types 200 characters into it. `-SpikeSections 900` makes the note as long as the vault's longest. Results are appended to `spike-timings.txt` beside the vault.

**What it shows:** the editor works on iOS. Notes look as on the Mac, with the frontmatter and markers hidden, and headings, links, tags, lists, checkboxes, quotes and highlights drawn. (A tag's pill sticks out past the left margin: a small fix.)

**Timings, on the iPhone 13** (Release build, iOS 27; the Simulator on the M3 gives nearly the same):

| Note | Opening | Each keystroke: median (parsing) | 95th percentile | Slowest |
|---|---|---|---|---|
| 45,000 characters | 33 ms | 3.4 ms (2.5) | 9.3 ms | 14.5 ms |
| 272,000 characters (as the vault's largest) | 99 ms | 6.6 ms (5.5) | 9.4 ms | 21.9 ms |

- **Typing is fast enough,** even in the vault's largest notes. A keystroke costs well under a frame at 60 Hz, and the slowest of 200 is about one frame.
- **Opening the largest note takes about a tenth of a second.** The median note is 1.2 KB, and 99% are under 31 KB, so most open far faster.
- **Reading a note takes 2–15 ms.** The first read after launch is slower while file coordination starts up, once.
- **Debug builds mislead:** unoptimised, the same 272,000-character note took 64 ms a keystroke (58 ms of it parsing). Measure in Release.
- **What this means for finding 13 of the [27 October review](app-review-2026-10-27.md),** that each edit re-parses the whole note: in Release it costs about 6 ms in the largest note. Incremental parsing isn't needed for now, on either the iPhone or the Mac.
- **Still to do before step 3:**
  - Tag pills stick out past the left margin. (Done, 31 October.)
  - Type on the phone by hand: the keyboard, autocorrect and the magnifier, around the hidden markers.

**On the iPhone:** the target is signed with Mike's personal team (a free account, so builds last 7 days). With the iPhone connected and unlocked (and, the first time, the developer profile trusted in Settings › General › VPN & Device Management), choose the `Point-iOS` scheme and the iPhone in Xcode, and run. For the typing test, add `-SpikeTypeTest YES` (and `-SpikeSections 900`) to the scheme's arguments. The timings show above the note, and in `spike-timings.txt` (Files › On My iPhone › Point).

## Step 1, looking up (27 October 2026)

**Built:**
- **Home (`HomeScreen`):**
  - Search sits at the top, with results in place: titles first, and matches in bold in each note's text (IndexKit, with an index built on the phone).
  - Below it, the note being worked on (the one last edited here, if that was today).
  - Then your bookmarks, Obsidian's (`ObsidianBookmarks` in VaultKit, with tests). Long-press to bookmark a note or remove a bookmark; drag to reorder.
  - Then every note, newest first, by when it was edited anywhere or opened here.
- **A note (`NoteScreen`):** the shared editor, with Bookmark in its menu. Opening a note counts towards recent.
- **The vault on the phone** is still the app's Documents folder.

**Tried on a copy of the vault in the Simulator** (3,407 notes; the six bookmarks showed, one under its own title):
- **Scanning:** 166 ms.
- **The first index build:** 13.6 s in a Debug build. Only once; after that, only changed notes. Searches wait for it.
- **Search found the right notes,** but ranked "Designing fonts with low-vision readers" above "NHS design vision" for "design vision". Fixed in IndexKit, so the Mac's search ranks the same way: a whole word in a title now counts for more than a title starting with part of one.

**On the iPhone 13** (Release, the same vault copy and bookmarks copied into Point's folder): scanning 3,408 notes takes 562 ms; the first index build, 8.4 s.

**Not yet, then:** the new-note button (step 2, built since: New note in the action menu), and the real vault (step 5). Notes reach the phone by copying them into Point's folder in Files.

## Step 2, writing (27 October 2026)

**Built:**
- **New Note:**
  - A button in home's bottom toolbar (first a round floating button; see below).
  - It makes an empty note at the vault's top level and opens it with the keyboard up.
  - It's also a quick action: press and hold the app icon (`Apps/iOS/Info.plist`; a scene delegate passes it to home, whether Point was running or not).
- **Naming:** leaving a new note names it from its first line, under a free name ("… 2" if taken), as on the Mac. An empty one is removed, but only if it saved and read back empty. A note left untitled when the app stopped is named or removed at the next launch.
- **Saving (`NoteSession`):** a second after typing stops, on leaving, and when the app goes to the background. It never writes over a change made elsewhere (a conflict copy instead). If a save fails, the banner says so, with Try Again, and the edits are kept as a draft (`NoteDrafts`), offered back with Restore or Discard when the note next opens.

**Found and fixed: typed words went missing.** The iPhone editor restyled inside the text system's own edit step, as the Mac's does. On iOS that threw off the keyboard's autocorrection and suggestions: "Workshop on service design / - Start with the problem…" was saved as "Workshop service / - start with, …". It now restyles just after each edit, and waits while the keyboard is composing. Typing in the Simulator now arrives exactly, styled as it's typed (bullets, checkboxes, bold).

**To watch for:** the first note opened after a launch takes a moment to appear (in a Debug build, at least): what looked like New Note failing was that. The quick action can only be tried on the phone itself.

**Changed after Mike tried it (27 October):**
- **Titles are visible.** Naming a note silently from its first line wasn't obvious. Every note now shows its title (its file name, as on the Mac) at the top, scrolling with the text, in a field that renames the note (`PhoneTextView.header`).
  - A new note opens with the cursor in an empty "Title", and Return goes on to the text.
  - A rename updates links to the note across the vault (`LinkUpdater`, as on the Mac), and its bookmarks (`ObsidianBookmarks.rename`, tested).
  - A name that's taken is refused with a message, and the title goes back.
  - A new note left without a title still takes its first line; an empty one is still removed.
  - Navigation follows the rename (`PhoneStore.currentID`): renamed while open, the note's screen had gone blank, as it looked the note up by its old name.
- **The system's bottom toolbar:** New Note on the left, search on the right (minimised to a button until tapped), in place of the floating button and the search field at the top.

## Home, reshaped (27 October 2026)

After Mike tried it, home became like the Notes app's list of folders:
- **The top:** a large "Notes" title, with Settings at the top right.
- **The note being worked on** was shown here, then removed (it read as a stray note): coming back to it is step 3's job, reopening it when the app opens the same day.
- **Bookmarks, Recent and Tags:** rows leading to pages of their own, with counts. On the Tags page, nested tags sit under their parents, and a tag leads to its notes.
- **Folders:** the vault's top-level folders. Each leads to a page of the folders inside it, then its notes.
- **Notes:** the notes at the vault's top level, the most recently edited or opened first.
- **The bottom toolbar:** Add (`plus`) on every page, a menu with New Note and New Folder (a folder goes where you are: the top level from home, or inside the folder whose page you're on). Search is on home, where it searches the whole vault.
- **Settings:** a sheet saying where the notes are and how many there are, and (since 4 November) the typography.
- **The note screen:** the text runs under the top bar, so the bar blurs what scrolls beneath it, as the system's bars do.

## Mike's notes, worked through (30 October 2026)

After Mike tried it. These change "What it leaves out": the app now has sorting, a search page with commands, and a properties editor. It's no longer two screens and a button. The real vault waits; Mike said not yet.

**The order:** lists and titles, then editing, then search, then properties, then the real vault.

**Built:**
- **Lists:** no "Folders" and "Notes" subheadings. Titles run to as many lines as they need. Notes sit under date headings (`NoteDateGroup`, brought across from `main` unchanged, with its tests).
- **Sorting:** Date Edited, Date Created or Title, one choice for every list, as on the Mac. Sorted by title there are no headings, and each note's date goes below its title. Recent keeps its own order, and it's the only list that opening a note changes; elsewhere the dates are the note's own.
- **The note's title:** as many lines as it needs (`TitleView`), at 24 pt, with the phone's H1 down to 22 pt to stay below it.
- **Formatting commands:** `MarkdownEditing`, the Mac's commands as plain text edits. `MarkdownEditingTests` runs each one through the Mac's editor and this code, from the same text and selection, and they must agree.
- **The bar above the keyboard (`FormatBar`):** links, tags, lists, indenting, headings and styles, scrolling sideways, with Hide Keyboard fixed at the right. While a `[[link` or `#tag` is being typed, suggestions take the tools' place.
- **The editor (`PhoneTextView`):** Return continues lists and quotes. The frontmatter can't be selected, typed in or deleted. A checkbox ticks on a tap. A link opens on a tap while reading; with the keyboard up, the tap places the cursor, so a link's text can be edited. A link to a note that doesn't exist makes it, as on the Mac. A link that isn't to a web page or email (`zoommtg:`, `shortcuts:`) asks first, as on the Mac, showing the address: the Mac names the app, but the phone can't without declaring every scheme it might meet. If no app takes it, an alert says so.
- **Around hidden Markdown (`HiddenMarkers`):** the Mac's rules, which `HiddenMarkersTests` holds to the Mac's results. The cursor never rests inside hidden markers, and skips code fences. Delete at the start of a heading, list item or quote removes the formatting, otherwise it takes visible text, and it won't join a line to a code fence. Deleting or typing over all of a formatted span's text takes its markers too.
- **Coming back:** the app reopens the note being worked on the same day, with the cursor where it was and the keyboard up, until going home or opening another note.
- **Search (`SearchScreen`):** a page of its own, from the bottom toolbar of every page, the note included. It opens with the field not focused, so its lists can be seen and picked from: Recent (opened on this phone, five at most, without the current note), Bookmarks, Linked (notes the current note links to, then notes linking to it, five at most, leaving out any already listed), Commands. Typing shows results in their place. From a note, the first result is "Find in …" with a count, as Safari's "On This Page": it goes back to the note and opens the system's find bar, also in the note's ⋯ menu. A note picked from search takes the search page's place, so Back goes to where search was opened from. This, not tabs, is how to switch notes.
- **Properties (`NoteHeader`, `PropertiesSheet`):** a line under the title sums them up ("5 properties · #work #plans") and opens the sheet, also in the ⋯ menu, for notes with none yet. Each value edits to suit its type, as on the Mac: fields, a switch, the system's date picker, tokens for lists and tags. Tap the icon to change the type, the name to rename, swipe to delete. Types are kept in `.obsidian/types.json`. A value nested under its key is left for the Mac.
- **Text size:** the note, its title and the properties line follow the phone's text size, and change as it does, without reopening. List indents grow with the text. The bar above the keyboard stops growing at Extra Extra Extra Large, its height being fixed, as the keyboard's own rows are.
- **Dark mode:** nothing needed changing. Every colour in the note follows the system, and changes with a note open.
- **Haptics:** a light tap on ticking a checkbox and on changing a bookmark.
- **VoiceOver:** the title and the note have names. The bar's buttons and the toolbars had them already.

**Share and Delete, in the note's ⋯ menu.** Share saves first, then offers the note's file in the system's share sheet. Delete asks, then moves the note, with its latest edits, to the vault's `.trash`, with its bookmark and the coming back into it. The move waits until the note's screen has gone, so nothing can write it back. Deleted Notes, at the bottom of home, lists the trash (see "Mike's fourth notes").

**Found and fixed: a long note went to the wrong place.** Only what's on screen is laid out when a note opens, so anywhere further down was an estimate. Coming back to a cursor 200,000 characters into a note showed Section 163 of what should have been 662, with the cursor off screen. The rest of the note is now laid out gradually after it opens, as on the Mac, and everything up to a place is laid out before going there (`placeCursor`, `scrollRangeToVisible`), which is how Find gets there too.

**Found and fixed: `---` saved as a dash.** Adding the first property to a note wrote `-—` in place of the frontmatter's fences. `replace(_:withText:)` punctuates what's inserted unless the view is the one focused, whatever its own smart-punctuation settings, so anything set from the sheet could change (quotes and `--` too). `applyAboveBody` now changes the text directly and does its own undo. Checkbox taps still use `replace`, and only ever insert a space or an `x`.

**Found and fixed: undo selected hidden markers.** Undoing a removed list marker left the `- ` selected, unseen, so the next key would have replaced it. A selection of only hidden text now collapses to a cursor after it.

**Decided (Mike):**
- Search opens without focus.
- Properties: a line under the title, opening a sheet to edit. In-place editing would put date pickers and tag fields inside the text view's header.

**Keeping `main` merging cleanly:** `main` is ahead on the Mac, with changes in `MarkdownTextView+Formatting.swift`, `MarkdownTextView.swift` and `PointLayoutManager.swift`. So the Mac's editor files aren't touched here: the iPhone's code is in new files, which repeats some of the Mac's logic for now. After merging, the Mac can move onto `MarkdownEditing`. `MarkdownEditing` and `LinkTarget` (iOS only, for now) are the pieces to fold together.

**Tried:** in the Simulator, on sample notes: every item above but the items marked below. `MarkdownEditingTests` passes.

**Not tried:** the iPhone itself; the keyboard's autocorrection and suggestions around Return; the Heading menu, indent buttons by tap, and the bar scrolling (their commands were run, not tapped); `#` suggestions on screen (tested as logic); dragging the cursor (the magnifier, or the space bar as a trackpad) past hidden markers, where nothing tells the editor a drag is under way, as the Mac's `stillSelecting` does. In the properties sheet: the date-and-time picker, a nested value, the repeated-key warning, tag suggestions. Haptics (the Simulator has none), and VoiceOver itself (labels were checked in the code). How the gradual layout feels while typing straight after opening the largest note, in a Release build. Sharing through to another app (the sheet opened with the right file); a delete that fails; putting a phone-deleted note back on the Mac.

**Still to do:**
- The Mac shades a link while the cursor is inside its end, so it's clear that typing goes on with the link. The phone has the stop but not the shading, and doesn't yet take a tap to the right of a link as after it.
- VoiceOver reads a note's raw Markdown, hidden markers and frontmatter included, and has no way to tick a checkbox or open a link.
- At the largest text sizes a bullet's dot stays small, being drawn at a fixed size in the shared layout manager. An inline `code` pill starting a wrapped line sticks out 2 points past the margin, as the tag pill did.
- With the keyboard down, a tap in the band between Add and Search does nothing: the toolbar takes it. With a hardware keyboard, the bar above the keyboard sits over the note's last lines.

## Mike's second notes (31 October 2026)

After trying the first draft, on `ios-second-draft`. One commit per step.

1. **Properties.** The sheet loses its groupings: white, with a divider between items. On the note, a pale grey button under the title, always there: "Add properties", or "3 properties" (no tags beside it). It opens the sheet, and Properties leaves the ⋯ menu.
2. **Explorer.** The search page becomes Explorer: it fades in over whatever's showing rather than being pushed, with the field focused and a white background. There's no Back: the system's X beside the field closes it, because it's already there while searching, and a second one at the top would only repeat it. Its button's icon is `map`. As it's no longer a page in the stack, closing it can't count as leaving the note it was opened from.
3. **Home.** Settings moves to the top left (and back to the top right, 4 November). Bookmarks, Recent and a new Notes row, which opens the notes at the vault's top level as a second page, with Sort; then folders; then the tags, as a section. The Tags page goes, and home is titled Point, so two pages aren't both called Notes.
4. **Keyboard tools.** The tools go in a Liquid Glass capsule that scrolls sideways, with Hide Keyboard apart from it at the right, on the highlight colour. Tag goes, along with Highlight, Strikethrough and Code. Heading levels stay in a menu; Bold, Italic and Quote stay one tap each, because a menu would make every use of them two. The link, list and indent tools stay: the note was about styles.
5. **Tags.** More padding around a tag's text, on the phone (the Mac's are unchanged): 8 points at the sides, 3 above and below. A tag wrapped to the start of a line used to have its pill cut off at the margin; `PhoneTextContainer` now starts such a line in from the margin, which costs nothing while typing (1.4 ms a keystroke at 272,000 characters, with or without it, in Release).

**Tried:** all five in the Simulator, in light mode, without a real iPhone. Both apps build, and the package tests pass.

**Not tried:** the iPhone itself, dark mode, the largest text sizes on the new button and bar, and a vault with many tags on home.

## Mike's third notes (1 November 2026)

- **Xcode.** "Imprint" was a stale `Imprint.xcodeproj` from before the rename, gitignored and still open in Xcode beside `Point.xcodeproj`. It's closed and in the Trash. Nothing in `project.yml` or the real project used the name.
- **Search.** Explorer is Search again, `magnifyingglass` and all, with its commands gone. Recent, Bookmarks and Linked stay. Opened from a note, the first result still finds the text in that note: that's a result with a count, not a command, though the find button at the top right does the same. The field and the menu are the system's own: `.searchable` on each page (outside the stack it shows only on the root), with `DefaultToolbarItem(kind: .search)`, a fixed spacer and the menu in the bottom bar (`PageBar`). Two home-made bars came first, and neither would do. A fixed-width toolbar item looked right on iOS 26.1 but went into a "…" overflow menu on iOS 27, which is what Mike saw in Xcode, so check on both. A `safeAreaBar` was wider than Apple's, moved when tapped, changed its icon's colour and weight, reloaded on every push, and sometimes wouldn't take typing. The system's field does none of this, and it's narrower than the page, with even margins. Search shows no title and no Settings (see "Search's animation"), and its X closes it.
- **Writing with a hardware keyboard.** The bar above the keyboard then sits at the bottom of the screen, on top of the search field and the menu, so the bottom bar hides while the body has the cursor (`isWriting`). The on-screen keyboard covers it anyway. The format bar's stacks ignore the safe area, which otherwise lifted the tools out of their capsule.
- **Actions.** The menu at the bottom right now depends on the page: `PageBar` takes its contents, home's pages giving theirs and `NoteScreen` its own, as only it has the session. On a tag's page, New Note starts with the tag as a property. If that note's left as it started, it goes, as an empty one does (`startingTexts`). All notes, Bookmarks and Recent offer what home does. The system puts a bottom menu's first item nearest the thumb, so New Note is at the bottom of the menu and Delete Note furthest away, at the top.
- **Move.** Move Note and Move Folder share `FolderPicker`, and use the Mac's `NoteFiles` and `LinkUpdater`. Moving a note can rewrite its own relative links in the background, so the note reloads after if it's not been edited since; without that, the next save would have made a conflict copy.
- **Templates.** Apply Template is a submenu, in the action menu and in the properties sheet. If the vault has none it's greyed out in the sheet, and the system leaves the empty submenu out of the action menu. As on the Mac, a template's properties merge and its body goes in at the cursor. It reads `templates.json`, so it needs the vault's Obsidian folder.
- **All notes.** It now lists every note, as its name says, not just the top level's. Mike renamed it after being told what it showed.
- **The note.** Bookmark and Find sit together at the top right, always visible, so the ⋯ menu has gone; Share is in the action menu. The title is 28 points, from 24.
- **Tags.** `number.sign.circle` at home; on a tag's page, a normal large title with the hash, as `#tag`.
- **Sort.** Sort is at the top right of home as well. Home has no notes of its own, so its folders and tags follow it: by name, or by the newest note inside each, as on the Mac, with nested tags staying under their parents. A folder's page sorts its subfolders the same way. Folder pickers stay by name.
- **Properties, again.** White with dividers, from the second notes, didn't look right. The sheet is back to the system's inset grouped list, with its background: the properties in one group, Add Property and Apply Template stacked in another. Every row's separator starts at the row's edge, as by default they started at a row's text. Names are bold and black. A wikilink, alone in a value or as a list item, shows as blue text without brackets and opens the note, closing the sheet first; a note that doesn't exist yet is created, as a link in the text does. Tapping beside a link edits it, as on the Mac. A token now removes only from its ×, so that a link's text can open it.
- **Hiding the keyboard.** The title sits inside the note's text view, so it inherits the format bar. The button only ever let go of the text view, so in the title it did nothing. It now ends all editing, then lets go of the text view, which is handed the cursor when the title gives it up. In the title the bar shows that button alone: the styles act on the text.
- **Row height.** Every single-line property is one height now, 50 points, whatever it holds: text, a switch, a date, or an empty date's "Set to Now". Each line has a fixed height set by the tallest control, the date picker, and the row's top and bottom insets are reduced to make up the system's usual height. It scales with text size. A list's name sits on a line of the same height.
- **Adding a property.** The alert with a blank field has gone. Add Property opens a page inside the sheet, with the names the vault uses, most used first, each with its type and how many notes have it, narrowed as you type. A name on the note already isn't offered, and typing one says so. A name differing only in case takes the vault's spelling. A new name has to be asked for, with its own row below the matches; its type is guessed from the name and can be changed from the row's icon. The names come from the search index, which now records each note's property names, and Obsidian's `types.json`. So the index's schema moved to 6, and both apps rebuild it once.
- **Search's stutter.** Opening Search misses frames in one stall of 90 to 150 ms as it starts, in the Simulator. It's the same with nothing of ours over the page, in Debug and in Release, so it's the system's field and keyboard, and keeping the list built beforehand made no difference. The one thing fixed is reading the note on the main thread as Search opens. Measure on a real iPhone before doing more.
- **Scrolled notes.** The one way found for a note to open scrolled is coming back: within the same day, relaunching the app reopens the last edited note with the keyboard up, moved so the cursor clears it. Opening from a list, a tag or Search lands at the top, keyboard or not.
- **A list's end.** The empty last line of a note has no text of its own, so the system lays it out as the line above, and setting the typing attributes doesn't change that. `caretRect` puts the cursor at the margin there.
- **Symbols.** `number.sign.circle` and `text.menu` arrived with iOS 27. On iOS 26.1, the Simulator's system, toolbars show the word "Actions" and the tag rows nothing. `symbol(_:or:)` falls back to `number.circle` and `line.3.horizontal`.

## Mike's fifth notes (4 November 2026)

- **Search opens at once.** It waited 0.2 s for the system to move the page before fading in. Its list is in the navigation stack's view now, over the pages and under the bars, so the move doesn't reach it, and it fades in as soon as Search starts. Closing is as before: a picture of the list fades out as the page fades in, once the bar is back. The list has a top margin for the clock of its own: in a view of its own, outside the view controllers, it has no safe area.
- **Search's first open** took over a second on Mike's iPhone 13. Two causes, in the Simulator's Time Profiler. iOS loads the keyboard the first time one's needed, which was most of the first open's 700 ms there: it's now loaded about a second after launch, out of sight, with a text field that's given focus and loses it at once (`KeyboardWarmUp`, only if nothing else has focus). And Search was the store's: opening it, and every keystroke, published from `PhoneStore`, which redrew every page showing the vault, home with its tags and folders among them, under Search. Search is an object of its own now (`PhoneSearch`), which only Search and the bar watch. In the Simulator, opening is now about 200 ms of work the first time, as every time after (it was 700 ms, then 230). On Mike's iPhone 13 (Debug build, Time Profiler), opening is about 210 ms of work the first time and 180 ms after, home isn't redrawn, and the warm-up takes about 0.2 s during launch. Mike: "much much faster".
- **No bar background after closing Search.** The system put the page's list back a third of a point off its top, and the bar showed its scrolled background. Search keeps where the list was and puts it back.
- **The share sheet** is presented straight away, by the note's window, not through a SwiftUI sheet: it came about 1.5 s after the menu closed, and now about 0.2 s.
- **Menus.** In the Simulator, with 4,000 notes, a menu opens in the system's own time (about 0.25 s for its animation), with 25 to 35 ms of Point's work first. Nothing of Point's is slow there. On the iPhone, a Debug build or Mike's larger vault may be: measure there, with a Release build. Sort now reads top to bottom as listed (`menuOrder(.fixed)`), as the action menu does.
- **Deleted Notes** is red, its title and its bin (`PlaceRow`'s `tint`).
- **Top Level,** the first of Folders on home, lists the notes in no folder (`Route.folder("")`, with no folders of its own: they're on home). Its actions are home's.
- **Search from a note.** A map beside Find in Note opens Search, as on the lists, with its recent notes and bookmarks; picking one opens it over the note, and the X goes back to the note. Search is in the note's page only while it's in use: anywhere else, the system put its field at the top of the note, and iOS can't hide a toolbar item. So, opening, the bar becomes the search field first, and Search starts about 0.25 s after the tap (on lists it's at once).

**Tried:** all of the above in the Simulator, iOS 27 (with 4,000 notes) and 26.1, frame by frame for Search.

## Launch cover (5 November 2026)

On opening, home used to show part of the list, or empty states, while the vault was read. Now:
- The launch screen (`UILaunchScreen` in `Apps/iOS/Info.plist`) is the app icon's eye in the middle, at 60 pt, on white, or black in dark mode. Both are in `Apps/iOS/Assets.xcassets`: `LaunchEye`, PNGs at 1x, 2x and 3x drawn from the three circles in `Resources/AppIcon.icon/Assets/eye.svg`, and `LaunchBackground`.
- iOS caches the launch screen and doesn't always redraw it when only the image changes, even after a reinstall. Changing the `UILaunchScreen` entries makes it redraw. To see the launch screen on its own, launch with `xcrun simctl launch --wait-for-debugger`.
- Home keeps the same eye over itself (`LaunchCover` in `PointPhoneApp.swift`) until `PhoneStore.isReady`, then fades it out over 0.3 s. It's centred on the whole screen, as the launch screen's is, so there's one eye throughout.
- `isReady` is set once the first scan and the tags and properties from the index have all arrived, so home appears complete. The tags are read while the scan runs, not after.
- On the iPhone 13 with 3,411 notes, home is ready 0.8–1.0 s after launch. In the Simulator, with the test vault, 0.25–0.5 s.

## Sentence case (5 November 2026)

Mike: Point's house style is sentence case, everywhere: "New note", not "New Note"; "Vault root", not "Vault Root". Proper nouns keep their capitals (Point, Markdown, Obsidian, Mac, Files). On the iPhone, every title, button, menu item, heading, alert and empty page follows it, and the icon's quick action too. In VaultKit, shared with the Mac, so are "Previous 7 days" and "Date & time". On the Mac, menu commands keep title case, the Mac's convention (the menu bar, context menus, the command palette, and the shortcut lists that name commands); everything else there is sentence case too: sheet titles, buttons, Settings, empty states, tooltips and labels.

## Search, Point's own (4 November 2026)

Mike: the search animation was "still kinda shit", and everything must be smooth and fast. Of the ways it could go (in the side-session notes), he chose Point's own field and Search.

- **No system search.** `.searchable` has gone from the iPhone app. With it, iOS moved the field from the bar to over the keyboard and took the bar out of the page's safe area as Search started and ended, moving the page; hiding that meant cuts and waits.
- **The bar's field** (`SearchCapsule`) is Point's own: a capsule of Liquid Glass with a magnifying glass and "Search", where the system's was, between Sort and the actions.
- **Search** (`SearchLayer`) goes over everything, the bars too, and nothing under it moves. Tapping the bar's field, Search's field opens out from it to the full width with an X beside it, and rises with the keyboard, while the page crossfades to Search's lists. It's focused 30 ms after it starts to open, so the fade, already under way, runs through the keyboard's start.
- **Closing** (the X, or picking a note): the keyboard goes down, the field goes back into the bar's, and Search fades out, all at once. What was typed is cleared.
- **From a note,** the map opens Search the same way, its field fading in at full width.
- **Mike's notes on the first go:**
  - The bar's field must look as it did. It's on the bar's own glass again, as the system's was, and matches it to a pixel, side by side with the old build.
  - There must be no background behind the bottom bar. A grey band had appeared there, because the field had its own glass. Now it's on the bar's glass, and the band has gone.
  - The fade into Search was rough. It now lasts 450 ms and starts at once, easing out, so the page fades as the field rises; a fade that started slowly left home showing under the rising field. The field's movement and the close are as they were.
- **Mike's notes on the second go:**
  - The bar's field must fill the bar, and look as it did. Checked against the old build side by side on home, Bookmarks and a folder: the same width, glass, colours and text, to a pixel. Its placeholder is regular weight; the bar made it semibold.
  - Search's field should look like the system's. It's now the old system field's size and place: 12 pt from the edges, from its X and from the keyboard, with the old field's placeholder grey and a larger X.
  - Opening looked wrong. It began 34 pt above the bar's field, so it jumped on the first frame; it starts exactly on it now. And SwiftUI animates on the main thread, which the keyboard's start holds up, so the fade and the field stopped part way and jumped on. Now the field is focused first, and Search opens once the keyboard is on its way (`keyboardWillShowNotification`): the bar stays still for that moment, then the field, the fade and the keyboard move together, every frame changing, in the Simulator.
  - Search's overlay no longer takes touches meant for the page under it.
  - **On the iPhone (iOS 27)** the bar's field hugged its text: on iOS 27 an item of Point's own in the bar is only as wide as its contents. It's given its width now, the window's less the bar's margins, buttons and gaps, as measured from the system's field on the phone (`SearchMotion.barFieldWidth`). On iOS 27 the system's field also has a black magnifying glass (as Find's has), a lighter placeholder and less room inside, and Point's fields follow suit there. Checked against the old build on the phone, and on iOS 26.1 in the Simulator: they match.
  - **Softer fades** (Mike: "pretty good", but softer, especially going out): 0.55 s in, easing out; 0.4 s out, easing in and out, with the field going back into the bar's over the same 0.4 s.
  - In the Simulator, since it was restarted, the keyboard disappears without sliding when it goes, for Find in a note too, so closing couldn't be judged there.
- **Gone:** the pictures of the page and of Search, fading the bars, and Search's own hosting controller (`SearchOverlay`, `PageOverSearch`).

**Measured** frame by frame in the Simulator on iOS 26.1 (iOS 27's Simulator runtime needs downloading again in Xcode's settings after the Mac's update). Opening (after the first notes), the first change is within about 85 ms of the Simulator's press, and it's one movement of about 400 ms to still, every frame changing, with no cut and no second field. Closing, it's one movement of about 380 ms, not two stages. Before: opening was 450 ms with a cut, a 50 ms freeze and two fields at once; closing was 430 ms in two stages.

**Tried:** opening and closing, typing and results, picking a result, the map in a note, on 26.1. Installed on the iPhone 13, **not tried there**. Not tried: iOS 27, dark mode, VoiceOver.

## Mike's sixth notes (4 November 2026)

- **Search on the iPhone.** About 150 of the 215 ms of work as Search opens is iOS bringing up the keyboard; Point's own part, Search's rows and its fade, is small. There's little more for Point to take out.
- **Home** is the home page's title, not Point.
- **Vault Root** is what Top Level was, on home, its page and the folder picker.
- **Sort's icon** is drawn at regular weight, not the bar's heavier one, as an image with its own weight (the bar ignores a font weight). It was centred within a point already: the arrows sit on a diagonal.
- **No "No Notes" at launch.** It showed for a moment before the vault had been read. Home waits for the first read now (`PhoneStore.hasScanned`).
- **Favourites,** below the top set on home: folders (Vault Root among them) and tags, on the highlight colour, in white, with the counts and chevrons in white at 60%. Long-press a folder or a tag, or use the action menu on its page, for Add to Favourites (or Remove). Edit, in the heading, puts them in order or takes them off: a long press is the menu, so dragging the rows themselves removed one, let go over Remove. Not there until something's added. Kept in the phone's defaults (`PhoneStore.favourites`), not the vault: Obsidian has nothing like it. A moved folder's favourite moves with it; a missing folder or tag isn't shown but is kept.

**Tried:** all of the above in the Simulator on iOS 27, launch on 26.1, Favourites in dark mode too.

## Mike's fourth notes (4 November 2026)

- **The bottom bar.** On a list that can be sorted (home, All notes, a folder, a tag), Sort is at the left, so it goes Sort, search, actions. Bookmarks and Recent have no Sort. Sort has left the top right. `PageBar` takes what goes at the left (`PageTool`).
- **In a note, Find replaces search.** The bottom bar is Find in Note at the left and the actions at the right, with no search field, and the find button at the top right has gone. Back goes to the lists. (Search came back beside Find, behind a map: see "Mike's fifth notes".)
- **Search's animation.** Recorded frame by frame in the Simulator, opening Search hid the navigation bar at once, without animating, so the page jumped up under Search, then stalled, then faded. Hiding the bar ourselves, animated, was worse (Mike: laggy, stuttering, white rectangles on closing). Whatever Point does, the system takes the bar out of the page's safe area as Search starts and puts it back as it closes, moving the page and Search by the bar's height. So neither is ever seen moving. Opening, the page goes at once and a picture of it, taken just before, fades out in its place; Search's list fades in at once, in place (see "Mike's fifth notes"). Closing, a picture of Search's list fades out while the page, hidden until the bar is back, fades in. The pictures sit in the navigation stack's view, under its bars, which don't move. The bar's contents (title, Back, Settings) fade with the page, through the bar's alpha, so Search has no Back: its X closes it. Search's list is in a hosting controller of its own, in the navigation stack's view, over the pages and under the bars (`SearchOverlay`). Two things made it worse and are gone: an animation's `delay` on the fade-in, which showed the page at once for a frame or two first, and turning the page's hit-testing and accessibility back on as Search closed, which did the same. The page ignores the keyboard's safe area, so it keeps its size and its rows stay drawn. Checked frame by frame on iOS 27 and 26.1: nothing moves, no flashes, no blank rows. The stall of 100 to 150 ms as the keyboard starts is the system's and stays (see "Search's stutter"). Measure on the iPhone.
- **Page titles** are the page's own (`pageTitle`): a large title at the top of the list, scrolling with it, with the system's small title fading in once it's scrolled away. The system's large title collapsed as Search started; a `largeTitle` item of the page's own crossfaded in place on going in and back, so "Point" and "All notes" overlapped. This one is part of the page, so it slides with it on push and back, and fades with it for Search.
- **Search's look.** The page's own grey background, with the lists grouped in white, as home's are. A snippet's line breaks are spaces now: they left a row's second line empty.
- **Voice.** The keyboard's dictation key works in the search field already. SwiftUI's `searchDictationBehavior`, which would put a microphone in the field, does nothing on iOS (it's for visionOS), so it's not used. A microphone in the field would need Point's own speech recognition, and the microphone permission. Mike decided the keyboard's key is enough.
- **Search that learns** was already in use on the phone: opens and picks are recorded, and results reranked (`PhoneStore`). Tried in the Simulator: after picking Workshop notes, the fourth result for "service", it came first for "serv".
- **Hiding the keyboard** is at the note's top right while writing (in the title too), on the highlight colour, not beside the format bar, whose tools now run the full width.
- **Folders** has its heading back on home, now that tags are there too.
- **Backlinks.** Beside the properties button under the title, "2 links" (none, and it's not there) opens a sheet of the notes linking here, each with its line, from the search index's `backlinks`, as the Mac's links panel. A note opens at its link to this one. Unlinked mentions are left for the Mac.
- **The action menu,** top to bottom: New Note; Move Note, Apply Template, Show Markdown, Bookmark, Share; Delete Note. The system turns a bottom bar's menu over, to put the first item nearest the thumb, which Mike found reversed, so every action menu keeps its order now (`menuOrder(.fixed)`). Bookmark has come from the top right. Show Markdown is the Mac's: every marker and the frontmatter shown, in a monospaced font, for every note until it's turned off or the app quits. The frontmatter can be edited as text then, and the properties button steps aside. `PhoneTextView.showsMarkdown`.

- **Settings** is at home's top right again.
- **Folders and Tags fold up** on home: tap the heading, which has a chevron at the end. Each stays folded, or open, next time.
- **Typography in Settings,** as on the Mac: the body's size and line height, with a sample, and each heading (shown in its own style, on a page of its own) with its size, weight and italic, and Restore Defaults. `Typography` from EditorKit, kept in `PhoneStore` and the phone's defaults; `PhoneTextView.typography` restyles an open note. The phone's defaults are its own (`PhoneTextView.standardTypography`: 17 pt, Heading 1 at 22), and the sizes are at the standard text size: a larger text size in iOS scales them all.
- **Deleted Notes** at the bottom of home lists the vault's `.trash`, the latest first, with when each went and its folder. Tap one, or swipe, to put it back where it was or delete it for good (asked first); the menu has Delete All. As on the Mac, notes Point deleted go for good after 30 days, and those found there (Obsidian's) stay until deleted; the phone now keeps its own records of when and where from. "Deleted Notes" is Mike's name for it; the Mac calls it Trash.

**Tried:** all of the above in the Simulator, on iOS 27 and 26.1, with a test vault (typography and Deleted Notes on iOS 27 only; Search, titles and folding frame by frame on both). Both bottom bars stay whole on both systems. The package tests pass.

**Not tried:** the iPhone itself, so how the search animation feels there; opening a long note at a backlink further down; dark mode.

## Catching up with the Mac (6 November 2026, branch `iphone-catchup`)

The Mac gained images, lists, Point's own kinds of property and dated titles on 6 November. The phone now has the first three, and the fourth is tried there.

- **Images in notes.** An image embedded alone on its line is drawn above it, as on the Mac: narrowed to the text, no taller than 360 points, with its name as a small caption under it. Vault images (downloaded from iCloud first, if need be) and web images (from the same cache as the Mac's, `WebImageCache`) both show; a note restyles once one arrives. Tapping an image, or its caption, opens it full screen in Quick Look. `PhoneTextView+Embeds`, `PhoneEmbeds`.
- **Lists.** A list note shows its notes under its title and buttons: how many, then each one's title, with the list's columns on a line under it ("Writer 3 · 10 Mar 2026"). Tap one to open it. Embedded in another note (`![[Reading list]]` alone on its line), a list shows its first 10, then "Show all 12", which opens the list note. The room for it is known before it's drawn: rows are one height. Queries never wait on the index: what a list last found shows at once, and it's asked again when the index has changed. Lists are read on the phone, not edited there: the filters, sort and columns are the Mac's. `PhoneListView`.
- **The properties sheet knows Point's kinds** (`.point/types.json`), as the Mac's strip does: a choice is a menu of its choices, a rating is stars to tap, a person is tokens of links, with the vault's people suggested while typing, and a link to a note is the note, with Change to pick another from its folder (searchable). The type menu lists Obsidian's types, then Point's kinds, and Edit choices (first, for a choice) opens a list to add, reorder and remove them. Changing a kind carries the value over, as the Mac does.
- **Hidden, as on the Mac:** a list's own `list-` properties, which show as the list, and the `title:` of a note Point named. Neither is counted on the properties button.
- **Dated titles, tried.** A new note is `2026-11-06-untitled.md` until it's titled, then `2026-11-06-questions-about-my-vault.md` with `title: "Questions: about my vault?"`. Retitling renames the file, keeping the day, and links follow: a label that was the old title becomes the new one; a label of its own stays.
  - **Found and fixed:** titling a note Point named wrote `title:` to the file but not to the open editor. The editor's next save found the file changed and put the note's text in a conflict copy, apart from its title. The title is now set in the editor's text and saved with the rest, and the rename finds it there.

**Tried:** all of the above in the Simulator (iOS 26.1), with a test vault: an image and an embedded list in one note, a list note of 12 books, a note with each kind, and a new note titled, written in and retitled with a link to it elsewhere.

**Not tried:** the iPhone itself, dark mode, web images on the phone, a vault image still in iCloud, a list of hundreds of notes. Titles sort as text (Book 10 before Book 2), on the Mac too.

## Home, simplified (decided and built 7 November 2026, branch `iphone-home`)

**Built:** the panel is three tiles (Folders, Tags, Bookmarks, each with its count) opening pages of their own (`HomePanel`, `FoldersScreen`, `TagsScreen`); stacked at the largest text sizes. Folders holds All notes, the vault root, the folders and Deleted notes, which used to be on home. Favourites stay, under the panel, when there are any. Recent is the 10 notes last opened on this phone, then Show all (the Recent page: opened or edited). The bar is New note (`plus`, blue glass), the search field and the actions (New folder). Search before typing shows recent searches (`SearchHistory.recentQueries`: the text typed when a result was picked, newest first, a search that starts a newer one shown once); tapping one runs it again.

**Tried:** in the Simulator (iOS 27), light and dark: each tile, the Folders and Tags pages, New note, a search picked and then offered again and rerun. **Not tried:** the iPhone itself, the largest text sizes, Mike's vault.

**Revised (7 November, branch `types-and-tidying`):** every list page keeps the blue New note, now at the bar's right after search (a note made from a folder goes in it; from a tag, it has the tag; its long press offers the kinds). Sort, on pages that list notes, and the actions menu (New folder, Move folder, Favourite; New note left it) moved to the top right; a page with no actions has no menu. The panel's tiles are 4pt apart and can each be turned off in Settings › Home; a fourth, Types, lists the vault's kinds, each opening its notes, and four tiles go two by two. Tried in the Simulator: home, Folders, All notes, Types and a kind, Settings. Beside the plus, the search field is as wide as the bar allows: 6pt wider and the system folded it into an overflow menu.

**As decided:**

From a conversation with Mike about keeping Point clear and focused. The phone is for taking notes (in meetings, workshops, on the way to work) and for browsing only when needed.

- **Top:** a compact panel of Folders, Tags and Bookmarks, the ways in for browsing.
- **Below it:** the 10 most recently viewed notes.
- **The search field stays.** Before typing, the search view shows only recent searches (search learning has them); recent notes are already on home, so they aren't repeated. Once you type, results show as now.
- **The sort button goes,** from home only.
- **Bottom left: Add,** a blue (tinted glass) `plus` that makes a new note in the vault's top level, which is Mike's inbox. A long press could offer a new meeting note (to try, not decided).
- **Inside folders,** the bottom bar stays as now: sort, search and actions.

## Home, tags and people (built 27–29 December 2026, branch `iphone-home-2`)

**Home:** recent notes, then Places: a plain list with counts, in the order of the Mac's sidebar, with the icons chosen there. Each place can be turned off; Bookmarks, Lists and Types are off until turned on. The folders for templates and attachments, and any holding nothing else, are hidden, as on the Mac (`SpecialFolders`). Tiles are optional, on a page of their own; Mike has removed his.

**Tags:** the list is a tree, and can be sorted (`TagSort`). A tag's page has the path above its title, each level a link, then its description, and the tags under it as chips, apart from its notes.

**People:** a page of everyone the notes name, by letter, and a page for each (`VaultPeople`).

**Smaller things:** icons are one weight, medium (`IconWeight`), but for those in the find bar, which Apple draws. The chips in related notes scroll with the list. "Join lines" has gone from the bar over the keyboard. "Show invisibles" isn't offered in reader mode.

**Tried:** in the Simulator, light and dark, and installed on Mike's iPhone on 29 December. **Not tried:** moving a folder that has a tile on home; tags nested with slashes.

**Left for later:**

- Home: Mike isn't convinced by it yet.
- Reader mode's menus aren't quite right. One idea: an Aa button in the top bar, with the reading actions together at the top of the menu.
- People worked out once for both apps: see [Refining Point](refining.md), under People. The Mac could use `SpecialFolders` too.
- A field to find a tag.

## Decided (27 October 2026)

1. **Bookmarks are Obsidian's** (`.obsidian/bookmarks.json`): the phone shows the notes in it, in its order, and bookmarking or reordering on the phone writes it back, keeping everything else in the file (folders, searches and headings Obsidian bookmarks too, which the phone doesn't show). The Mac can move to the same file later.
2. **New notes go to the vault's top level,** as on the Mac. They aren't linked from a daily note for now (the daily notes plugin is off).
3. **The app opens to home,** or back into the note being worked on (below). New Note is the round button, and the icon's quick action.
4. **Coming back into a note lasts the rest of the day:** until midnight, or until going home or opening another note.

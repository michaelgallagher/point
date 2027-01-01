# Folders and filters

*22 December 2026. Decided with Mike, after the collections trial. Branch `folders-and-filters`, from `collections`; nothing goes to `main`, or near the real vault, until it's been tried and judged right.*

Part of [the plan](../PLAN.md). Replaces part 1 (Collections) of [Collections and the margin](collections-and-margin.md), and its line that `created` and `updated` stop being properties. The margin, the widths, the chips and the palette there still stand.

## What the trial showed

- **Collections remade folders by other means.** On a copy of the real vault, 1% of notes were in more than one collection, and most collections were an old folder written out as metadata.
- **A folder is the one label a note can't be missing.** About a third of notes have no type, and a third no topic. With collections as the way in, a gap decides whether a note can be found; over folders, it only makes a filter less complete.
- **What collections do better is find things inside a big folder.** That's a filter, and a filter worth keeping is all a collection needs to be.
- **The sidebar isn't what's distinctive; recall is:** Point bringing back what's already known as a note is written.

## The shape

- **Folders say where a note lives.** Few, and broad.
- **Filters find things inside them.** At most three show above a folder's notes.
- **Saved filters** sit in the sidebar under the folder they were made in, or at the top level.

## The sidebar

- One list, no headings or dividers: Inbox, All notes, Recent, top-level saved filters, Tags, folders, Trash. Folders and tags unfold.
- **Inbox** is the vault's top level. New notes start there, and filing one takes it out.
- **A folder's icon** can be changed, with the picker made for collections.
- Under an unfolded folder: its subfolders, then its saved filters. A note can be dropped on a folder, not on a saved filter.
- **Show older:** a folder can fold its older notes away, as collections did.

## The filter row

- Up to three properties, each a menu of its values with counts, a search field when there are many, and the notes without one ("No topic").
- **Which three:** Point picks from properties many of the folder's notes have, with values that repeat and that split the list. Once picked, they stay until changed for that folder. The rest are behind ⋯.
- **No good candidates, no row.**
- **Filtering looks in the folders inside a folder too.** Unfiltered, its list is only its own notes.
- The filter field stays, for anything the row doesn't do.
- **Save** shows when a filter is on: a name (suggested) and where it goes. Every saved filter has the same icon (`text.page.badge.magnifyingglass`). Opened and changed, a saved filter offers Update or Save as new. A new note made in one starts with its values.

Kept in `.point/sidebar.json`, so it goes with the vault.

## Properties

- **Every property should help find a note, say something when it's read, or make a feature work.** Otherwise it goes.
- **As chips** under the title: see [Properties as chips](collections-and-margin.md#properties-as-chips).
- Point sets `updated` when a note that has it is edited. The file's own date can't stand in for it: syncing and changes to properties move that.
- Clips go straight to Sources, with the day in `created`. A clip with no `read` date is unread; there's no separate folder for them.

## The palette

From the recording of Rex: a compact panel under its button in the top bar; one field, then plain rows (name, keys, and a chevron where there's another step); a quiet footer with the main keys, Change Keybinding (⌘↩) among them. It keeps what [One palette](one-palette.md) does: notes and commands together, learning what's picked, actions on ⌘K.

## Recall

- **Read the list markers:** `- !` is an action and `- ?` a question. They're in far more meetings than to-do boxes are.
- Posts (sources and meetings on their topics) and weekly notes (the week's meetings, what isn't done): built 22 December, see [After the plan](#after-the-plan).

## Order

1. The working copy of the vault, reorganised (details kept privately). *Done 22 December, but for the work folder.*
2. Clips to Sources. *Built 22 December.*
3. The sidebar, folder icons, the filter row, saved filters. *Built 22 December.*
4. Recall's list markers. *Built 22 December: `- !`, `- ?` and `- ~`. They can't be ticked, so they're carried from the three newest meetings only.*
5. Properties as chips, and `updated` kept by Point. *Built 22 December. The type's template sets the order, and at most three missing ones are asked for: the date, lists, people and choices. `created`, `updated`, a repeated title and empty properties stay in the table (⌥⌘P).*
6. The palette. *Built 22 December: a compact panel under the note's bar, in its middle (no button: ⌘E), with a footer of keys and Change Keybinding (⌘↩). ⌘1 to ⌘4 still narrow it, and a menu in the field shows them. A start page keeps the roomier version. Not done: submenus beside the palette; a further step still replaces the list.*

Later: the iPhone; the look. The topic page isn't settled: another round on its header, its nested topics, the "…" menu, and the list of notes at the bottom. The topics list needs one too: with this much nesting, its levels need clearer typography and a better design.

## After the plan

- **Hand order.** The top level can be dragged into any order, but for Inbox (first) and Trash (last). It's `order` in `.point/sidebar.json`; a place it doesn't name follows the one it usually would.
- **Folding.** Each folder's cutoff for older notes is in Settings › Sidebar too, not only its right-click menu.
- **Bookmarks first** (29 December): a setting, off to start with (Settings › Sidebar, Note list). A folder lists its own bookmarked notes at its top, under Bookmarks, and not again below; one that would be folded away as older shows there too. With filters on, the bookmarks they leave stay there, those in the folders inside it too, as filtering looks in them (30 December; built, not yet tried by Mike; until then any filter put them back among the rest). Not while words are searched for, as the best matches come first. Not Inbox, nor, with no filter, bookmarks in the folders inside it. Mac only so far. Pinned notes would be a second way to do the same, so there are none.
- **How bookmarks look in the note list** (29 December; chosen from six sketches; built on the Mac, tried by Mike): `BookmarkLook`.
  - *Listed first:* a pale band behind them, as wide as the list, with a ribbon by the heading. The heading keeps the band's colour while it's held at the top. After Mike saw it, the dark band was made about half as strong, and the line under the held heading, which its colour had washed out, matches the one above.
  - *Anywhere else* (the setting off, words searched for, All notes, a tag): a ribbon at the end of the note's row, before its date if dates are beside. Not in the Bookmarks place, where every note is one.
  - *The note itself* (30 December; built on the Mac, for Mike to try): the same ribbon at the right-hand end of the title's row, in line with the properties box, for reading and Markdown too (`TitleBookmark`). It replaces the "Bookmarked" line under the properties, which took too much room. Clicking it removes the bookmark; on a note without one, an outline shows while the pointer's on the title's row, and adds it. Its room is always kept, so nothing moves. The iPhone keeps its pill.
  - *Orange,* not blue (selected and unread) or green (read, on the iPhone). Sketched and not chosen: a ribbon on every row, a grey panel, coloured titles, tiles.
- **A tag's page has two tables, as a list note's are** (29 December; chosen from four sketches, over a switch, folding headings and one mixed table). Tagged, then Mentions, each named in its bar with its count ("Tagged: 42 notes"), in black at the bar's own size; a larger heading was built and Mike didn't like it. No line over the bar, as the gap between the tables looked like an empty row; nor in a list note, to match, and its count is black too. The heading and the columns' names are held under the tabs as the page scrolls, until that table's past. "Tagged", not "Links", as a link is `[[a note]]`. Tags nested in it are chips with counts. Tagged shows ten notes at first, to keep the mentions near; a table with nothing in it isn't shown. Columns chosen are the same on every tag's page; the order is each page's own.
- **People in chips** are a first name and initial ("Sam L"), unless two people would be alike.
- **The margin** takes room only when the note has something for it.
- **Chips first, then search.** In two columns, the bar's filter button shows and hides the row of chips (kept for next time). A search icon after the chips opens the field under them, as ⇧⌘F does; Escape clears what's typed and leaves it (since 30 December). Going elsewhere closes it too.
- **A weekly note** has the type Weekly note, or Log (30 December; any record of a stretch of time: a day, a week, a review) and a name that says it's a week's (`WeeklyTodos.isWeekly`). Built, not yet tried by Mike.
- **A weekly note's margin** (`WeekRecall`) shows what the four weeks before left unticked, what came out of the week's meetings (to-dos, `!`, `?` and `~`, lines under a next-steps heading), and any of those meetings it doesn't link to. Whatever the note already has is left out, as a to-do or a plain bullet. So is what's ticked one week and back the next, as a template's to-dos are. A note made at the weekend is for the week ahead. A past week doesn't say what wasn't done before it.
- **A draft's or idea's margin** (`DraftRecall`, by `status`) shows only what's directly related, closest first, and says why under each: "Both mention sidebar, Mac, Obsidian". Two notes are close if they share enough words that are rare in the vault (`CloseNote`, tf-idf and cosine, on the search index); sources, being long, need a little more than notes. A source on a topic the draft names needs less, or nothing if at most ten sources have that topic. Published posts, reviews and what it links to are left out. Often there's nothing, and it shows nothing. A weeknote draft also has what was read that week.
  - *Tried first and dropped the same day:* everything on the draft's topics, by kind, the topics guessed from its text if it named none. A post on Point listed whatever was filed under Apple, Software or Teams (Mike: "no relationship at all").
- **Still open** counts a to-do as done if it's ticked anywhere in the newest week that has it: they're often planned at the top, then ticked under a day.
- **Last time goes by the title before the people** (`RecallLastTime`), as who comes changes. The same words count whatever the punctuation ("work in flight", "work-in-flight"); so does a title with all of the other's words that shares someone or a topic ("App design group", "Design group"), and it wins over the exact title if that's over six weeks older. The same people under another title aren't the same meeting unless both titles name them. Failing those, the meeting most like it from the last 90 days, under its own title; else nothing.
- **In a narrow window** (built 22 December):
  - The margin slides over the note from the right. The line under the chips opens it, or Show Margin. Escape, a click on the note or going to another note puts it away. It replaces the panel that slid up from the bottom, with its chips for each type.
  - A split goes one above the other when the notes are under 640 points wide (`stackedSplit` in `Widths`), and back side by side when there's room. Each way keeps its own divider place.
  - The line under the chips says what's most use first: last time, what's still open, then the rest.
  - The sidebar always shows beside the note, and the window widens for it. It used to slide over the note in a narrow window. That was dropped the same day: hiding the sidebar could make the window narrow, and it then came back in the other form.
- **In a split, each side has its own margin.** Showing it on one leaves the other alone, and a new side starts without it. A note on its own goes by the last choice made for one.
- **Topic suggestions** (`TopicSuggestion`, 22 December). A note with no topics is offered one or two beside `+ topics`, dashed with a sparkle. A click adds one, and nothing is written otherwise. Right-click has Don't Suggest for This Note, kept on this Mac only. Editing the topics lists up to four, less sure ones too.
  - *How:* the 12 notes most like it vote with their topics, by shared words (titles counting more), and a topic the note names gets a little extra. Only topics on three or more notes, and only for types where at least two in five notes have topics, so not daily or weekly notes or recipes.
  - *How often it's right,* with real notes' own topics hidden: 78% of those offered, for 45% of notes; 61% of those listed while editing. `TopicSuggestionsTests` measures it again on any vault.
  - Worked out as a note opens or its title changes, in the background, not as it's typed in: the chips would move the text.
  - *Not done:* notes with no properties at all. (The iPhone has them in its properties sheet: see step 6 in [the iPhone plan](iphone-catch-up.md).)
- **File names** (*until 1 January 2027: see [File names](file-names.md)*) are the title alone, as a slug (`a-over-b.md`). Meetings, weekly and daily notes start with their day, unless the title has one. A taken name gets `-2`. Existing notes keep their names.
- **The palette** opens a tenth of the way down the window, less in a short one.
- **The margin comes and goes** with a fade, the text sliding to its new place (laid out once, then moved, so a long note costs no more). It has no scroll bar, and doesn't scroll, when everything fits.

## Search in the notes list (23 December 2026)

- **Looks in titles, text and properties,** in the place shown, together with the filters: Meeting and "service design" finds meetings with both words. It had only looked in titles. Words can come in any order, each the start of a word; words in quotes are found together, in order (`FilterText.text`, `SearchIndex.match(for:)`).
- **Titles first:** notes with the words in their titles are under "In titles", the rest under "In text", each showing the words where they were found (`SearchIndex.snippet`). With only one sort, the list is headed by date as usual.
- **Suggestions go by the last few words together,** not only the last one, so "service design" and "line " (with a space) offer the topics they start. An exact name comes first. Since 30 December they show in the row of filters (below).
- **Searching finds notes first** (30 December; built on the Mac). The list of suggestions covered the top note found, and Escape was the only key out of the field, clearing things on the way.
  - **For plain words, suggestions take the place of the row of filters,** on one line, so they cover nothing: up to three, and only tags and values that at least two notes here share. (They were a list over the notes, with any value of any property, such as titles and sources only one note has. It opened on a click in the empty field too.)
  - **A list still opens while choosing a filter:** `#`, `@`, or a property and a colon (`status:`). ↓ goes into it, Return or Tab picks and closes it; ↑ from its top or Escape puts it away.
  - **Return or ↓ opens the first note found and moves to the list,** with what's typed left as it was. If the index has yet to answer and could change which note is first, it waits for it. Tab goes along the suggestions (Return picks one), then on to the notes.
  - **Escape cancels:** what's typed goes and the list has the keyboard, in one press. Chips stay; in the list, Escape clears those, as before.
  - **⇧⌘F from the field** puts the filters away. What's typed stays.
  - **One chip for each filter, and adding is done in its pop-out** (30 December, chosen from sketches; built, and tried by Mike but for the last small fixes: the line, and remembering all). The row has grey words (Status, Tags), and a blue chip in a word's place once something's picked: `#soup or #herbs ×`. Chips side by side always narrow each other, so "or" and "and" are only ever inside a chip. With too many names for a line: "Ines Vale or 3 others".
    - **The pop-out is as a note's tags are chosen:** what's picked at the top, each with a ×, then a line, and a field to add another, over the rest. Picking one always closes it, as one filter is much the commoner use; a × leaves it open, and Backspace in the empty field takes the last. Match any or all is there once two are picked, but not where no note has two (a status). All is remembered as values are taken away and added, until the last goes (it went back to any with one left, until Mike tried it).
    - **Every pop-out has the field,** however few its values, so all take the same keys. Tags are a flat list, the most used first, with the tag each is part of in grey.
    - **Tried first, the same day:** tick boxes with a "Pick several" switch (unclear); a chip for each value with "or" between them and a + after (the + looked like it joined the filters); outlines round the words not in use (three looks in one row, messy); "or…" in place of the + (wrong beside another property's, which narrows).
  - **Tags are one group however they're written.** `#soup` typed and `herbs` picked now mean either, as two of the same always did; they had meant both. And matching all works for tags again: since topics became tags, the choice was dropped as it was made.
  - **Return no longer keeps words as a chip** (it did from 22 December): typing more words narrows the same way. A saved filter can still have words, and a chip of words still offers Leave Out.
- **Not yet:** misspelt words, which the palette forgives. Each letter typed holds the app for about 35 to 100 ms on a vault of 3,600 notes, about as before: most of it is making the visible rows again.
- Inbox's count under its title was the whole vault's.

## Topics nested in topics (23 December 2026)

A note on Service maps has only that topic. That it's also on Design comes from a tree of topics, kept in `.point/topics.json` (`TopicTree`), not from the notes: theirs mostly say what a topic is related to.

- Filtering by a topic finds everything nested in it, in the filter row, saved filters and typed terms (`topics=Design`). Part of a name (`topics:design`) is still only that.
- The file is flat, a topic to an entry with what it's `partOf`, so two devices' changes to different topics are both kept. A topic is part of one other, or at the top level, never of itself.
- Renaming a topic, in Point or elsewhere, renames it in the tree.
- **In the sidebar:** the Topics folder's list is the tree, unfolding, then the topics that aren't in it (folded), then the folder's other notes. Topics are dragged onto the one they're part of, or moved from their menu. In a sidebar too narrow for a name and its count, the count goes.
- **A topic's page is its note.** Above the title is where it is in the tree; then its `description`, if it has one, its other properties and its own text; and below that, drawn rather than written in the file, the topics nested in it and its notes, in the table lists have (ten at first; sorted by any column). Changing where it is, nesting a topic in it and adding a description are in the note's "…" menu. A topic with no note has the same page, and its file (in the folder the Topic type goes in, with its type and dates) is made on the first save of anything written there.
- **One place each.** Topics could be part of two at first, but it was hard to follow on the page and harder to keep in order. A subject and the work it's done in are two topics on the note instead.
- **Only a topic or a project is a topic's page,** so an article or a trip with the same name isn't taken for it. A person's is a note of that type, or one that doesn't say what it is.
- **`description`** is a line under the title on any note that has one, and not a chip: it's a sentence, which a chip would cut short.
- **What's in the tree** is topics and projects. A note's folder is where it's kept, its type is what it is, and the tree is what other notes can be about: a project in a work folder can be in it.
- **People aren't topics.** The People folder's list is everyone named in `people`, `author` or `authors`, and each has a page as a topic does: the notes with them, by them and about them.
- **A note's `aliases`** are the same topic or person as its name.
- **Moving a topic takes its notes with it**, so every change to the tree says what it did, with an Undo, and nesting one that's already somewhere asks first. (On 23 December a topic with hundreds of notes ended up inside a small one, most likely by a click in the list of suggestions.)
- **A new topic**, in a note's Topics chip, is a step of its own that asks what it's part of. (In the full list of properties one can still be typed; it's then not in the tree until it's placed.)
- To come: the iPhone; a vault with no Topics folder, which has nowhere to show the tree; pages with no note, as results in the palette.

## Topics become tags (decided and built 24 December 2026, tried on a test copy)

Replaces "a topic's page is its note" and the jobs given to `topics` and tags above. Details for the real vault are kept privately.

- **Tags say what a note is about,** or what's to be done with it (under a top-level tag, such as Actions). **Wiki links connect** one note to another. Type says what a note is, and folder where it's kept.
- **The `topics` property becomes `tags`,** as `service-design`, with no spaces, and are shown as they're written everywhere: Point never makes a tag look nicer. Aliases, descriptions and the tree are kept in `.point`, not in the notes, so moving a tag changes no notes. Tags nested with a slash, in someone else's vault, can be read as nested.
- **A tag's page is generated:** where it is, its description, the tags nested in it, and its notes. Nothing is written on it. It needs no folder, so Tags replaces Topics in the sidebar.
- **Links in the text that pointed at a topic become tags** (`[[Service design]]` is `#service-design`), so `[[ ]]` is always a note and `#` always a tag. Links stay where the sentence means the document itself. (Decided 24 December; an earlier idea, links that opened a tag, is dropped.)
- **A tag in the properties says what the note is about; one in the text, that it comes up.** A tag's page lists the two apart, as Notes and "Mentioned in", and only the first are chips in the header. A regular meeting can mention ten teams.
- **People and projects stay notes.** A project can have a tag too, and its page shows the project's note first.
- **The header:** tags are chips; every other property is in a line of text, in the same order as the editing list. (Sketches of 24 December. The first version divided "facts" from "choices", which nobody else could have worked out.)
- **Order:** sketch the tag page and header; build it; change a test copy and check it; use it for some days; then the live vault, the Mac and the iPhone on one day.
- **A tag in the header has a ×,** as a tab does: on hover, over the end of the name, which fades out before it, so nothing moves. It takes the tag off that note, and ⌘Z puts it back. Every pill that can be taken off has the same one: people and lists in their pop-outs too, where it always showed (25 December).
- **Tags look like tags everywhere:** the header, the text, lists.
- **A tag icon, not a hash,** on the header's pills and a tag page's heading, as in the sidebar. A hash is only for a tag written in a note's text, where it's what was typed.
- **Add property suggests as you type** (25 December): the vault's names, most used first with how many notes have each, then the values other notes give it. A known name's type is shown, not asked for. A property the note has a value for can't be added over it.
- **Fields in the header's pop-outs have no focus ring,** as in the list's filters: the cursor is enough. Nor does the month to pick a date from.
- **The palette is centred on the window,** or with two notes side by side, on the one it's for.
- **A note can have the same name as a tag.** A link opens the note; the tag's page shows it first.
- **Point reads `tags` only.** `topics` is an ordinary property again, so a vault changes over in one go, on every device.
- **Built on the Mac:** the tag page (`TagPage`), the list of tags with "Not placed yet" at its foot, the header (`PropertyChipsRow`), and tags in filters, suggestions, recall, related notes, the palette and renaming. Renaming a tag changes the notes and the tree, with one Undo. The iPhone uses `tags` for recall and related notes; it has no tree or tag pages yet.
- **In code the tree is still `TopicTree`,** as `TagTree` is the list of slash-nested tags.

## A folder's template (28 December 2026, branch `folder-templates`)

A folder can say which template its plain new notes start from: right-click it, New Notes Start From; or Settings, Templates.

- **Kept** in `.point/sidebar.json` with the folder's icon (`"template": "Card template"`, the template's name). Folders inside it have the same one, unless they have their own, or None (`""`). The Mac sets it; the iPhone reads it. A version of Point from before this drops it if it changes that file.
- **Only plain new notes** made in the folder. A note of a type, one made from a template, a list's or a tag's new note, and a clip start as they did. A note already there, or moved in, is never changed.
- **Left just as it started,** the note is tidied away once its tab closes, as a blank one is; any change at all keeps it. (On the Mac this is only for a folder's template. The iPhone does it for a type's too.)
- **A template that's gone** gives a blank note, and shows as "not found" where it's chosen. Renaming a template doesn't update the folders that use it.
- **Checked** by `-PointFolderTemplateTest YES`, and `SidebarSettingsTests`.

# Lightness

*25 December 2026. Version 1 is the Mac app's look, in `main` since 26 December; what's left is under [Next](#next). Part of [the plan](../PLAN.md).*

**The goal** (Mike): a notes app that feels ultra-light but is secretly crazy powerful. Not at the cost of being annoying to use.

**The hard part:** properties and filters. They matter for managing notes, and they're the heaviest things on screen. They have to stay a click away without being on show.

## What Bike shows

Bike feels light, but it isn't more minimal: it has a title bar, a toolbar, a status bar and a sidebar. Measured from both windows:

| | Bike | Point, before |
|---|---|---|
| Space left of the page | 175 of 794 points (22%) | about 605 of 1,250 (48%), in two columns |
| Sidebar rows | 24 points | 32 (Comfortable) |
| Bars above the page | two, 64 in all | one, about 52 |
| Text | 14 points, line height 1.1 | 15 points, 1.3 (default) |
| Filled boxes | one selected row | search field, tab rail and tab, filter pills, tags, selected rows |

- **One text size,** nearly everywhere; bold and grey do the rest.
- **Quiet at the edges:** no counts, little colour.
- **Few filled boxes.**

macOS's own sidebar rows are 24, 32 or 40 points, with 32 the default. An ordinary list's are 24 at every setting.

## Version 1: the same shape, lighter

Built 25 December and settled by Mike on 26 December.

| Part | Before | Now |
|---|---|---|
| Rows for places, notes and tags | 32 | 28 (Compact: 24; its tags 27) |
| Top bar | standard | slim |
| Tabs | in a rail | in a rail |
| Places' icons and counts | blue, shown | the same |
| Filters not in use | grey pills | words |
| Filters in use | blue pills | chips |
| Folder above a note's title | shown | shown (hidden until 29 December) |
| Title | 24 points, going with the text | 18, set by itself |
| Text | 15 points, 1.3 | 14 points, 1.3 |
| Headings | 26, 18, then the text's size | 18, 16, then the text's size |
| Tags under the title | in pills | chips, on a line of their own |
| Tags in the text | in pills | chips |
| Bulleted items | dots | en dashes |
| Corners of controls and highlights | 5 to 9 points | 9 |
| A list note's bar and headings | 31 points, 12-point type | 32 points, as its rows are (they were 31); the top bar's 13-point type and line |

Settings still says the density, and the size of the text, title and headings, and the line height. Changing the text's size leaves the title and larger headings at the points they had. Sizes set before this look aren't used, but are kept.

**To compare,** in debug builds: **Debug › Lightness…** opens a panel with a control for each part, and **⌃⌥⌘L** switches to the look before and back. (Text and headings stay at the sizes in Settings.) ⌘+ and ⌘− scale type, and debug builds keep their own zoom; the panel says when a window isn't at 100%.

How it works: `LightLook` (`Apps/Mac/Lightness.swift`) holds the look, and sizes read `LightLook.now`. `LightLook.lighter` is the look Point has, and a release build always has it; `LightLook.today` is the one before, kept for debug builds to compare with.

## One shape

*From Mike's first look, 25 December.* Tags, filters and controls each had a shape of their own: pills in two styles, and corners of 5, 6, 7, 8 and 9 points. A list filter's drop-down was rounder (9) than the tabs and search field (8, or 6 in the slim bar). macOS mixes pills and rounded corners; Point needn't.

- **Rounded corners, never pills:** 9 points for controls and highlighted rows, 8 for chips, 7 for a tag in the text, 5 for marks on the text (they're not for clicking).
- **Four heights:** 28 for things to press and selected rows, 24 for a menu's rows, 20 for chips, 19 for marks in the text (at 14-point text; they scale with it). Anything within 4 points of one of these should be it.
- **One row lit in a menu,** shared by the pointer and the keyboard (`MenuHighlight.swift`). Each lit its own before, so two touched; that needed one highlight, not room between rows.
- **Marks in the text share one box** (`markSpan` in `PointLayoutManager.swift`): a highlighted item, a highlight, a tag and code. Each worked out its own before: 17, 18 and 19 tall, and a tag poked out of the item it was in.
- **Rows in menus: 24,** as macOS's own are (measured). Point's were 24 or 26, and open from the same bars. 28, to match the sidebar, was the first idea, but we can't change the system's, and a menu is for a quick pick. Corners of 8, on the field above them too. The palette's results stay at 26 or taller: a place to read, not a menu.
- **Two sizes of one shape:** what's in a bar, or a field, is 28 points tall, exactly a selected sidebar row, with corners of 9. (It was 26: near enough to look like a mistake.) What sits under it (chips, and the filters not in use, which become chips) is 20 tall with corners of 7: about as round for its height. (Filters were 22 until 28 December, when tags had become 20: beside each other in a list note, it looked like a mistake.) A list note's sort and columns buttons are between the two, at 24, as a menu's rows are: its bar is 32 tall. Its filters are the smaller size.
- **What's held under the top bar is 32 tall** (29 December): a month, year or letter in the notes list (24 in Compact), and a list note's bar and headings, which are as tall as its rows. The bar and headings were 40, as the top bar is, but that's tall for the window's buttons and the tabs; these label what's under them. All at 32, the lines under them meet across the panes. A list note's grow with its text; the notes list's don't, so they meet at the usual size (14).
- **Corners run side by side:** a box inside another has the outer one's corner, less the gap between them. macOS draws the window (16) and its drop-downs (about 19), so 9 comes from those: a button in the slim bar is 6 in from the window's edge, which would give 10, but macOS's own selected row beside it has about 8, so 9 sits between. A drop-down's field and rows have 8, and are 11 in. Point's own panels work outwards: the palette is 17 (9 + 8), the search suggestions 13 (8 + 5). (`Corners` in `Apps/Mac/Lightness.swift`. 6 was tried first, and looked wrong in both places.)
- **Text sits a point high in a highlight,** in tabs and in rows of words alone (notes, people): centred by its line's box, it reads low. A row with an icon or an arrow (folders, tags) stays in the middle, words and all: a shape off centre shows more. (`PaneTab.titleRaise`, used by both.)
- **One × for every chip** (`ChipRemove`): in the chip's blue, on more of that blue when pointed at, its corners (5) running along the chip's (8, 3 away). A chip pointed at gets bluer too. Never grey over blue: it looked drab. The words in a chip with no symbol before them are a point high, as a tab's are.
- **A chip is a tag, or a filter in use.** A filter is pale blue with a thin blue outline, over a list and in a list note. A tag is the same shape in a warm grey, under a title and in the text (27 December: both were blue, and looked alike).
- **A blue word is a link:** people, other notes.
- **A grey word is something to press:** a filter not in use, a menu. It's shaded when pointed at.

The iPhone needn't match: there, Liquid Glass and the system's shapes are right.

## Tags under the title

**Chips** (settled 26 December), always on a line of their own, so boxes and words don't wrap together. The other version was plain words, on the line with the date and people.

## Dashes for lists

*Mike's idea, 25 December.* A bulleted item is drawn with an en dash rather than a dot, in the grey that numbers have. Only how it's drawn: the file keeps its own marker (`-`, `*` or `+`). The dash sits where the dot did, so nothing moves, and the line under an item with others nested in it still meets its middle.

## Tabs in a slim bar

Tabs keep their rail, and are 28 points tall rather than 32. No rail, and words alone, were tried: they're in the panel, not in use.

## Taking things away

Hide first, delete later. Hidden so far: the shapes behind filters not in use. Whatever is missed in use goes back on.

**Back on:** the folder above a title (29 December). Mike missed knowing which folder a note is in. It stays above the title, not among the properties: it says where the note is, and isn't in the file.

**Filters are used a lot, so they stay.** What can change is how much they show when they're not in use. Ideas, none built:
- Show only the filters in use, with the rest behind the search field: click into it, and they appear.
- The search field itself appears only when asked for (⇧⌘F, or the bar's button), as the filters already do.

**Whole features that could go.** Not yet (Mike, 25 December): nothing here is to be removed for now. The test: hidden or barely used after two months of daily use, and something else does the job. Suggested: look at the list again in late January 2027.

| Feature | Instead | View |
|---|---|---|
| The one-column layout | two columns | **Gone, 29 December.** Every list and bar change was made twice for it. |
| The choices of where related notes show | the margin, opened by the line under the title | Go, keeping one place. (The margin itself stays: it's what that line opens.) |
| Types, properties, recent, lists and templates as places in the sidebar | the palette, filters | Go from the sidebar; the palette still finds them. |
| `list` blocks in a note | list notes; a link to one | Probably go. Keep reading them, so no note breaks. |
| Compact and comfortable | one height | Go, once the height's settled. |
| Word count, invisibles | the palette, when wanted | Go from settings and menus. |

To keep: filters, tags, people, coloured list items, list notes, tables, earlier versions, daily copies.

**Properties:** built as a card that folds into a line. See [Properties](properties.md).

## Doubted, so not next

- **A note as its own small window.** Mike is sceptical, though it may surprise us.
- **A sidebar that slides over the note and leaves.** Unlikely: a window that keeps still is calm, and this would be busier.

## Keep in mind

- **Calm isn't tightness** (Mike): it should feel clear, easy and airy too.
- **Calm** (Mike): the window not moving around is part of what's nice now. Hiding things until they're pointed at mustn't move anything else.

## Next

**To check**
- [ ] **Speed,** on a big vault: opening the app, switching notes, scrolling the lists. Not measured since this look went in, and any lag is a bug.
- [ ] **By eye:** Compact density, dark mode (hover colours most of all), the search suggestions, and the palette's pickers.

**To fix**
- [ ] A list note's table sometimes has an extra blank line under a one-line title. Older than this look.
- [ ] Sheets and the cards on a tag's page still have their old corners and sizes.

**To tidy, after a week or two of daily use**
- [ ] Take out the look before, the Lightness panel, and the options that lost (`LightLook.today` and its branches).

**After a big macOS update**
- Measure again what's matched to macOS 27's own: the corners of the window (16) and its drop-downs (19), the selected row's corner (about 8), and the 24-point rows in menus.

**Then** filters, from the ideas above.

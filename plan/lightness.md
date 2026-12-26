# Lightness

*25 December 2026. An exploration; version 1 went into `main` on 26 December. Part of [the plan](../PLAN.md).*

**The goal** (Mike): a notes app that feels ultra-light but is secretly crazy powerful. Not at the cost of being annoying to use.

**The hard part:** properties and filters. They matter for managing notes, and they're the heaviest things on screen. They have to stay a click away without being on show.

## What Bike shows

Bike feels light, but it isn't more minimal: it has a title bar, a toolbar, a status bar and a sidebar. Measured from both windows:

| | Bike | Point |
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

Built 25 December, in debug builds only. **Debug › Lightness…** opens a panel; **⌃⌥⌘L** switches between today's look and the lighter one, live, in every window. Each part has its own control, so it can be judged by itself.

| Part | Today | Lighter, to start from |
|---|---|---|
| Places' rows | 32 | 28 (24 to 36) |
| Notes' and tags' rows | 32 | 28 (24 to 36); 24 was tight |
| Places' icons | blue | grey |
| Counts beside places | shown | hidden |
| Top bar | standard | slim |
| Tabs | in a rail | plain, or words only |
| Filters not in use | grey pills | words |
| Folder above a note's title | shown | hidden |
| Title | 24 points | 19 |
| Text | from Settings | 15 points, 1.25 (now 1.3) |
| Headings | from Settings | 17, 15, then the text's size |
| Facts and tags | two lines, tags in pills | chips on a line of their own, or words (see below); each line 28 points from the next |
| Tags in the text | in pills | chips |
| Filters in use | blue pills | chips |
| Corners of controls and highlights | 5 to 9 points | 6 |
| A list note's bar and headings | 31 points, 12-point type | as the top bar: 40 points, 13-point type, its line |

How it works: `LightLook` (`Apps/Mac/Lightness.swift`) holds the look, and sizes read `LightLook.now`. `LightLook.lighter` is the look Point has, and a release build always has it; `LightLook.today` is the one before, kept for debug builds to compare with.

**Settled for `main`, 26 December:** 28-point rows, blue icons and counts, the slim bar with tabs in their rail, chips under the title, dashes, no folder above the title, an 18-point title over 14-point text at 1.3, with headings of 18 and 16, then the text's size. Settings still says the text's size, line height, headings and the density, and now the title's size too (changing the text's leaves the title and larger headings at the points they had); only what they start from changed. Sizes set before the lighter look aren't used, but are kept.

## One shape

*From Mike's first look, 25 December.* Tags, filters and controls each had a shape of their own: pills in two styles, and corners of 5, 6, 7, 8 and 9 points. A list filter's drop-down was rounder (9) than the tabs and search field (8, or 6 in the slim bar). macOS mixes pills and rounded corners; Point needn't.

- **Rounded corners, never pills:** 9 points for controls and highlighted rows, 8 for chips, 7 for a tag in the text, 5 for marks on the text (they're not for clicking).
- **Four heights:** 28 for things to press and selected rows, 24 for a menu's rows, 22 for chips, 19 for marks in the text (at 14-point text; they scale with it). Anything within 4 points of one of these should be it.
- **One row lit in a menu,** shared by the pointer and the keyboard (`MenuHighlight.swift`). Each lit its own before, so two touched; that needed one highlight, not room between rows.
- **Marks in the text share one box** (`markSpan` in `PointLayoutManager.swift`): a highlighted item, a highlight, a tag and code. Each worked out its own before: 17, 18 and 19 tall, and a tag poked out of the item it was in.
- **Rows in menus: 24,** as macOS's own are (measured). Point's were 24 or 26, and open from the same bars. 28, to match the sidebar, was the first idea, but we can't change the system's, and a menu is for a quick pick. Corners of 8, on the field above them too. The palette's results stay at 26 or taller: a place to read, not a menu.
- **Two sizes of one shape:** what's in a bar, or a field, is 28 points tall, exactly a selected sidebar row, with corners of 9. (It was 26: near enough to look like a mistake.) What sits under it (chips, and the filters not in use, which become chips) is 22 tall with corners of 8: about as round for its height. So a list note's sort and columns buttons are the bigger size, as that bar matches the top bar, and its filters the smaller.
- **Corners run side by side:** a box inside another has the outer one's corner, less the gap between them. macOS draws the window (16) and its drop-downs (about 19), so 9 comes from those: a button in the slim bar is 6 in from the window's edge, which would give 10, but macOS's own selected row beside it has about 8, so 9 sits between. A drop-down's field and rows have 8, and are 11 in. Point's own panels work outwards: the palette is 17 (9 + 8), the search suggestions 13 (8 + 5). (`Corners` in `Apps/Mac/Lightness.swift`. 6 was tried first, and looked wrong in both places.)
- **Text sits a point high in a highlight,** in tabs and in rows of words alone (notes, people): centred by its line's box, it reads low. A row with an icon or an arrow (folders, tags) stays in the middle, words and all: a shape off centre shows more. (`PaneTab.titleRaise`, used by both.)
- **One × for every chip** (`ChipRemove`): in the chip's blue, on more of that blue when pointed at, its corners (5) running along the chip's (8, 3 away). A chip pointed at gets bluer too. Never grey over blue: it looked drab. The words in a chip with no symbol before them are a point high, as a tab's are.
- **A chip is a tag, or a filter in use.** Pale blue with a thin blue outline, the same under a title, in the text, over a list, and in a list note's filters.
- **A blue word is a link:** people, other notes.
- **A grey word is something to press:** a filter not in use, a menu. It's shaded when pointed at.

The iPhone needn't match: there, Liquid Glass and the system's shapes are right.

Not changed yet: sheets and the tag page's cards. The 16 and 19 are measured from pictures on macOS 27, so check them again after a big macOS update.

## Tags under the title

Undecided (Mike, 25 December): a shape there may be more than it needs. Two versions to compare, in the panel:

- **Chips,** always on a line of their own, so boxes and words don't wrap together.
- **Words,** on the line with the date and people if they all fit, else on the next, together.

**Suggested: words.** Everything under the title is about the note, so a tag there needs no shape to say what it is. In the text and over a list it does.

**Judging type sizes:** ⌘+ and ⌘− scale them, and debug builds keep their own zoom. The panel says when a window isn't at 100%.

## Dashes for lists

*Mike's idea, 25 December.* A bulleted item is drawn with an en dash rather than a dot, in the grey that numbers have. Only how it's drawn: the file keeps its own marker (`-`, `*` or `+`). The dash sits where the dot did, so nothing moves, and the line under an item with others nested in it still meets its middle. "Lists" in the panel switches between the two.

## Tabs in a slim bar

The top bar is one row, so tabs don't need a bar of their own: they lose their rail, and get 28 points rather than 32. With one tab open, "words only" reads as an old-school window title. To find out: whether the current tab is clear enough without a box, and whether many tabs still work in a narrow window.

## Taking things away

Hide first, delete later. The lighter look starts with things hidden; whatever is missed in use goes back on. What isn't missed after a week can go for good.

**Filters are used a lot, so they stay.** What can change is how much they show when they're not in use. Ideas, none built:
- Show only the filters in use, with the rest behind the search field: click into it, and they appear.
- The search field itself appears only when asked for (⇧⌘F, or the bar's button), as the filters already do.

**Whole features that could go.** Not yet (Mike, 25 December): nothing here is to be removed for now. The test: hidden or barely used after two months of daily use, and something else does the job.

| Feature | Instead | View |
|---|---|---|
| The one-column layout | two columns | Go. Every list and bar change is made twice for it. |
| The choices of where related notes show | the margin, opened by the line under the title | Go, keeping one place. (The margin itself stays: it's what that line opens.) |
| Types, properties, recent, lists and templates as places in the sidebar | the palette, filters | Go from the sidebar; the palette still finds them. |
| `list` blocks in a note | list notes; a link to one | Probably go. Keep reading them, so no note breaks. |
| Compact and comfortable | one height | Go, once the height's settled. |
| Word count, invisibles | the palette, when wanted | Go from settings and menus. |

To keep: filters, tags, people, coloured list items, list notes, tables, earlier versions, daily copies.

**Properties,** likewise:
- One quiet line, as built.
- The line shows the date and people; the rest shows when the header is pointed at.

## Doubted, so not next

- **A note as its own small window.** Mike is sceptical, though it may surprise us.
- **A sidebar that slides over the note and leaves.** Unlikely: a window that keeps still is calm, and this would be busier.

## Keep in mind

- **Calm isn't tightness** (Mike): it should feel clear, easy and airy too.
- **Calm** (Mike): the window not moving around is part of what's nice now. Hiding things until they're pointed at mustn't move anything else.

## Next

1. Mike uses the lighter look for a day of real work, and notes what's better, worse or missed.
2. Settle the row heights, the tabs, and tags under the title; drop the options that lose. The Lightness panel stays until then.
3. Then filters and properties, from the ideas above.

# Doing more with metadata

*24 December 2026. Research and ideas. The rule for automating is agreed, and step 1 is built. Part of [the plan](../PLAN.md). Goes with [Designed views](designed-views.md), whose principles it keeps.*

**The question.** What can Point learn from [Datasette](https://datasette.io/)? Could it do more with notes' metadata, what could it automate, and what should be configurable?

**The answer.** Point already has Datasette's best-known idea: filters it picks by looking at the values. Three others are worth taking: facts worked out rather than typed, a page for each property, and filling gaps in bulk with a preview. SQL, charts and plugins aren't.

**What this rests on:** Datasette's documentation and release notes up to 1.0a49, Point's code, and counts from a copy of a real vault's index. Nothing was tried in either app. The counts are kept privately; only rates are given here.

## What Datasette does

| Datasette | Point now | Worth taking? |
|---|---|---|
| [Suggests facets](https://docs.datasette.io/en/latest/facets.html): columns with few, repeated values | `goodFilters` does, with stricter rules | Have it |
| Gives each suggestion 50 ms, and drops it if it's late | Suggestions are worked out in the background | Yes: a suggestion that's late isn't shown |
| [Column types](https://docs.datasette.io/en/latest/configuration.html) decide how a value is shown, checked and edited | `.point/types.json` | Have most of it |
| [Column statistics](https://docs.datasette.io/en/latest/changelog.html): how many are empty, how many differ, the most common | Settings › Properties: a name, a count and Rename | **Yes** |
| [Enrichments](https://enrichments.datasette.io/): work out a column for many rows at once | Suggestions, one note at a time | **Yes, with a preview** |
| Filters on related rows, and labels made from several columns | Conditions on a note's own properties and four facts: title, folder, created, edited | **Yes, as worked-out facts** |
| "Apply filters · 78 rows", before you apply | Counts beside each value | Yes, when saving a filter or filling in |
| The database is made from the source files, and can be made again | The index is outside the vault | Have it |
| SQL, charts, plugins, an API | None | No: they put the power in the settings |

## The rule for automating

1. **If Point can work it out, it doesn't write it.** Nothing goes stale, and the file stays clean.
2. **If it's certain, and follows from something you just did, Point writes it.** As it does with `read` and `updated`.
3. **If it's a guess, Point offers it.** As it does with tags. One click takes it; ignoring it costs nothing.
4. **Point never changes a value you gave,** and never changes many notes without showing them first, with one Undo.

No "when this happens, do that" rules for people to write. [Tana](https://outliner.tana.inc/docs/command-nodes) has them, and needs a guard against rules setting each other off, which turns its events off until the app is reloaded.

## Ideas, best first

### 1. Facts Point works out
Usable wherever a property is: filters, sorting, a list's columns. Never written in the note.

- **The day a note is about:** `date`, or else the day its file name starts with. Until step 1, only the open note was read this way: filters, lists and recall's search for earlier meetings missed any with no `date`. On the real vault the name fills nearly every gap.
- **Last met, and how many times,** for a person. "Who haven't I seen since October?"
- **Last mentioned,** for a tag or project: what's gone quiet.
- **Written in,** for a source: whether it has your own notes or highlights. The Sources view needs it.
- **Things still open,** for any note.

*How:* what comes from one note is stored as it's indexed; what depends on other notes is worked out when asked. Add them one at a time, each with somewhere to show.

### 2. A page for each property
Reached from the palette and from Settings › Properties. It answers "what have I got here?":
- how many notes have it, by type (whether to show how many don't is [still open](#still-open));
- its values, with counts and a faint bar for their share, each opening its notes;
- what looks odd: values used once, a value that isn't the property's type, a date that disagrees with the file name.

Rename and change type live here too, with merging two values. **It's somewhere to go, not something that nags:** no badges, no score.

### 3. People, offered from the title
A meeting with no `people` whose title names someone gets a dashed `+ Sam Lee`, as tags do. On the real vault, a full name in a meeting's title was also in its `people` 99% of the time. A first name alone only counts if one person has it.

**Next, from last time:** when a meeting repeats an earlier title, the same people were right 82% of the time, so offer them and don't fill them in. The last meeting's tags were right only 68% of the time; the tag suggestions already there do better (78%, measured differently).

### 4. Fill in, from a property's page
"Fill in 40 from their titles": a list of notes with the value each would get, any of which can be unticked, then one Undo. Notes keep their modified dates, as with renaming. It uses only the rules above, not a formula someone writes.

### 5. Types, set up in Point
See below.

## What should be configurable

| Level | What it can say | Now |
|---|---|---|
| A type | Icon, folder, templates, the detail under its titles, what marks it read, which properties it expects; later, its shape | `.point/kinds.json`, **edited by hand** |
| A property | Its type and choices, and **what it's for**: the day, the people, the stage, done | Its type and choices. Some code looks for the names `date` and `status` |
| A folder | Its filters, and when notes fold away | Built |
| Everything else | Nothing: no formulas, layouts or rules | |

- **An editor for types comes first.** Point's best use of metadata depends on a file only one person would think to edit.
- **What a property is for** is how someone whose vault says `attendees` or `stage` gets recall and the views without renaming anything. It only matters if Point is for other people, so it can wait for that decision.

## Not worth doing
- **Tidying up spellings.** Expected to matter, and doesn't: the real vault has almost no near-duplicate people, authors or tags.
- **Filling in a post's date when it's published.** They all have one.
- **Guessing the type of notes without one.** It's the largest gap, but hardly any look like a type that exists. That's the open question about a Reference type, not a job for automation.
- **Charts.** Perhaps one day a small count by month on a property's page.
- **Generated text for metadata,** until the plain rules above run out.

## Order
1. The day from the file name, in filters, lists, sorting and recall. **Built 24 December, for the Mac and iPhone; Mike to try.** It's in the index only. "Date is not set" still finds these notes, as it's about what the note says. Sorting by any property is also much faster (150 ms down to about 3 on 1,250 meetings).
2. People offered from the title. **Built 25 December, on the Mac; Mike to try.** Only for types of note that mostly have people, and only while a note has none. First names count when one person has them and they're written with a capital. Last time's people aren't offered yet.
3. Last met and written in. Meetings by date was built without them (28 December), so they're steps of their own: last met, now [people are worked out in one place](refining.md), written in with Sources in [Designed views](designed-views.md).
4. A property's page, then Fill in.
5. The editor for types.

**Every step stays instant** on a vault of 10,000 notes. Counting every value of every property took 9 ms on the real one.

## Decided
- **The rule for automating** (Mike, 24 December).

## Still open
- **Should a property's page show gaps?** Mike isn't sure. Nothing before step 4 depends on it. Suggested: no count of what's missing. Notes without the property are one plain row at the end of its values ("No people"), as in the filter row; and where Point can fill some in, it says so ("40 could be filled in from their titles", say).

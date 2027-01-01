# File names that match titles

Part of [the plan](../PLAN.md). Agreed with Mike and built 1 January 2027, for the Mac and iPhone, and merged the same day. Mike has tried it on the Mac, on a test vault, and it looks good. On the iPhone, it's for him to try.

From 6 November 2026 until then, Point named the files of new notes as slugs of their titles (`books-2027.md`). When `title:` was lost, the note showed the slug as its title. Slugs also read badly in Finder and in links.

## The rule

- **A note's file is named exactly as its title:** "Books - 2027" is `Books - 2027.md`, with no `title:` property.
- **`title:` always wins,** on every note, whoever named it. With no `title:`, the title is the file name. So older notes with a `title:` (clipped ones, mostly) show it in place of their file name: usually a fuller title, though some lose a date at the start. To keep the file name as the title, take the `title:` out.
- **It's for titles a file can't be named as** (one with a slash or a colon). Type the title at the top of the note, and Point adds the property and gives the file the nearest name it can have: "Plan: 2027" is `Plan 2027.md`. Or add `title:` by hand, which changes the title shown and leaves the file's name alone.
- **When it's no longer needed, it goes:** given a title the file can be named as, Point renames the file and takes `title:` out.
- **Links are plain** (`[[Books - 2027]]`), with a label only where the title isn't the file name. Renaming a note brings links that read as its old title into line; labels of your own stay.
- **Two notes with one title:** the second is `Books 2.md`, with `title: Books`. This holds across the vault, not only in one folder, as a link names a note without its folder, and `[[Books]]` mustn't mean two.
- **Meetings, logs, and daily and weekly notes** don't get their day in the file name. If the title has no day in it, Point fills in `date` when the note gets its title, or when one that had its day in its file name is retitled. A note given one of these types after it has a title isn't dated, as before.

## Details

- A note with no title yet is still `2026-11-10-untitled-213809.md`, shown as Untitled.
- A template's own text is never changed by naming it, and `{{title}}` in one isn't taken for a title.
- A conflict copy still shows "(conflict …)" after its title, though its text is left exactly as it was.
- Recall matches meetings by title rather than file name, so "Design group" and `Design group 2.md` are the same meeting.
- Every note's `title:` is read when the vault is, then remembered until its file changes. On a made-up vault of 10,000 notes on the Mac, the first reading adds about 0.2 s, in the background. Not yet timed on the iPhone.
- Point on the other device needs this version too: an older one goes on naming notes the old way, and shows a title like "Plan: 2027" as `Plan 2027`.

## Later, a separate job: notes already named as slugs

To be investigated, not scheduled. Notes Point named between 6 November 2026 and this change keep working as they are, with their `title:`. One is renamed the new way if you change its title.

- Find the notes whose names are slugs, with or without a day, leaving alone any named that way on purpose.
- Rename each to its title, and take out a `title:` that's no longer needed.
- Have links, their labels, bookmarks and images follow, and keep "last modified" dates.
- List any that would clash, and any whose `title:` is missing (the 30 December naming bug could lose it), for Mike to decide.
- Try it on a copy of the vault, show Mike the list of changes, and take a snapshot before the real one.

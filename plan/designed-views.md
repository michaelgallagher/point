# Designed views for each type of note

*23–24 December 2026. Ideas and a proposed order, to come back to. Updated 29 December: meetings by date is built, on the Mac; nothing else here is started. Topics and people come first, in [folders and filters](folders-and-filters.md). Part of [the plan](../PLAN.md).*

**The question.** How far is Point being made to suit one person, and could anyone else use it? Is it becoming opinionated about types of note, and is that the point of it? Should the views be something another person could configure?

## The idea
- Point is opinionated about how notes relate: topics are what notes are about, and nest; people are who you meet and who you read; everything else is a note, with a type if you want one. Topics and people gather their own notes, so nobody maintains an index.
- That may be what sets it apart: your notes organise themselves around what you think about and who you talk to, and stay plain Markdown files.
- Little of it is one person's. The topics, folders and templates are; the model would suit most people who meet, read and write for a living. It wouldn't suit someone after a task manager, a database or a blank canvas.
- The hard part for someone else is starting. The views pay off once topics and people are filled in, so Point would have to build that up from ordinary use: suggesting topics, noticing names, offering to tidy.

## Principles
1. **A view earns its own design** when the metadata is already there and it's asked the same question every time.
2. **Nothing breaks without the metadata.** A note missing a property still shows, in a sensible place.
3. **The view never asks to be filled in.** If it only works when a property is kept up to date, it's the wrong view.
4. **Few shapes, reused:** nested, A to Z, by date, by stage.
5. **Choosing, not configuring.** A type could pick a shape, as it already has an icon, a folder, templates and the detail under its titles (`.point/kinds.json`). How a shape looks is fixed. Saved filters, and lists in notes, cover the rest. Fully configurable views would put the power in the settings and make every view a little worse.
6. **Build in how notes work, not anyone's job.** "People you've met" passes; the teams at someone's work are just topics.

## The views, in the order suggested
| View | Shape | The question it answers | What it needs |
|---|---|---|---|
| Topics | nested | What do I know about this? | the topic tree |
| People | A to Z | What have we talked about? | `people`, `author` |
| Meetings | by date | What happened, and when? | `date`, `people` |
| Sources | by date, unread first | What should I read next, and what did I think of it? | `read`, `author`; whether you wrote in it, worked out from the text |
| Blog | by stage | What's close to done? | `status` |
| Projects | a topic page, latest notes and people first | Where had I got to? | gathered from its notes |
| Journal | a small month, and this day in other years | What was I doing then? | `date` |

- **Meetings:** grouped by day, with people under each title. The list can leave out the date and name it already shows; file names don't change.
- **Blog:** headings, not a board with columns, which needs width and invites moving cards about. Published by year; abandoned folded away.
- **Left as plain lists:** small folders (recipes, travel, personal), where a special view would be bloat, and a notebook of loose thinking, whose point is having no structure.

## Steps, after topics and people
1. Sketch Meetings, with the awkward cases: no people, no date, ten people, several in a day, a narrow window. **Sketched 25 December,** two ways, for Mike to choose: a heading for each day, or days down the side under months. Suggested: days down the side, as it's shorter and dates are easier to run an eye down. **Settled 28 December** as neither: months that stay at the top, with a little space between days. Days down the side were tried and dropped, as they repeated the title and took its room ([decisions](decisions.md)).
2. Build "by date" once, for Meetings, then reuse it for Sources. It has to stay instant with well over a thousand rows. **Built 28 December, on the Mac,** for every list with its dates in groups, not only Meetings. The iPhone keeps the old headings. Not started: Sources, unread first.
3. Sketch and build "by stage", for Blog.
4. Let a type choose its shape, once all four have proved themselves.
5. Then decide on Projects, Journal and the iPhone.

Use each for a week before starting the next.

## Risks
- **Too many special cases.** If a view needs a fifth shape, question the view first.
- **Shortened titles.** Search and links must still find the full name.
- **Tidying dressed up as design.** A view that only works after a clean-up isn't ready for anyone else.

## Open questions
1. ~~Is Meetings the right one to do next?~~ Yes, and it's built (28 December).
2. Is Point for other people one day? If so, watch one person with a messy vault for their first hour.

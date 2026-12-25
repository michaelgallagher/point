# Answers and actions, apart from their views

*25 December 2026, from a conversation on 22 December. Ideas only: nothing here is scheduled or started. Part of [the plan](../PLAN.md).*

**The idea.** What Point knows, and what it can do, shouldn't depend on where it's shown. An answer ("what's still open with Sam?") and an action ("move this note to Travel") would each be one thing with a name, which a view, the palette or another tool can use.

**Where it came from.** [Rex](https://www.youtube.com/watch?v=-lD7PGHfwZ0), a terminal app. Each of its panes is a block: something with a type, things it can do, and a place on screen kept separate from both. Its rule is that anything a person can do in the interface, a program can do too, by the same route.

## Ideas

### 1. Answers that can go anywhere
**Now:** the margin works out last time, what's still open and the related notes, and one view (`MarginList`) draws them in a fixed order.

**Instead:** each answer is a piece of its own: which notes it's for, what it found, and what a click does. The same piece could show in the margin, in a note, in a split or on the iPhone. A type could choose which ones its notes show.

A `list` block in a note already works this way, for one kind of answer (`BlockEmbed`). An answer placed in a note would need to be plain Markdown that reads sensibly elsewhere, as a `list` block is.

### 2. Actions with names
**Now:** a palette command is a label and some code to run (`PaletteCommand`). It has no lasting name of its own, so one whose label changes (Show or Hide Margin) needs a second name to be learned under (`learnedAs`). It can't say what it acts on. Separately, `DebugSnapshots.swift` has about 80 launch arguments for tests, many of them doing what a command does: open this note, split, type here.

**Instead:** one list of actions, each with a lasting name, what it acts on and what it needs to be told. The palette, menus, shortcuts and tests would all use it. Siri and Shortcuts could too, with the paid developer account.

This can come gradually, as each command is next changed.

### 3. A command that asks Point
A read-only `point` command, for use in a terminal and by Claude's skills. The weekly review and research skills work across the vault themselves, though Point has already worked out some of what they need. Three questions to start: last time, still open, and related notes.

Most of the logic is in IndexKit, which has no interface code. Some of the gathering is in the Mac app (`Connections`) and would need to move.

## How this fits the newer plans
- **[Metadata](metadata.md)** plans facts Point works out: last met, last mentioned, things still open. Those are answers too. Building them in IndexKit, not in a view, gets much of idea 1 for nothing.
- **[Designed views](designed-views.md)** has few shapes, chosen and not configured. The same should go for answers: a small fixed set, with no layout to arrange.
- **A tension:** Metadata turned down an API, along with SQL, charts and plugins, because they put the power in the settings. Idea 3 is a small API. The case for it is that it adds no settings and nothing to the interface, but that's for Mike to decide.

## What to leave alone
- **A server, a protocol or plugins.** Rex is general because it can't know what's in a pane. Point's strength is that it does know.
- **Notes made of blocks.** The file is the truth, and it's Markdown.
- **Other tools writing through Point,** for now. Reading is enough to find out whether this is useful.

## If it's picked up
1. Build the read-only command with its three questions.
2. Use it in the weekly review for two weeks.
3. If the answers are useful outside the margin, do idea 1, now knowing what shape they need. If they aren't, stop there.

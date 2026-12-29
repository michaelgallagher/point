# Point: working rules

A native Markdown notes app for Mac and iPhone. These are the rules that always apply. The reasons are in [plan/decisions.md](plan/decisions.md), and what's next is in [PLAN.md](PLAN.md): read the plan document for a piece of work before starting it.

This repository is public.

## What Point must always do

- **Be reliable, above all else.** Never lose or damage what someone wrote, and do the same thing every time. If being fast and being reliable conflict, reliable wins: never skip a save, a check or a conflict to save time. Then find a way to make it fast too, because reliable alone isn't good enough.
- **Keep the file as the truth.** Notes are plain `.md` files. Every byte the user didn't change stays as it was, frontmatter order and whitespace included.
- **Write well-formed Markdown,** as a person would by hand, valid at every keystroke: `**one bold run**`, never `**a** **b**`, no stray markers. Check the saved file, not only how it looks.
- **Never show Markdown** outside the raw view.
- **Never lag.** Any delay you can notice in typing, clicking or switching is a bug. Measure on a big generated vault, not a small one.
- **Keep the user's dates.** "Last modified" means the user changed the note. Point's own changes across the vault keep it (`NoteWriter.write(keepingDate:)`).
- **Put every action in the command palette.** Menus, buttons and shortcuts are other ways to it.
- **Use sentence case** in the interface ("New note"). Mac menu commands, and lists that name them, keep title case.
- **Support macOS 26 and iOS 26 only.** Don't add fallbacks for older systems.

## Privacy and safety

- Anything about the real vault (names, note titles, folders, counts) goes in `.claude/`, which git ignores. Never in `plan/`, code, comments or tests: make up examples.
- Try things on a copy of a vault, never the real one.

## Where to work

- **Make every code change in its own worktree,** never in the main folder: Mike, or another session, may be working there. `git worktree add -b <name> build/worktrees/<name>`, then run `xcodegen` in it.
- Before changing anything, run `git status`. Uncommitted changes you didn't make are someone else's: leave them alone.
- If files or commits you didn't make appear while you work, stop and say so before going on.
- Never commit or push unless Mike asks. Leave the work uncommitted in its worktree, and say where it is when you finish.

## Checking work

- `Point.xcodeproj` is generated: change `project.yml`, then run `xcodegen`.
- `scripts/check.sh` runs every package's tests and builds both apps, in about a minute. Run it before saying something is done.
- While working, name only what you need: `scripts/check.sh VaultKit mac`. The names are `packages`, `mac`, `ios` and each folder in `Packages`. Logs are in `build/check/logs`.
- For one test: `cd Packages/VaultKit && swift test --filter VaultWatcherTests`.
- For a bug, reproduce it before fixing it, with a failing test where a test can catch it, then try the same steps after. If it couldn't be reproduced, say so, and don't call it fixed.
- Never bring a test build to the front of the screen without asking. If a check needs the keyboard or a front window, say exactly what to try by hand.
- After a batch of Mac changes, leave the debug build open in the background on a test vault.

## Keeping the plan true

- When a decision changes, replace the old statement in `plan/decisions.md`, with the date and what it was if that still matters. Don't leave both.
- "Built" and "tried by Mike" are different. Say which, and leave a box unticked until Mike has tried it, if that's what its list says.
- If work is on a branch that isn't in `main`, say so plainly when you finish.

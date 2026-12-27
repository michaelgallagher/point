# Notes that shared a file ID (26 December 2026)

Part of [the plan](../PLAN.md).

**What happened:** some notes on the Mac never reached the iPhone, with no error. Each shared its *document ID* with another note. That's the number macOS gives a file iCloud keeps up with, and iCloud knows the file by it. Two files with one ID are one file to iCloud, so only one of them went to other devices, though the Mac said both were uploaded. No text was lost.

**Where they came from:** macOS hands an ID on by name. When a thread moves or deletes a file and then makes another with the name it had, the new file gets the old one's ID. That's for apps that save by replacing a file. But "Untitled" named, then another "Untitled" made, looks the same. IDs are given out in order, and in each clash the first note's was in its place and the next one made had it too. They all dated from before Point was used on the vault. Handing an ID on is reproduced (`FileIDsTests`); how both notes came to keep it is not (in tests, the first lost it).

**Point could have done it too:** it makes notes as untitled, then renames them.

**Built:**
- **`FileIDs.create`** makes every note and image Point adds to a vault, on a thread of its own, which has no last file to take an ID from. Anything new that makes files in a vault must use it, not `Data.write`.
- **The Mac looks for shared IDs** after each full read of the vault (about 0.1 s for 3,500 notes, in the background), the trash included (one there shared its ID with a note, so emptying the trash could have taken the note), as another app can still make them. It says which notes, in an alert.

**Putting one right:** clear the file's tracked flag, in place (`chflags`, taking off `UF_TRACKED`, 0x40), on the note iCloud has under the wrong name (`fileproviderctl evaluate <file>`: `displayName` differs from `filename`). iCloud gives it a new ID within seconds, as a new file. Its text, dates and the file itself don't change, and the other note keeps its ID. Never move, rename or delete either note first: iCloud may do it to the other. Where three share one, iCloud notices the second itself, and it's away for a few seconds while that's put right. Do one at a time, with a copy of the vault made first.

**Not done:** putting it right from the alert; the iPhone checking its notes against the Mac's.

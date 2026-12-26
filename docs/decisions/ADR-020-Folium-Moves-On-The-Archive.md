# ADR 020 · Two moves on the archive drive

**26 December 2026** · Under ADR 006, ADR 011, ADR 012 and ADR 018
**Status** · Dave decided what is wanted and confirmed both exceptions to the preservation rule. How it is done are working defaults that Dave has not reviewed.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Decided by Dave

26 December 2026: "I'd like a dedupe feature which retains the oldest version of identical pictures and moves duplicates into a folder that I can manually clean up myself." And: "I explicitly give you permission to have folium move duplicates to a dedicated folder. I also give permission to move photos out of the undated folder if a date is provided or discovered some other way."

Each exact change was restated to Dave and then confirmed:

| | Duplicates | Undated |
| --- | --- | --- |
| Which files | Pictures with identical bytes. No videos and no Live Photos | Files in the folder `Undated` of the archive drive. What belongs together, such as a RAW and its JPEG, moves together |
| Where to | The folder `Duplicates` on the same drive, under their old paths | The normal folder for the date, on the same drive |
| When | When Dave presses *Move* | At once for a date that Dave types. When Dave presses *Move* for a date that Folium found |
| What stays | The copy with the oldest file date. It is read again and compared before another one moves | |
| Always | Each file is checked before and after. Nothing is overwritten. Every move is logged and can be put back. Folium never deletes anything there. Sources are never touched | the same |

Everything else in the rule stands. This is no approval to run on a real drive.

## Defaults

### 1. One request that can move, and nothing else

- The storage gets one new request, `relocate(volume, from, to, revision)`. It is a rename on one drive that **fails if something has the new name**, and fails if the file at the old name does not have the size and date that were read. On macOS this is `renamex_np` with `RENAME_EXCL`. A drive format that cannot do it safely refuses, and Folium says so. It never copies and removes instead.
- There are only two kinds of moves, and their reverse. The type of the request can express nothing else: *aside* (`x/y.JPG` to `Duplicates/x/y.JPG`) and *dated* (`Undated/y.JPG` to `2019/2019-07-04/y.JPG`), each with a number if the name is taken.
- **The guard learns the request first**, in a change of its own for Dave to review. Its host refuses a move unless: the kind of the path fits, a person approved exactly this file in this run, the content was read in full after the approval, for *aside* a second file with the same bytes outside `Duplicates` was read in full after the approval and is still there, and nothing has the new name. After every case it compares the drive before and after: the same contents, the same number of files.

### 2. The log comes before the move

- A table `moves` gets a row in the state *planned* before anything happens: the drive, both paths, the content, the kind, the reason (which copy stays, or which date and where it is from), and the time. Then the file is renamed, then read back in full at its new place, then the row becomes *moved* in the same transaction that changes what the catalog knows of the copy.
- **If Folium stops in between**, the next look at the drive settles each planned row by what is there: only the old file, so nothing happened. Only the new one, so it is read and then counts as moved. Both or neither, so it needs attention and nothing is done.
- *Put back* is a move of its own with its own row. It works while the file still is where Folium put it and has the same content, and nothing has the old name. Otherwise it says why not.
- A reading after the move that does not match stops all further moves and is shown. Nothing is tried to repair it.

### 3. Duplicates

**Which ones are offered.** Folium knows the content of each file on the drive (ADR 018). Two or more files with the same content are a group if they are pictures: images or RAW. Left out, and counted with the reason:

- a picture that is part of a Live Photo, or that has a video of the same name beside it
- a file that has settings or voice notes beside it that would stay behind alone
- files inside the library of another program, and files that were not read since the last look
- files that are in `Duplicates` already

**Which one stays.** The one with the oldest file date. If dates are equal: the one in a folder with its capture date, then the shortest path, then the alphabet. The page shows which one stays and each one that moves, with their folders and dates. A group can be taken out of the list, and that is remembered.

**The page.** *Archive status* gets a line *Identical pictures*, with the number of files and the space they take, and *Show* opens the list. *Move to Duplicates* says how many files it moves. The approval is for exactly the files on the list at that moment, and it is not stored: after a restart Folium asks again. Moving goes on in the background, one file at a time, and *Stop* works between two files. An import goes first.

**For each file, in this order**: the drive is the archive and no question about it is open. The copy that stays is read in full and has the content. The file that moves is read in full and has the content. The row is written. The file is renamed. It is read in full again.

**What counts afterwards.** A file in `Duplicates` that is identical to a file outside is a *duplicate*. It is in no count of copies, no warning uses it as a second copy, and it raises no question when it is gone, because Dave is meant to clean that folder. If the file outside is gone and the one in `Duplicates` is still there, that one counts as the copy again, and *Archive status* offers to put it back. So Folium does not bring back what Dave cleaned up, and never says that nothing is left while something is.

The same rule applies to a folder with that name that Dave made: what is only in there counts as a copy, as today.

### 4. Out of Undated

**A date that Dave types.** The inspector offers *Add date* for a photo or video without one, also for several at once. A day is needed, the time is optional. The date is stored in the catalog as Dave's, beside what the file says, and can be changed. It never goes into a file. If the file lies in `Undated` on the archive, it moves at once, or as soon as the drive is there.

**A date that Folium found.** From two places only: the date that Google Photos kept beside a file of its export, and a file name that has a full date in one of the common forms (`IMG_20190704_153012`, `2019-07-04 15.30.12`, `Screenshot_2019-07-04-…`, `IMG-20190704-WA0001`). A date before 1990 or in the future is no date. Each photo shows where its date is from. The page *Undated* lists them, each can be changed or left out, and *Use these dates and move* does both for the ones on the list.

**What moves together**: all files in `Undated` that belong to the photo, and settings that lie beside them. They get the same number if one of the names is taken, so that they still belong together. If one of them cannot move, none does.

**Until the drive is there**, the new date shows in the Catalog, and the file is counted as *waits to be moved*.

**If Dave changes a typed date later**, the file is not moved a second time, because it is no longer in `Undated`. *Put back* and typing again does it.

### 5. What else sees the moves

- A look at the drive finds a moved file at its new place. It knows it from the log, so nothing is read twice and nothing is lost.
- The question about more than 20 lost files never counts files that Folium moved.
- If a source or a card brings the same photo again, it is archived already.
- Lightroom and other programs lose track of a moved file. The page says so before the first move.

## Not decided here

- Duplicates of videos and Live Photos. Similar pictures that are not identical.
- Moving files between date folders, or renaming anything.
- Which real drive formats can do it. exFAT may not. That is measured before any real drive.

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

A challenge to the first version of this design found 13 weak points that had to be settled before any code. They are settled below.

### 1. One request that can move, and nothing else

- The storage gets one new request, `relocate`. It renames a file on one drive and **fails if something has the new name**. On macOS this is `renamex_np` with `RENAME_EXCL`. Folium never copies and removes instead.
- It knows two kinds of moves and their reverse: *aside* (`x/y.JPG` to `Duplicates/x/y.JPG`) and *dated* (`Undated/y.JPG` to `2019/2019-07-04/y.JPG`), each with a number if the name is taken. For *aside* it is also told which file stays, and refuses unless both are ordinary files and **not the same file under two names**. Links are never followed, neither here nor when the drive is listed.
- **A drive format is accepted only if it renames exclusively and keeps a journal**: APFS and HFS+. On exFAT an interrupted rename can damage the entry of a file. There the pages say that moves are not possible, before they show any list.
- Between the check of a file and its rename another program can still replace it. No file system offers both in one step. So the check afterwards is what counts (part 2).
- **The guard learns the request first**, in a change of its own. Its host refuses a move unless the paths fit the kind, a person approved exactly this file with this content on this drive, and it was read in full after that. For *aside* the file that stays must have been read in full too, have the same bytes, be no newer, lie outside `Duplicates`, and be another file. One reading of it is good for one move. Only pictures can be set aside, and none with a video of the same name beside it. For *dated* the folder must fit the approved date. The scenarios compare the drive before and after: the same contents, the same number of files. A Claude that did not write this change found five gaps in its first version. All are closed. `guard/boundaries.py` forbids every rename outside the one file that will hold it.

### 2. Each move

**When.** Only after a look at the drive has ended and no question about it is open, never during a list, a background reading or an import. An import goes first. While the drive is listed for *Scan the archive*, no move begins, and while files move, *Scan* says so and does nothing.

**How long a request lasts.** Until it is done or stopped, while Folium stays open: also if the drive leaves, or a question about it comes first. If its date is changed, taken back or refused meanwhile, a file does not go to the old day. The page says what it waits for, *Stop* forgets it, and nothing else can be asked for meanwhile. *Stop* also holds typed dates: they stay known, and wait for *Move*.

**In this order:**

1. All files of a group are checked: the size and date on the list, their content, read in full, and all new names. If anything differs, the group is left as it is and named.
2. All moves of the group are written into the table `moves` in the state *planned*: drive, both paths, content, reason, time.
3. Each file is renamed and flushed to the drive. Then it is read in full from the drive at its new place. For *aside* the file that stays is looked at again, and read again in full before the next file of the same group moves. After an interruption it is read once more too, before anything says that it is there.
4. In one transaction the row becomes *moved* and the catalog follows: the known copy gets its new path and stays the same copy, so that settings that come later still find their photo. The old path counts as empty.

**If Folium or the drive stops in between**, the next look settles each planned row before anything else happens. A group is planned only after all of its files were read, so **a group that was begun is finished**, also after a restart, because half a photo at each place is worse than either. The file is at the old place: it is checked again and then moved. It is at the new place: it is read, and then it is moved. Both or neither: nothing is done, and its content is read anew. If something gets in the way after some files of a group have moved, the page says that the photo was parted, and *Put back* joins it again. A file that turned out to be different is no copy of anything until it has been read. Groups that were not begun are forgotten after a restart, and Folium asks again. If a drive forgets a rename that was not written yet, the file is back at its old place, and the list offers it again.

**If the content after a move is not the one that was checked**, all moves stop. The file is named as *not a duplicate, do not remove it*, and Folium does not put it back, because nobody knows any more what it is. The next *Move* starts anew.

***Put back*** is a move with its own row and the same checks. It works while the file is where Folium put it, with the same content, and its old name is free. Otherwise it says why not. *Put back* for one photo also means that its files are to stay there: the next *Move* for everything leaves them out, until Dave offers them again. *Put the last … back* takes back everything that was asked for at once, and then it is offered as before. Each move is stored with the number of its request, so the request before that is next. A move or a date ends the list of *Undo*, so that *Undo* never takes back an older change instead.

### 3. Duplicates

**Which ones are offered.** Files with the same content are a group if they are images or RAW and their content is known at their present size and date. Left out, and counted with the reason:

- a picture that is part of a Live Photo, or has a video of the same name beside it, whatever the capitals
- a file with settings or voice notes beside it, which would stay behind alone
- a RAW and its JPEG that would end up in two folders
- names that Folium cannot write, and paths that would be too long
- files in the libraries of other programs, and files that are in `Duplicates` already

**Which one stays.** The one with the oldest modification date on the drive. A file whose date nobody has seen has no date and never wins by it. If dates are equal: the one in the folder of its capture date, then the shortest path, then the alphabet. The page shows both folders and dates for each, with the time if the days are the same, and says so if the dates do not decide. *Keep all* leaves the copies of a photo where they are, and that is remembered.

**The approval.** *Move to Duplicates* says how many files it moves, and covers exactly the files on the list at that moment. A long list shows 200 photos, and more with each click. The button covers and counts all of them. It is not stored. After a restart Folium asks again. *Stop* works between two groups.

**A file in `Duplicates` never counts as a copy, for any purpose.** It is in no count, no warning uses it as a second copy, and it never makes a photo *already archived*. Its absence raises no question, because Dave is meant to clean that folder. It does not answer for a file that was lost outside either.

- If nothing with its content is left outside, Folium says **Only in Duplicates. Put it back.** An import or a connected source writes a new copy outside.
- **Before Dave cleans up**, the page says for how many files in there an identical file outside was read within the last day, and names those that are the only ones, and those that it has not read or cannot read. It never says *all* while there are any. Opening the page has the others read again, behind everything else. It never says that the folder is safe to empty.
- This holds for a folder of that name that was there before Folium, too. Photos that are only in there are shown, and say so.

### 4. Out of Undated

**A date that Dave types.** The inspector offers *Add date* for a photo or video without one, also for several at once. A day is needed, the time is optional. A day without a time is stored as such, shows no time, and never makes two files one photo. The date is stored in the catalog as Dave's, beside what the file says. It never goes into a file. It stays, also if a copy with another date in it turns up later. It can be taken back: then the photo has no date again, and its files stay where they are. A photo of which only the day is known is neither in nor out of an album for a time of day. A date can be changed as long as the file itself says none, with or without a time. Before anything happens the dialog says how many files will move, or why they stay. A photo whose file says when it was taken offers no *Add date*.

**Typing it is one request to move exactly these files to that date.** It is stored, so that it survives until the drive is there, also after a restart. The move uses it up. A file that Dave put back stays in `Undated`, whatever its date. The page shows that date as left out, and *Move* takes the photo again only if Dave says so. Typing another date is a new request. For a photo outside `Undated` the date changes the catalog alone, and its file stays where it is.

**A date that Folium found.** The page *Undated* lists every file in the folder for which it knows a date, says where it is from, and waits for *Move*:

| Where from | What the page says |
| --- | --- |
| Another copy of the same file, or a type that Folium could not read before | The date in the file |
| A camera's file name, such as `IMG_20190704_153012` | From the name |
| `IMG-20190704-WA0001` | From the name. WhatsApp writes the day on which it sent or received the picture |

Google Photos has a date in its export, in UTC. It comes with the first real Google source. A date in a name before 1990 or in the future is no date. A typed day or one in the file can be older, as for scans of prints. A date from a name can be changed or left out. One from the file can be left out.

**What moves together.** Files that are one photo in the Catalog, or that had the same folder and the same name in one import from a card or in one source at the same time, and the settings beside them. A camera uses its card and its names again, so an older photo with the same name is another photo. A RAW and a JPEG that only share a name in `Undated` may be from two cameras. Each has its own line, which names the other, and Dave gives both the same date if they belong together.

**The new names.** The photo gets the first free name that no settings of another photo have (ADR 019). Settings follow that name, so they never look like those of another photo.

### 5. What else sees the moves

- The absence of a file from its **old** place after a logged move is no loss. Its absence from the new place is one, and it counts for the question about more than 20 lost files, except in `Duplicates`.
- A catalog that was restored from before the moves does not know them. It may ask about many lost files until it has read them at their new places.
- Lightroom and other programs lose track of a moved file. The page says so before the first move.

## What this means for you

| When | Folium does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| An older copy lies in a folder of your own, and the newer one in the folder of its date | Keeps the one in your folder and moves the dated one | The folder of the date no longer holds that picture. The Catalog shows it as before | Put back |
| You copied files between drives, so that all dates are the day of copying | Goes by the folder, and then by the shortest path | The one that stays may not be the first one you ever had. They are identical | Put back |
| You empty `Duplicates` | Notices nothing and asks nothing | Those files are gone. What the page named as the only one is gone for good | **No** |
| A photo lies in a folder of its own inside `Undated`, such as `Undated/Grandma` | Says so in the list, and moves it to the folder of its day | The word stays only in the record of the move | Put back |
| The folder of the day has an identical file already | Moves the photo beside it, with a number | *Identical pictures* then offers the newer of the two | Put back |
| Your drive is formatted as exFAT | Offers no moves | Duplicates and undated files stay where they are | Only with another format |
| You type a wrong date | Moves the file to that day | *Put back* the file and then change its date: it moves to the right day. A change of the date alone leaves the file where it is | Yes, both |

## How it looks

*Archive status* has a line for each of the two pages, but only if there is something to show, so that nobody has to wonder on a tidy drive. Both pages list photos, not files: the RAW and the JPEG of a photo are one line. They stay readable while the drive is away. The inspector says *In Duplicates* for such a copy, and *Only in Duplicates* in copper if there is no other. *Add date* takes `Jul 5, 2019`, `2019-07-05` and `7/5/2019`, the last by the order of the country, and writes the day out in full before anything happens.

## Known limits

- In names only the letters A to Z count as the same in capitals and small letters. `Ä.JPG` and `ä.xmp` are not seen as belonging together.
- A file in `Duplicates` whose type Folium does not know, such as a `.pdf` or a `.bak`, is named as one that nobody has read. It is never read.
- With very many duplicates the lists take a while: about 4 seconds for 90,000 pairs at one million files. The window can stand still for that long.
- A photo whose only file was in `Duplicates`, and that Dave removed there, stays in the Catalog without a place, and says so. Folium cannot tell Dave's hand from a failing drive, so it does not take such a photo out of view (ADR 022).
- The adapter for a real Mac drive does not exist yet. How it renames, flushes and tells the format is untested.

## Not decided here

- Duplicates of videos and Live Photos. Similar pictures that are not identical.
- Moving files between the folders of dates, or renaming anything.

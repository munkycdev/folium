# ADR 023 · The first edit

**26 December 2026** · Built with synthetic media. The page follows a separate review. Builds on ADR 003, 004 and 021. The page follows the mockup. What is stored, and the helper, are described here because they are hard to change later.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. No edit writes into a photo, beside it or onto the archive drive.

## What Dave can do after this step

Open a photo in **Edit**, change light, colour and the shape of the crop, compare before and after, undo, save versions with names, choose the one that the Catalog shows, and find all of it again after a restart. Not in this step: masks, curves, lens corrections, export, editing without the original, presets of one's own.

## What is stored

Everything is in the catalog. Rows are only added, never changed or removed.

| Table | One row is | Notes |
| --- | --- | --- |
| `edits` | A state of the adjustments of one file | Its main file, the state it came from, Folium's own values with the version of their format, the engine's instructions word for word, the engine's release, the time |
| `drafts` | A step of the work on a file | Where it stands, and the tip of the branch. The latest row counts. *Undo* goes to the state before, *Redo* follows the tip. A change after an undo starts a new branch with a new tip. Opening a version is a step like any other: it stores a state that is the *same as* the version, so *Undo* leads back to the work that was there. As after every change, *Redo* is empty then. Saving a version is no step |
| `versions` | A name for a state | A version can get another name or be put away. That is a new row |
| `renditions` | A finished picture of a state | State, release, size, checksum, time. One state can have several |
| `preferences` | What the Catalog shows | A state, or the original, for **one file**. A name is not needed |

1. **An edit belongs to a file, not to a photo**, and so does the preference, as stars do. A photo shows the latest preference among its files. One for a file that was deleted still counts, because its finished picture is there. One for a file that its source replaced by a newer version does not. So pairing and parting lose nothing. For a RAW and its JPEG a new edit starts from the RAW if that can be read. The page says which of the two is open.
2. **A state is stored when the slider is let go**, together with the step, in one transaction. If that fails, the page says so and keeps the latest values in memory until Folium quits. They come back, and are stored, when the photo is opened again. Opening and closing a photo stores nothing.
3. **Folium's own values are what counts for its sliders.** They are never read back from the engine's text, where a rounded number would move a slider that nobody touched. What the text has besides them survives every edit.
4. **The Catalog changes only when Dave chooses.** Until then the grid shows what it shows now, with a sign that there is an edit. In the mockup the grid follows every edit at once. ADR 003 says otherwise and counts.
5. **One function answers which picture shows a photo**, for the grid, the large view, album covers and zoom. The picture has an identity, so that the window notices another choice without a restart. *Actual size* shows the finished version pixel by pixel, also without the drive. Until it is finished it shows the original and says that it is without the changes.
6. **Finished pictures are files of their own**, named by their checksum, in a folder beside the catalog that is no cache. The picture is written first and its row after it. A version without one, or whose file is gone, is finished again as soon as the original can be read, and says until then that it is not finished. A recovery point says how many of the pictures it needs are missing or too short. It does not read them, because together they can be many gigabytes, so one that is damaged inside is noticed when it is looked at. It does not contain them, because every recovery point would then be gigabytes large (ADR 009).
7. **States and steps do not count as a change of the library**, so that no slider makes the whole window ask again. A preference and the first edit of a photo do.

## The helper

1. Folium starts it with the first photo of Edit and ends it when Edit closes. If it stops, it starts once more with the same photo and values. If it stops again, the page says so, keeps the values and offers to try again. Finished pictures are made by a helper of their own while Edit is closed, so that the two never share the memory of a Mac.
2. **It gets bytes, not a file.** Folium reads the photo once through the same port as every other reader, compares the checksum of what it read with the catalog, and sends the helper a copy through a pipe. So the drive can be ejected while Edit is open, no file can change under the edit, and the recording storage adapter sees every request.
3. It understands five requests, each with a number: *open*, *describe* (what to store for these values, without a picture), *show* (quickly), *settle* (exactly, now that the slider rests) and *finish* (exactly, for the Catalog). A *show* or a *settle* that newer values have overtaken is not made, so a fast slider never waits for old pictures. *Show* and *describe* have a thread of their own and do not wait for an exact picture. The end of the pipe closes the helper.
4. **While a slider moves the picture has fewer pixels.** The helper develops the photo once at a small size, keeps that, and takes each step from there. It chooses the size so that a step takes about 22 milliseconds: about 900 pixels across on Dave's MacBook Air. White balance is corrected afterwards by a matrix, and not where the sensor's colours are put together. A test holds each slider to within 3 of 255 levels of the exact picture, which follows when the slider rests. This needs no graphics processor, so the sandbox stays as closed as it is. ADR 021 measured the way over the graphics processor, which would have needed an exception.
5. Folium's names and ranges for the adjustments are its own, and one adapter turns them into the engine's. An instruction that the engine does not know stays. The page has to say that a photo has adjustments it cannot show, before a second release of the engine or of Folium's values can bring any.
6. The sandbox denies the network, every other program and every write. It may read only itself and the system's libraries. `guard/helper.py` tries all of these from inside the sandbox, and each has to fail.

## The page

1. **What was done last counts, however fast.** The values are on the page at once. Storing, undo, versions and the choice for the Catalog wait in one line, in the order in which they were done. Pictures come when they are ready, and one that belongs to other values is not shown.
2. **A photo that is left is stored first**, also when its slider is still held. Holding an arrow key passes photos without opening them.
3. *Before* has the crop of *After*, so that both lie exactly over each other in *Split*.
4. The strip, the arrow keys and *Done* belong to the view that the page was opened from. *Done* leads back to the Catalog or to Explore.
5. Finished pictures are made as soon as Edit is closed, one after another, the latest first. A file whose drive is away waits for it. One that cannot be finished is tried again when Folium starts.

## For Dave

**Decided by Dave on 26 December 2026, 9:26 PM Pacific: Folium may start one program of its own, which develops photos for Edit, and no other.** It stays closed off: no network, no other program, no writing, and it reads no file but itself and the system's libraries. The guard allows starting it in one source file only.

**Decided by Dave on 26 December 2026, 8:03 PM Pacific: the picture that Folium keeps of a finished edit has the full size**, about 15 MB each for the X-T5. It was asked before the code, and the size of a large screen (about 4 MB) was recommended. So a version can be exported years later exactly as it looked, whatever the engine of that time does. Quick Look gets a smaller copy, which is kept with the small pictures of the grid and can be made again. Folium finishes no version while the Mac has less than 1 GB left, and says so.

Chosen by Claude, and to be told to Dave in plain words:

- If a photo is changed at OneDrive before it was archived, its Folium edits stay with the old version, although stars and albums go over (ADR 022). Applied to a picture that was already brightened, they would brighten it twice.
- Edit needs the original: on the archive drive or on a card that Dave let Folium read. Without it the page says so. Editing on the road is a later step (ADR 004).
- If the RAW is gone and the JPEG is left, the version that was made from the RAW still shows, from its kept picture.
- Edits of a RAW do not appear when its JPEG is opened.
- A RAW starts the way Greycard develops it: as bright as the camera meant it (DR200 and DR400 at Fujifilm), sharpened. The lens is not corrected, which this page first said wrongly (ADR 035). So it looks a little different from the camera's JPEG before anything is set. A JPEG starts exactly as it is.
- Exposure reaches two stops either way. *Temperature* and *Tint* are relative to the light of the photo and not in kelvin, so a white balance that is far off cannot be put right completely. A wider exposure needs no conversion later, another white balance does.
- There are four shapes, cut around the middle: as shot, 1:1, 4:5 upright and 16:9 wide, however the camera was held. Since ADR 035 the crop can be moved and drawn, and the photo can be turned and straightened.
- Finished pictures have the colours of Display P3, which is what a Mac and an iPhone show, in 8 bits.
- The sign *edited* stands on a photo that has something set now, or that shows a version. With every slider back at nothing it goes away.
- A version that the Catalog shows cannot be put away. Another one has to be chosen first. *Original* counts for the whole photo, also for its other file.
- A state that is a version already is not saved a second time, and a photo that nobody changed is not saved at all. The page says so. Two versions may have the same name. They are listed by the time of their state.
- *Reset* takes back everything, also the crop, in one step that *Undo* brings back. In the mockup it saves a version first.
- Every click and every slider that is let go is one step of *Undo*. They stay after a restart. *Redo* has a key, ⇧⌘Z, and no button.
- The Catalog shows a chosen version only once its picture is finished, after Edit has closed. Until then it shows the original, and the large view says so.
- Presets are the five of the mockup. They set light and colour and leave the crop.
- Values are set with the pointer, or by VoiceOver in steps of 5. They cannot be typed yet.
- A video in the strip below the photo is dim, and says that it cannot be edited.
- The file that is edited opens first, and otherwise the RAW. All types of pictures are offered, and Folium says after a try which it cannot develop.
- A photo that is being edited stays open although it leaves the view behind it, as in *Not archived* while an import runs. After Edit its neighbour is selected.
- If Folium quits, it first stores what is on the page, also from under a slider that is still held.
- In the Catalog ⌘Z takes back the choice of a version, and a version that was put away can be brought back only by *Undo* at that moment. There is no list of those that were put away.
- In Edit, Z does nothing: there is no actual size yet. The keys for stars, flag and rejection do nothing either. The strip shows the 40 photos to either side, and which of them are edited is said by VoiceOver only.
- A click beside the knob of a slider moves it there. A double click takes the value back, so *Undo* then leads to the value of the first click.
- After another temperature of a RAW the page shows a picture with fewer pixels for a moment, about 1.5 seconds on Dave's Mac, without saying so.
- A row under *Versions* opens the version in Edit, and chooses it for the Catalog in the inspector. In Edit the choice is in the menu of the row.
- A photo on a card can be edited while its import runs, until it is copied. After that it needs the drive.

**RAW and JPEG side by side.** Dave asked how to see both files of a photo beside each other (28 December 2026). ⇧C, a button in Details and the menu of a photo show them in the frame of Compare. Chosen without Dave:

- Both are developed by the helper from the files themselves. The tile and the large view of a RAW file show the picture that the camera has put into it, so they would only compare the camera with itself.
- Both are shown without changes, also when one of them has been edited, and the line below says so. A saved version is not offered there yet.
- C still compares two photos. ⇧C is about one photo, so only Z, Space, Escape and ⇧C do something in it. There are no stars and no way to the next photo.
- Opened from Quick Look, it closes to the grid.
- A photo with more than two files shows its first RAW file and the first other one. A file that was edited comes first.
- A picture of 1600 pixels comes first for both, then all pixels for Z. No version is finished while a file is developed, because two helpers would share the memory. Closing the view ends the work.
- Z shows the same part of both, by their share of the width and the height. If the JPEG has fewer pixels or was cropped, it is larger or shows another part.

**Has to come with the page**, and its checks say so first: the page and the large view say when a chosen version has no finished picture yet instead of showing the original without a word, a large view that is open follows another choice, and zoom shows the version or says that it shows the original. The last values are stored before the page leaves a photo, and the JPEG says that its colours are Display P3.

## What the challenge changed

A separate Claude read the first draft and found eleven weak points. Six would have cost data or trust: finished pictures that a recovery point would have promised and not held, a preference that vanished when a RAW joined its JPEG, *Redo* without a meaning after a branch, an open file handed to the helper, sliders that move by rounding, and a chosen version that the window would not have shown before a restart.

## Order

1. Done: the helper and its adapter with synthetic RAW and JPEG files, without a window. Pixels compared with stored numbers, the sandbox case, a file that is damaged, a helper that stops.
2. Done: the tables and their questions, with tests for undo over a restart, two versions from one state, a change after two undos, a pair that is made and parted, a failed store in the middle, and a recovery point with a picture missing.
3. Done: the checks of the page from the mockup in `docs/acceptance/edit.json`, seen to fail. Then the page.

## Checks before the code

- The original's bytes, time and folder are the same after every step above. The recording storage adapter sees no request to write there.
- A finished picture is the same as the settled one in the window, and as an independent reference with known values. The same twice is not enough.
- *Undo* after a restart leads back to the start, and *Redo* forward again.
- Choosing a version changes the grid, the large view and nothing else. Choosing the original brings the old picture back. Both without a restart.
- A slider step in the helper takes less than 25 ms in 95 of 100 cases on Dave's Mac. ADR 021 measured another path, so it was measured again on 26 December: 16 to 23 milliseconds for each slider at 800 pixels across, and 28 in the slowest 5 of 100. The size that the helper chooses by itself is **NOT VERIFIED** there yet.
- With a million photos and 10,000 edits no view is slower, and a hundred slider steps make no view ask again.

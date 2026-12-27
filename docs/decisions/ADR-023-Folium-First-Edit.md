# ADR 023 · The first edit

**26 December 2026** · Proposed, before any code. Builds on ADR 003, 004 and 021. The page follows the mockup. What is stored, and the helper, are described here because they are hard to change later.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. No edit writes into a photo, beside it or onto the archive drive.

## What Dave can do after this step

Open a photo in **Edit**, change light, colour and the shape of the crop, compare before and after, undo, save versions with names, choose the one that the Catalog shows, and find all of it again after a restart. Not in this step: masks, curves, lens corrections, export, editing without the original, presets of one's own.

## What is stored

Everything is in the catalog, and nothing of it is ever changed or removed.

| Table | One row is | Notes |
| --- | --- | --- |
| `edits` | A state of the adjustments of one file | Its file, the state it came from, the instructions word for word as the engine wrote them, the engine's release, the time |
| `drafts` | Where the work on a file stands | One for each file. *Undo* and *Redo* move it along the states, so an undone state is still there after a restart |
| `versions` | A name for a state | Naming a state never changes it. Editing a version starts new states that come from it |
| `preferences` | What the Catalog shows for a photo | A version, or the original. The latest row counts |

1. **An edit belongs to a file, not to a photo.** For a RAW and its JPEG it starts from the RAW if that can be read, and the page says which of the two is open. If the two are parted, each keeps its edits.
2. **A state is stored when the slider is let go**, not while it moves. The window shows it at once. If the store fails, the page says so and keeps the state.
3. **The Catalog changes only when Dave chooses a version.** Until then the grid shows what it shows now, with a sign that there is an edit. In the mockup the grid follows every edit at once. ADR 003 says otherwise and counts.
4. **The finished picture of a named or chosen version is kept**, because a newer release can develop the same instructions differently. It lies in a file of its own beside the catalog, is part of a recovery point and is no cache. See the question below for its size.
5. **A newer version of a file at its source** (ADR 022) starts without the edits of the old one. The old one keeps them.

## The helper

1. Folium starts it when Edit opens and ends it when Edit closes. If it stops, the page says so, keeps the state and starts it once more.
2. Folium opens the file, read-only, checks it against the checksum in the catalog and hands over the open file. The helper never gets a path.
3. It understands four requests: *open*, *show these adjustments at this size*, *finish at this size*, *close*. Each has a number. An answer to an older number is dropped, so a fast slider never shows a stale picture.
4. Folium's names and ranges for the adjustments are its own. One adapter turns them into the engine's instructions and back. An instruction that the adapter does not know stays in the text, and the page says that the photo has adjustments it cannot show.
5. The sandbox denies the network and every write except to the folder for compiled shaders and the shared memory of the picture. The guard gets a case that tries a write beside the photo from inside the helper, and it has to fail.

## Question for Dave, before the code

**How large is the picture that Folium keeps of a finished version?** A picture for the screen (2,560 points, about 1 MB) or the full size (about 15 MB for the X-T5)? Recommended: for the screen. The full size is made at export. The consequence: if a newer engine renders differently, an export years later can differ slightly from the picture that was kept, and Folium says so.

## Order

1. The helper and its adapter with synthetic RAW and JPEG files, without a window. Pixels compared with stored numbers, the sandbox case, a file that is damaged, a helper that stops.
2. The tables and their questions, with tests for undo over a restart, two versions from one state, a pair that is parted, a failed store and a recovery point.
3. The checks of the page from the mockup, seen to fail. Then the page.

## Checks before the code

- The original's bytes, time and folder are the same after every step above. The recording storage adapter sees no request to write there.
- A state that was saved develops to the same pixels after a restart.
- *Undo* after a restart leads back to the start, and *Redo* forward again.
- Choosing a version changes the grid, the large view and nothing else. Choosing the original brings the old picture back.
- With a million photos and 10,000 edits no view is slower.

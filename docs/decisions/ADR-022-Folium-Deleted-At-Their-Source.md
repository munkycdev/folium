# ADR 022 · Photos that were deleted at their source

**26 December 2026** · Under ADR 011
**Status** · Dave decided what happens. How it is done, and the defaults below, are Claude's. A separate Claude challenged the design before the code and found 14 weak points. All are settled here.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing in this record deletes, moves or writes a media file.

## What Dave decided

> only include photos that have an active source. If it gets deleted by me in the source, folium shouldn't display it anymore.

And when asked whether that also applies to a photo that is in the archive:

> No, keep showing it - the archive is the authoritative permanent source - deleting in OneDrive or anywhere else should not impact it.

So a photo with a copy on the archive drive stays, whatever happens elsewhere. A photo that was deleted at its source, that the archive never had and that is nowhere else, leaves the Catalog's views. Its entry stays, with everything Dave said about it, and there is a list of such photos.

## When a file is gone

Each file is judged by itself. It is gone if all of this holds:

1. **The archive never had it.** Any copy that was ever good, is in doubt, was lost, is in `Duplicates` or was removed from there keeps it in view. So does one that was written and not read back yet. A copy that never came to exist, stopped halfway or was damaged does not.
2. **No card has it**, as far as the card said when it was last read.
3. **No source has it, as far as the last word of each says.** A source that Dave disconnected, that is away or that failed has said nothing new, so what it had counts as still there. The same holds for a file that a source lists and cannot give, and for one that changed there and was not read again.
4. **No source lists a file of the same size that nobody has read yet.** OneDrive can give a file that was moved a new identity. It may be the same one.
5. **A source that Folium follows once had it, and reported that it is gone or replaced**, or finished a whole listing without it (ADR 014). Silence, an empty listing and an ejected card say nothing.

**A photo is out of view** if every picture, RAW and video of it is gone. Settings beside it have an entry of their own (ADR 019) and do not keep it. If one of its files is left the photo stays, and the file that is gone is no gap in the archive any more.

**It is back at once** when any place has one of its files again, with its rating, flag, keywords and albums, because it is the same entry.

## What that means in the window

- Out of view means: not in the grid, the list, the timeline, search, Explore, albums, Smart Albums, the Lightbox, pinned views, the suggestions of cameras, lenses and keywords, and the counts of all of these.
- *Archive status* has a line, only if there is something: **Deleted at source**, with the number of photos. It leads to a view of them, with the small pictures that Folium still has. The inspector says at which source each file was, and that it was *deleted* or *replaced* there.
- Files that were deleted before Folium could read them never became photos. The line counts them too, and *Sources* names them. They no longer count as *needs attention*, because nothing can be done about them.
- Files that are gone are not counted as *not archived*, for the same reason.

## How

`assets.departed` has the time at which Folium noticed that a file is gone, or nothing. `captures.departed` follows from it by a trigger whenever a file or its photo changes, as `photo_id` does. Asking all places for each photo in each question would take too long with a million photos.

- **One function judges**, by all five conditions, and it both sets and clears. It runs in the same transaction as the news: after each page of a source for the files that the page is about, after a file was read, after a copy came to its end, and after a card was listed.
- **A good copy on any drive clears it by a trigger**, whoever writes that down.
- The indexes that every view uses leave out these photos, so nothing gets slower.
- The condition is in the one place that builds the question for every view. What does not go through it asks by itself: the counts in the sidebar, coverage, outlook, only copies, cards to keep, and the names of cameras, lenses and keywords.

## What this means for you

| When | Folium does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| You delete a photo at OneDrive that Folium has read and not archived | Takes it out of view | Folium has no file of it. The small picture and the entry stay in *Deleted at source* | It is back when any source has the file again |
| You delete one that Folium has only seen in a list | Counts it in the same line | There never was a picture of it in Folium | The same |
| You delete the RAW and keep the JPEG | Shows the photo as before | The inspector says that the RAW is gone. The photo counts as archived once the JPEG is | Easy |
| You disconnect OneDrive | Keeps showing its photos | They were not deleted, but nobody has a copy. They stay *not archived* | Easy |
| You remove a file from the archive drive by hand, also from `Duplicates` | Keeps showing the photo | Folium cannot tell your hand from a failing drive | Easy |
| You edit a photo at the source before it was copied | Takes the old version out of view once the new one was read, and calls it *replaced* | Its rating does not go to the new version, because that is another file (ADR 014) | Easy |
| A source loses many files by an error | Takes those out of view that were never archived, and says how many | Nothing is asked. No file changes, and they return with the source | Easy |
| You delete photos in the camera or format a card | Changes nothing | They are still shown as *not archived yet* | **Open question to Dave** |

## Checks before the code

1. Each of the conditions alone keeps a photo in view.
2. A deletion that a source reports, one by silence at the end of a whole listing, and none by silence before that end, in an export or after an empty listing.
3. A RAW and JPEG pair with one of them gone, and a JPEG that joins a RAW that is gone.
4. It returns from the same source, from another one, from a card and from the drive, with its rating and albums.
5. Every view and count agrees. The count in the sidebar is the number of photos in the grid.
6. One million photos with 10,000 out of view: no question takes longer than before.
7. In the window: the line, the view, the inspector, and that the grid does not have them.

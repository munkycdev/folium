# ADR 022 · Photos that were deleted at their source

**26 December 2026** · Under ADR 011
**Status** · Dave decided what happens. How it is done, and the defaults below, are Claude's.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing in this record deletes, moves or writes a media file.

## What Dave decided

> only include photos that have an active source. If it gets deleted by me in the source, folium shouldn't display it anymore.

And when asked whether that also applies to a photo that is in the archive:

> No, keep showing it - the archive is the authoritative permanent source - deleting in OneDrive or anywhere else should not impact it.

So a photo with a copy on the archive drive stays, whatever happens elsewhere. A photo that was deleted at its source, that the archive never had and that is nowhere else, leaves the Catalog's views. Its entry stays, with everything Dave said about it, and there is a list of such photos.

## When a photo is out of view

**A file is gone** if all of this holds:

1. No copy of it is on an archive drive, neither verified, nor in doubt, nor in `Duplicates`, nor lost. *Lost* means that Folium once had a good copy and it disappeared. That is a loss and no wish, so it stays in view and says so.
2. No source or card has it, as far as the last word of each says. A source that Dave disconnected, that is away or that failed has said nothing new, so what it had counts as still there. A file that a source lists and cannot give, or that has changed there and was not read again yet, is there too.
3. Somebody said that it is gone: a source that Folium follows reported the deletion, or finished a whole listing without it (ADR 014), or a listing of the drive no longer had it in `Duplicates`, the folder that Dave cleans by hand. Silence, a missing drive, an empty listing and an ejected card say nothing.

**A photo is out of view** if every picture, RAW and video of it is gone. With one of them left it stays as it was. Settings beside it do not count.

**It is back at once** when any place has one of its files again, with its rating, flag, keywords and albums, because it is the same entry.

An older version that a source replaced is gone too, once the new one has been read. If both have the same content, nothing changed.

## What that means in the window

- Out of view means: not in the grid, the list, the timeline, search, Explore, albums, Smart Albums, the Lightbox, pinned views and the counts of all of these.
- *Archive status* has a line, only if there are any: *12 photos were deleted at their source. Folium has no file of them.* It leads to a view of them, **Deleted at source**, with the small pictures that Folium still has. The inspector says where each was deleted and when. They can be looked at there, and nothing else is offered.
- They are not counted as *not archived*, because nothing can be done about it. The line above counts them instead, so no gap disappears.

## How

A column `captures.departed` has the time at which a photo went out of view, or nothing. Asking all places for each photo in each question would take too long with a million photos.

- **Only one function sets it**, and it asks all three conditions again for each photo. It runs in the same transaction as the news: at the end of each page of a source, after a file of a source was read, at the end of a listing of the drive, and after two photos were joined or separated.
- **Triggers clear it** as soon as a source has one of its files again or a copy counts again. A mistake can therefore only show too much.
- The indexes that every view uses leave out these photos, so nothing gets slower.
- One condition, in the one place that builds the question for every view, leaves them out. The view *Deleted at source* turns it around.
- The migration computes it once for what is already known.

## What this means for you

| When | Folium does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| You delete a photo at OneDrive before the drive was there to copy it | Takes it out of view | Folium has no file of it. The small picture and the entry stay in *Deleted at source* | It is back when any source has the file again |
| You delete the RAW and keep the JPEG | Shows the photo as before | The inspector says that the RAW is gone | Easy |
| You disconnect OneDrive | Keeps showing its photos | They were not deleted, but nobody has a copy. They stay *not archived* | Easy |
| You remove a file from the archive drive by hand, outside `Duplicates` | Keeps showing the photo as lost, or copies it again if a source has it | Folium cannot tell your hand from a failing drive | Easy |
| You remove the only file of a photo from `Duplicates` | Takes it out of view | The page had named it as the only one | No file is left |
| You edit a photo at the source before it was copied | Takes the old version out of view once the new one was read | Its rating does not go to the new version, because that is another file (ADR 014) | Easy |
| A source loses many files by an error | Takes them out of view and says how many | Nothing is asked. No file changes, and they return with the source | Easy |
| You delete photos in the camera or format a card | Changes nothing | They are still shown as *not archived yet* | **Open question to Dave** |

## Checks before the code

1. Each of the conditions alone keeps a photo in view: an archive copy, one in doubt, a lost one, one in `Duplicates`, another source, a disconnected source, a card, a version not read yet, a file that cannot be given.
2. A deletion that a source reports, one by silence at the end of a whole listing, and none by silence before that end, in an export or after an empty listing.
3. A RAW and JPEG pair, joined and separated, with one of them gone.
4. It returns from the same source, from another one, from a card and from the drive, with its rating and albums.
5. Every view and count agrees. The count in the sidebar is the number of photos in the grid.
6. One million photos with 10,000 out of view: no question takes longer than before.
7. In the window: the line, the view, the inspector, and that the grid does not have them.

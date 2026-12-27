# ADR 022 · Photos that were deleted at their source

**26 December 2026** · Under ADR 011
**Status** · Dave decided what happens. How it is done, and the defaults below, are Claude's. A separate Claude challenged the design before the code and found 14 weak points. Two more reviewed the result and found 27. What an edited version takes over came later, with 10 weak points found before its code and 3 faults after. All are settled here or listed at the end.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing in this record deletes, moves or writes a media file.

## What Dave decided

> only include photos that have an active source. If it gets deleted by me in the source, folium shouldn't display it anymore.

And when asked whether that also applies to a photo that is in the archive:

> No, keep showing it - the archive is the authoritative permanent source - deleting in OneDrive or anywhere else should not impact it.

So a photo with a copy on the archive drive stays, whatever happens elsewhere. A photo that was deleted at its source, that the archive never had and that is nowhere else, leaves the Catalog's views. Its entry stays, with everything Dave said about it, and there is a list of such photos.

## When a file is gone

Each file is judged by itself. It is gone if all of this holds:

1. **The archive never had it.** Any copy that was ever good, is in doubt, was lost, is in `Duplicates` or was removed from there keeps it in view. So does one that was written and not read back yet, and one that was read back wrong: the reading may have been wrong and not the file. A copy that never came to exist or stopped halfway does not.
2. **No card has it**, as far as the card said when it was last read.
3. **No source has it, as far as the last word of each says.** A source that Dave disconnected, that is away or that failed has said nothing new, so what it had counts as still there. The same holds for a file that a source lists and cannot give, and for one that changed there and was not read again.
4. **No file of the same size lies unread at a source or on the drive.** OneDrive can give a file that was moved a new identity, and somebody may have copied it to the drive by hand. A file in a folder that cannot be opened now still counts. Files of a type that Folium never reads and damaged copies do not, except that a damaged copy speaks for its own photo. A photo that has already left does not come back for a file that only has its size. It does for one that has its name too, and for any other once that was read.
5. **A source that Folium follows as a whole once had it, and reported that it is gone or replaced**, or finished a whole listing without it (ADR 014). Silence, an empty listing and an ejected card say nothing. An export speaks only for what it brings, so what an export has brought is never gone.

**A photo is out of view** if every picture, RAW and video of it is gone. Settings beside it have an entry of their own (ADR 019) and do not keep it. If one of its files is left the photo stays, as what it is now: without its RAW it is no RAW photo. The file that is gone is no gap in the archive any more.

**It is back at once** when any place has one of its files again, with its rating, flag, keywords and albums, because it is the same entry.

## What that means in the window

- Out of view means: not in the grid, the list, the timeline, search, Explore, albums, Smart Albums, the Lightbox, pinned views, the suggestions of cameras, lenses and keywords, and the counts of all of these.
- *Archive status* has a line, only if there is something: **Deleted at source**, with the number of photos that have lost a file this way, how many of them have no file left, how many still have another one, and of how many the source has a newer version. Each photo is counted once. A RAW whose JPEG was edited counts as *newer version*, because nothing of it is lost. It leads to a view of them, where the list says *Gone*, *Partly gone* or *Replaced*. A search that finds nothing but such photos leads there too. The inspector says at which source each file was, and that it was *deleted* or *replaced* there.
- Files that were deleted before Folium could read them never became photos. The line counts them too, unless a file of that name and size is known elsewhere, and *Source coverage* names them. They no longer count as *needs attention*, because nothing can be done about them.
- Files that are gone are not counted as *not archived*, for the same reason.

## How

`assets.departed` has the time at which Folium noticed that a file is gone, or nothing. `captures.departed` follows from it by a trigger whenever a file or its photo changes, as `photo_id` does. Asking all places for each photo in each question would take too long with a million photos.

- **One function judges**, by all five conditions, and it both sets and clears. It runs in the same transaction as the news: after each page of a source for the files that the page is about, after a file was read, after a copy came to its end, after a card was listed, and after the drive was listed.
- **A good copy on any drive clears it by a trigger**, whoever writes that down.
- The indexes that every view uses leave out these photos, so nothing gets slower.
- The condition is in the one place that builds the question for every view. What does not go through it asks by itself: the counts in the sidebar, coverage, outlook, only copies, cards to keep, and the names of cameras, lenses and keywords.

## What this means for you

| When | Folium does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| You delete a photo at OneDrive that Folium has read and not archived, such as while the drive was away | Takes it out of view | Folium has no file of it. The entry stays in *Deleted at source*. Folium makes small pictures only from a card or from the archive, so there is none if only OneDrive had the photo | It is back when any source has the file again |
| You delete one that Folium has only seen in a list | Counts it in the same line | There never was a picture of it in Folium | The same |
| You delete the RAW and keep the JPEG | Shows the photo as a JPEG, and lists it in *Deleted at source* as well | The inspector says that the RAW is gone. The photo counts as archived once the JPEG is | Easy |
| You disconnect OneDrive | Keeps showing its photos | They were not deleted, but Folium cannot get them. They stay *not archived*. "Active source" could also mean that they leave | Easy |
| You remove a file from the archive drive by hand, also from `Duplicates` | Keeps showing the photo | Folium cannot tell your hand from a failing drive | Easy |
| You edit a photo at the source before it was copied | Takes the old version out of view once the new one was read, calls it *replaced*, and gives its stars, flag, keywords and albums to the new one | **Decided by Dave.** See below | You can change the new one's without touching the old one's |
| A source loses many files by an error | Takes those out of view that were never archived, and says how many in *Archive status* | Nothing is asked, and no notice appears. No file changes, and they return with the source | Easy |
| You delete photos in the camera or format a card | Changes nothing if only the card had them | They are still shown as *not archived yet*. One that OneDrive also had, and that was deleted there, leaves once the card is listed without it | **Open question to Dave** |
| You delete a photo in Apple Photos or Google Photos | Notices nothing | Folium only gets exports from there. They cannot say what was deleted | With another way to read them |
| You delete a photo of which the drive has only a copy that was read back wrong | Keeps showing it and says to keep that copy | Folium does not read such a copy again by itself | Easy |
| A file that Folium has not read has the same size as one that was deleted | Keeps the deleted one in view until it was read | With cameras that write every RAW at one size that can take a while | Easy |

## An edited version takes the place of the old one

Dave was asked: *When you edit a photo at OneDrive before it was archived, should the new version keep its stars, keywords and albums?* He chose **Yes, carry them over** (26 December 2026, 5:06 PM Pacific): "The edited version takes the place of the old one with its stars, flag, keywords and albums. The old one stays listed under Deleted at source."

The first design made one photo of both versions. A separate Claude tried it before the code was written and found ten faults, one of which hid a photo that was still there. So the two stay two photos, and the words go over:

- **What goes over**: stars, flag or rejection, keywords, albums, exceptions in Smart Albums, and the place in the Lightbox. The old version keeps its own, in *Deleted at source*.
- **When**: a file is gone, and the source that had it has another file now under the same identity, which was read. It is asked whenever a file is found to be gone, and again whenever the source says something about that file, so the order of events does not matter.
- **The later word counts**, separately for stars, flag, each keyword and each album. What Dave said about the new version while both were there stays. If the earlier version is restored at the source, it takes over what was said since.
- **Only if it can be the same picture**: their capture times are equal, or one has none. A file with another capture time that took over the name is another photo and starts fresh.
- **Up to when**: from a photo that is still in view, such as the RAW beside an edited JPEG, only what was said before the old version was gone. After that each goes its own way.
- **The RAW beside it**: an edited JPEG joins the RAW like the first one did (ADR 013), without a question because of the version that is gone. The photo shows the picture of the version that is left.
- **Not covered**: a photo that is already in the archive and is edited after that. Both versions are photos then, and the new one starts fresh (ADR 014). A question for Dave later.

What follows from that and can surprise:

- A program that saves by deleting and creating gives the file a new identity at OneDrive. Folium sees a deletion and a new photo, without stars.
- A scan or a screenshot has no capture time. If another one is saved over it, that one gets its stars and albums.
- An edit without a capture time is shown and archived as undated, like every such file. A date that somebody typed for the old version does not go over, because a typed date moves files (ADR 020).
- An edited JPEG that does not join its RAW gets the stars and albums of the photo that both were, so both are in the album.
- What is said about an old version later, in *Deleted at source*, counts for the new one from the next time that its source mentions the file, if nothing was said about the new one since.
- If one photo lies in two folders at OneDrive and both are edited, both edits get the stars.

## Known and left

- *Try again* at a source is also offered if only deleted files are left there. It does no harm.
- A Live Photo of which only the motion was deleted does not say that it lacks one.
- A photo that only OneDrive had has no picture in Folium, also after it was read. A small one could be made while the file is read.
- A photo without its RAW still has the name of the RAW at the head of the inspector.
- The sidebar marks no place while *Deleted at source* is shown.
- *Edit* and *Share* have to be off for a photo without a file once they are built.
- What a card has is only as new as its last listing. That can keep a photo in view for too long, never too short.

## Checks before the code

1. Each of the conditions alone keeps a photo in view.
2. A deletion that a source reports, one by silence at the end of a whole listing, and none by silence before that end, in an export or after an empty listing.
3. A RAW and JPEG pair with one of them gone, and a JPEG that joins a RAW that is gone.
4. It returns from the same source, from another one, from a card and from the drive, with its rating and albums.
5. Every view and count agrees. The count in the sidebar is the number of photos in the grid.
6. One million photos with 10,000 out of view: no question takes longer than before.
7. An edited version takes over every word, a later word wins in both directions, a file with another capture time starts fresh, and an edited JPEG stays with its RAW.
8. In the window: the line, the view, the inspector, and that the grid does not have them.

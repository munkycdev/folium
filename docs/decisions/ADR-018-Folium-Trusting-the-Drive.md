# ADR 018 · What Folium may believe about the drive, and when a photo appears

**25 December 2026** · Draft of a design. Nothing is built. It waits for a challenge by a separate agent, and its choices about stored data wait for Dave.

An inventory of choices that nobody asked for found three places where Folium breaks AGENTS.md, ADR 002 or ADR 006. This is the design for their repair.

| Today | The rule |
| --- | --- |
| A file counts as archived because the catalog says so. Nobody looks at the drive | Reconcile with the current contents when the drive returns. Inventory before a backfill |
| A verified copy that disappears is marked missing, and stays that way | Queue missing files automatically |
| A photo exists in Folium only after its bytes were read for the copy, so not while the drive is away | A browsable catalog as soon as metadata arrives |

## 1. Look before believing

**When the drive returns, Folium lists it.** Names, sizes and dates only, nothing is read. No copy starts before the list is complete. A listed file that the catalog does not know, or that changed, is remembered as *unread*.

**Two files with different sizes cannot be the same.** So before a photo is copied, Folium reads only the unread files of exactly its size. If one has the same content, that is the copy. This finds every identical file without reading the whole drive first, which would take many hours for 4.5 TB.

**Before a file is reported as archived, its copy is looked up on the drive**, by path, size and date. If it is gone or changed, it does not count.

The full scan stays a button. It fills the catalog and reads what is unread, but nothing depends on it any more.

## 2. Bring back what disappeared

When the list is complete and a known copy is not in it, Folium first looks for it among the unread files of the same size, because somebody may have moved it. If it was moved, the new place is recorded.

Otherwise the photo goes back into the queue, if a connected source still has it. A card is read only after a new decision (ADR 006), so for a photo that came from a card Folium says which card would bring it back.

A folder that cannot be opened, or a drive that looks empty, leads to no conclusion, as today.

## 3. Show a photo before it is archived

**Cards and exports.** Without the drive, Folium reads the approved files once from the card, learns their content and facts, and makes the small picture. The photo is then complete in every way except that it has no copy. It shows as *Queued*. Nothing about stored identity changes.

**Cloud sources.** Reading a whole library to show it would download everything. There a photo needs a place in the catalog before its content is known. When the content arrives and turns out to be a photo that Folium already has, the two become one.

The first part comes first. The second comes before a real OneDrive account.

## What this means for Dave

| When | Folium | Consequence | To change it later |
| --- | --- | --- | --- |
| The drive returns | Lists it before copying | A wait before the first copy. It has to be measured with 500,000 files | Easy |
| You delete a photo from the drive yourself | Copies it again if a source still has it | The drive cannot be thinned out by hand. That follows from the rule never to mirror a deletion | Easy |
| You import a card on a trip | Reads every file from the card then, and again for the copy | The card is read twice, and its photos can be rated at once | Easy |
| You wipe that card before the drive returns | Has the small picture and your ratings, and no original | Folium has to say *Not archived yet, keep the card* until the copy is verified | Hard. The original is gone |
| Two entries turn out to be the same cloud photo | Joins them. The higher rating and all keywords and albums stay | As with a RAW and its JPEG | Hard, stored data |

## How it is proven

Scenarios with synthetic files, seen to fail first: a drive never scanned that already holds the photo under another name; a file moved, removed or replaced since the last look; the drive changed while Folium was closed; a folder that cannot be opened; an empty mount folder; removed copies with the source connected, away, and on a card; the trip without the drive, a restart, and then the drive. Each asserts the exact number of new files, and that no file was moved, replaced or removed.

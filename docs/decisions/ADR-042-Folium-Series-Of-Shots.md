# ADR 042 · Series of shots

**2 January 2027** · Under ADR 002, 005, 007, 010, 017 and 041
**Status** · The first of three steps, in work. A separate Claude challenged a larger design with made up scenes and a library of 200,000 photos and found 10 faults. What is left is simpler

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A series is a way of looking. It never joins files, never rejects or hides a photo, and says nothing about copies or archives.

## What Dave can do after this step

Ten frames of one wave say so in the Catalog: *3 of 10*. One key selects all of them, the next one compares them, and the best is picked as before (ADR 017).

## What a series is

1. **At least three photos in a row by one camera that look alike.** In a row means by the time the photo says, to the second, and inside a second by file name. A photo without a time or a camera is in no series, and nor is a video.
2. **Alike** is measured on the small picture of the original, in the same pass as the colours (ADR 041). The picture is cut into 9 by 9 fields. For 8 by 8 of them it is asked whether the field is brighter than the one to its right, and than the one below, by more than 1 of 255. That makes 128 answers. They hardly change with the exposure, so a bracket is a series.
3. **Two neighbours belong together** by how many of the answers differ and how much time lies between them:

| At most | Differ |
|---|---|
| 1 second | 44 |
| 5 seconds | 32 |
| 2 minutes | 12 |

4. Each photo is held only against its neighbour. To hold it against the first as well cut a followed surfer into five series at random, and protected nothing.
5. **Files of one shot count as one.** The camera's RAW, its JPEG and an export can be three photos in the catalog. With the same second and the same name they are one shot, and a series needs three shots.
6. A RAW and its JPEG that are one photo are one here too. The JPEG speaks for both.

## What is stored

7. For each file the 128 answers, in the catalog, with the version of the measure that the colours have too. Nothing else. **Which photos are a series is worked out each time it is asked**, from the photos of the same days. So nothing can go stale after an import, a joined pair or a file that is gone.

## In the Catalog

8. A tile of a series says *3 of 6* beside its format. The number is its place in the whole series, also where a filter hides some of it. It follows the grid, which has photos of one second in the order in which Folium found them, as before.
9. **S selects the series** of the selected photo, as far as the view has it, and the menu of a photo has *Select series*. Then C compares them, and P, X, stars, albums and keywords are for what is selected, as always.
10. The inspector says *3 of 6 in a series*, with the button *Compare*.
11. No photo is hidden, no number, position or date of the timeline changes.

## What Dave did not specify

| In the terms of a user | Chosen |
|---|---|
| How many make a series | Three shots |
| A pause of more than two minutes | Ends a series, also on a tripod |
| Two cameras at the same moment | Two series. Two bodies of one model count as one camera, because photos say no more |
| Brackets and panoramas | A bracket is a series, a panorama is none |
| Two different dark skies or plain walls within two minutes | Count as alike |
| A wrong series | Cannot be corrected yet. It costs nothing, because nothing follows from it |
| A time lapse | Is one long series |

## The next two steps

- **Piles**: each series as one tile that opens in place. Only where the order is by time. The photo on top is chosen when the view opens and stays, because otherwise a second press of a key reaches a photo that nobody chose. Tiles and photos are counted apart, and whatever goes to a photo opens its pile.
- **Dave's own word**: one for each photo, *alone* or *in this pile*. Only with it is check 2 of ADR 002 met, to stack and to unstack.

Not planned here: suggesting the best frame (ADR 007 wants a reason with it), merging brackets, similar photos from different days.

## To check

- Made up bursts, brackets, panoramas, skies, walls, two cameras at once, files of one shot, a series across midnight, and one that is imported in two parts.
- A page of the Catalog with 200,000 photos takes no more than a few thousandths of a second longer.

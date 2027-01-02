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
5. **Files of one shot are one shot, and a series needs three shots.** The camera's RAW, its JPEG and an export can be three photos in the catalog. They belong to one shot if they have the same second and the same name, or the same name with a space and something after it, as Folium's and other programs' exports have: *DSCF6069 Version 1*.
6. **Two shots are alike if any file of one is alike to any file of the other.** So an export that was cropped, or a JPEG that looks unlike its RAW, does not break up the series of its original.

## What is stored

7. For each file the 128 answers, in the catalog, with the version of the measure that the colours have too. Nothing else. **Which photos are a series is worked out each time it is asked**, going from the photo in both directions only as far as the series goes. So nothing can go stale after an import, a joined pair or a file that is gone.

## In the Catalog

8. A tile of a series says *3 of 6* beside its format. The number is its place in the whole series, also where a filter hides some of it. It counts photos, so a RAW and a JPEG that are not joined have a place each. It follows the grid, which has photos of one second in the order in which Folium found them, as before.
   In the adaptive grid it shows with the format, when the photo is pointed at or selected. The list does not say it.
9. **S selects the series** of the selected photo, as far as the view has it, and the menu of a photo has *Select series*. Then C compares them, and P, X, stars, albums and keywords are for what is selected, as always.
10. The inspector says *3 of 6 in a series*, with the button *Compare*. It begins with that photo and the next one, and leaves the selection as it is, so that a later X or P marks one photo and not six.
11. No photo is hidden, no number, position or date of the timeline changes.

## What Dave did not specify

| In the terms of a user | Chosen |
|---|---|
| How many make a series | Three shots |
| A pause of more than two minutes | Ends a series, also on a tripod |
| Two cameras at the same moment | Two series. Two bodies of one model count as one camera, because photos say no more |
| Two such bodies used at once, or a photo of another name between two frames in the same second | Can cut a series or hide it |
| The file number starts again from 0001 inside a second | Can cut a series of something that moves |
| The numbers in Compare | Count what is compared, in the order of the grid. With the newest first, *6 of 6* on a tile is *1 of 6 to compare* there |
| S on a photo while several are selected | The series of the one that was chosen last takes the place of the selection |
| Brackets and panoramas | A bracket is a series, a panorama is none |
| Two different dark skies or plain walls within two minutes | Count as alike |
| A wrong series | Cannot be corrected yet. It costs nothing, because nothing follows from it |
| Three exports of one photo whose original is gone or not measured yet | Count as a series |
| A time lapse | Is one long series |

## The next two steps

- **Piles**: each series as one tile that opens in place. Only where the order is by time. The photo on top is chosen when the view opens and stays, because otherwise a second press of a key reaches a photo that nobody chose. Tiles and photos are counted apart, and whatever goes to a photo opens its pile.
- **Dave's own word**: one for each photo, *alone* or *in this pile*. Only with it is check 2 of ADR 002 met, to stack and to unstack.

Not planned here: suggesting the best frame (ADR 007 wants a reason with it), merging brackets, similar photos from different days.

## To check

- Made up bursts, brackets, panoramas, skies, walls, two cameras at once, files of one shot, a series across midnight, and one that is imported in two parts.
- A page of the Catalog takes no more than about a hundredth of a second longer with the newest first, and a few hundredths sorted by stars in a library with thousands of photos a day. Only a library in which every day is one long time lapse is slower: up to 0.7 seconds.

# ADR 042 · Series of shots

**2 January 2027** · Under ADR 002, 005, 007, 010, 013, 016, 017 and 041
**Status** · A design, not built. A separate Claude has to challenge it first, because it stores something

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A series is a way of looking. It never joins files, never rejects a photo, and says nothing about copies or archives.

## What Dave can do after this step

Ten frames of one wave can lie on one pile in the Catalog, and open again with a click. The whole pile goes to Compare with another click, where the best frame is picked as before (ADR 017).

## What a series is

1. **At least three photos in a row by one camera that look alike.** In a row means by the time the photo says, to the second. A photo without a time or without a camera is in no series. Videos are in none.
2. **Alike** is measured on the small picture of the original, in the same pass as the colours (ADR 041): whether each of 8 x 8 fields is brighter than the field to its right, and than the one below. That makes 128 yes or no answers. It hardly changes with the exposure, so a bracket of three exposures is a series.
3. **Two neighbours belong together** if at most 5 seconds lie between them and at most 32 of the 128 answers differ, or if at most 2 minutes lie between them and at most 12 differ. The numbers are first guesses and have to be tried on made up bursts, brackets, panoramas, a person who moves in front of a still background, fog, night skies and plain walls, where nearly nothing is brighter than anything else and the answers are chance.
4. **A series is not longer than it looks.** Each photo is also held against the first of its series with the wide limit, so that a slow pan does not become one pile.
5. A RAW and its JPEG are one photo, as everywhere. The camera's JPEG speaks for the pair.

## What is stored

6. For each file the 128 answers and the version of the measure, in the catalog. They can be made again.
7. For each photo the series it is in, as the number of its first photo. It is worked out again for the days that changed: after an import, after measuring, after a pair was joined or separated, after a time was corrected. Nothing depends on it but the look of the grid.
8. **Dave's own word, and only that is not derived:** *Keep apart* and *Stack* for photos that were selected. Kept as answers about two neighbouring photos, so that they survive everything that is worked out again. Each can be taken back with Command-Z.

## In the Catalog

9. **A button *Stacks* beside *Timeline***, only where the view has a series. Off at first: nobody should miss a photo because Folium thinks it looks like another. The choice is remembered.
10. **On, each series in the view is one tile**, with a badge of its number of photos in the view and the edges of two more tiles behind it. It shows the best of those in the view: one with a flag, then with the most stars, then not rejected, then the first. If a filter leaves one photo of a series, it is an ordinary tile.
11. **A click on the badge, or S, opens that pile in place.** Its photos stand side by side with a thin line that joins them, and the first has the badge to close it.
12. **What is done to a closed pile is done to the photo that is seen, and to no other.** Stars, a flag, a keyword, an album, an export: all of them. Only *Select all* and a selection with Shift take every photo of a pile, and open it, so that what is selected can be seen.
13. The number above the grid stays the number of photos: *93 items · 4 stacks*. The days of the timeline too.
14. Places with an order other than time, the list, an album, a search and the other filters work the same way. In the Lightbox and in Explore nothing is stacked.
15. **The inspector** says *One of a series of 6* with the button *Compare*, which opens all of them, also while *Stacks* is off.

## What Dave did not specify

| In the terms of a user | Chosen |
|---|---|
| Whether similar photos are piled up by themselves | No, *Stacks* is off until Dave turns it on |
| How many make a pile | Three |
| A pause of more than two minutes | Ends a series, also on a tripod |
| Two cameras at the same moment | Two series |
| A mark on a closed pile | Is for the photo that is seen |
| Which photo lies on top | Flag, stars, not rejected, then the first. Folium does not say which is better |
| Brackets and panoramas | A bracket is a series, a panorama is none |

## Not in this step

Suggesting the best frame (ADR 007 wants a reason with it), merging brackets, duplicates that differ in size or format, similar photos from different days.

## To check

- Six frames of a burst stacked, opened, one taken out, one put back, and after a restart (ADR 002, check 2). Every one keeps its stars and keywords.
- With *Stacks* on and any filter, the photos that can be reached are exactly those of the same view with *Stacks* off.
- 200,000 photos with 20,000 series: opening the Catalog, scrolling and the timeline take no more than twice as long as without.
- A photo that is imported into the middle of a series later, and one that is deleted at its source.

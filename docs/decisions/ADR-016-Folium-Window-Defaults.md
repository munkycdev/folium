# ADR 016 · Window, marks and filter defaults

**25 December 2026** · Chosen while matching the mockup, under ADR 011
**Status** · Working defaults. Dave has not reviewed them. None blocks further work.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Marks

- **Stars, flags, keywords, the Lightbox and pinned views live in the catalog.** No file and no sidecar is written for them.
- **A mark belongs to the photo, not to one of its files.** When a RAW and a JPEG are joined, the photo shows the highest rating and any flag that either had. Separating them gives each its own marks back.
- **Unrated means zero stars.** A rejection is a mark of its own (ADR 017).
- **Pressing the same star again takes the rating off** when one photo is selected. With several selected, every photo gets that rating.
- **Every mark can be taken back.** Command-Z goes back step by step through changes to photos and albums (ADR 017). If the last change has no way back, Folium says so and does not reach for an older one.
- **A photo that leaves the view gives its place to the next one.** Rating in Unrated and taking photos out of an album can go on with the arrow keys. A mark never reaches a photo that is no longer shown.
- **A key that comes before the last one is done waits for it.** Two quick ratings in Unrated go to two photos. A click on a row that is about to go selects nothing.
- **Stars on a tile are for that photo.** Other selected photos stay selected and get none.
- **Dropping photos only ever adds.** What was in the album or the Lightbox before is said to be there already, and the last change stays the last change. A drag carries numbers from the catalog, and only inside Folium. It never carries a file.
- **A Smart Album takes no dropped photos.** The menu of a photo keeps it out of a Smart Album, because the rule would bring it back otherwise. In a handpicked album the same place takes it out.
- **A new album opens**, so that it is plain where the photos went.
- **A second click on the box that selects everything keeps the first photo**, like the mockup.
- **A pinned view that is taken away stays in the catalog**, like an album that is put away.

## Finding

- **A search needs every word, in any order.** A word can be in a name, a folder, a keyword, the camera or the lens. It can also be a month, a date such as `2026-07`, or a kind such as `raw` or `video`. Names of places, regions and countries count since ADR 025, by the beginning of a word. Since ADR 043 little words such as *the* or *by* are left out, and if nothing is found, words near in meaning can take the place of a word. The search says so.
- **A search that is saved as a Smart Album keeps the names of today.** A camera that turns up later and has the word in its name does not join by itself.
- **Review shoot shows one import**, together with the files that the drive already had.
- **Headings of the list sort**, where the catalog has an order for them: Name, Captured, Rating and Archive. A second click on Captured turns the order round.
- **A year of the capture folders opens its days.**
- **Another order, filter or search keeps the selected photos that are still shown**, wherever they are. A search without matches does not forget them.
- **Filters stay when you change module and go when you choose another place.** They are part of what a pinned view remembers.
- **Each page of Explore adds one choice.** Choices from different pages add up, and the photos below narrow at once. A page counts its cards within the choices of the other pages. A card without a match stays, turns pale and cannot be chosen.
- **Seasons have the names of the northern half of the world.** The months below each name say what it means.
- **A chosen card gives way to its photos.** A line above them leads back to all cards.
- **A rule opens as filters over all photos.** Each condition gets its own filter if there is one for all of them. Otherwise the rule stays whole as one filter, so that it finds the same photos.
- **The Catalog and Explore each keep their own** layout, filter bar and inspector.

## Copies and cards

- **A memory card never counts as a second place.** It is emptied and used again, and nobody tells Folium. A photo that only the drive holds says "only copy".
- **The drive's account is about everything that is known**, also files that wait at a card or a source. What needs the photographer is named before what comes by itself.
- **An open question comes before an old result.** A second card gets its question once a running import has ended. An earlier import from a card says nothing about the next insertion.
- **The question about a card waits for an open dialog, Quick Look or Compare**, and closes nothing. It opens once for each insertion. While it is on the screen, Escape is Not now before it is anything else.
- **Of a video there is only a still**, so it opens in Quick Look and not in Edit.

## Words

- **What the engine refuses is shown as a sentence**, without the name of the part that refused.
- **Trouble with an album is said wherever the photographer is**, for longer than a success. It stays above the photos until something works or it is closed.
- **Return never answers the question about a card.** In the rule editor Return in the name saves, because nothing is lost by it.

## Different from the mockup

| Mockup | Folium |
| --- | --- |
| Colour swatches among the filters | There since 2 January 2027, with one more for *Violet*. They were first taken for colour labels and left out, but the mockup means the colours of photos (ADR 041) |
| Edit and Shared work | Each page says that it is not built |
| The browser's own font | San Francisco, as PRODUCT.md asks for system typography. Widths of text differ by a few points |
| The strip beside the photos has no way into a year or a month | A double click, or Return while the arrows go along it, shows the months, days or hours inside a mark, and the photos go to its first one. The head then says *‹ 2025*, and a click there or Escape goes back one step and leaves the photos where they are. Scrolling out of the opened time shows the whole strip again. The selection never changes |
| The timeline of Explore has a tile for each day | A tile for each month, with a heading for each year. Once a month is chosen, only its year stays above the photos |
| Night starts at 8 pm and ends at midnight | It ends at 5 am, so that no photo from two o'clock counts as morning |
| On this day opens at the day of the selected photo | It opens at today, and the arrows lead to dates with photos |
| A lens is the second line of its camera | Cameras and lenses are cards of their own |
| The first suggestion is a trip | It is any suggestion. Its photos stay on "For you", because it has no page of its own |
| No Import page | It opens in the place of the photos, from the sidebar, and looks like a dialog. It is a page because leaving it is not an answer and an import goes on without it. Choosing files is a dialog |
| No rule editor | A dialog like the others, 640 points wide, because groups inside groups need the room |
| "Only known copy" is green, and the list says "Verified" for it | Both are copper, and the list says "Only copy". One place is not a backup |
| Archive status counts "known files" | It counts files in the catalog, and says how many more wait at their sources. Otherwise "13 of 13" would look complete |
| Archive status lists Queued, Needs access and Unverified | Verified, Not archived yet, Needs attention, Unfinished import and Only on the drive. The engine has no filter for the others yet |
| Archive status can pretend that the drive was unplugged | It can scan the drive |
| "Exit focus" covers the year of the timeline | It sits beside the timeline |
| Empty stars are nearly as dark as what they stand on | They are lighter, at least 3.4 : 1, so that they can be found |
| Share and Edit photo are green | They stand back, with a line around them, until Folium can share and edit. Dave chose this on 25 December 2026. Clicking them still says what is missing. "Tag selection" and "View video still" work and stay green |
| Five pages of Explore that are not built stand among the others | They stand together at the end, under "Coming later", also chosen by Dave. Each goes to its place in the mockup once it is built |
| A Smart Album shows its rule | It also says when photos were kept in or out by hand |

These parts of the mockup are not built. Nothing in the window says that they are missing:

- Customising the toolbar.
- Putting the sections, albums and pinned views of the sidebar in another order.
- Starting a catalog, and restoring one from a recovery point. The engine can do both.

The [checks](../acceptance/README.md) hold the window to everything else.

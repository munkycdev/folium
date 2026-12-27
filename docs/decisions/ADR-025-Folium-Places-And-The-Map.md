# ADR 025 · Places and the map

**27 December 2026** · Under ADR 001, 002, 005, 010, 011 and 015
**Status** · Dave chose the map as the next step. How it is done are working defaults that Dave has not reviewed. Whether Folium may fetch map pictures from MapTiler is a question to Dave.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## In three parts

1. **Positions and names**, in the engine. No network.
2. **The page Places**, the small map in the inspector and the ways to them, on a map that Folium draws itself. No network.
3. **Dave's MapTiler map** in the same frame. It needs the network, so it needs Dave's yes, a change to the guard and a key. Parts 1 and 2 do not wait for it and stay as they are without it.

## 1. Where a photo was taken

- **Only what the file says.** The position comes from the Exif GPS directory (JPEG, HEIC, RAW, PNG, WebP, PSD, JPEG XL, TIFF) or, in MOV and MP4, from Apple's `com.apple.quicktime.location.ISO6709` and the older `©xyz`. Folium never writes one into a file, never guesses one and never takes one from a neighbour.
- **Refused:** outside ±90 or ±180, not a number, a zero denominator, a missing hemisphere, exactly 0/0, and a fix that the device itself marks as void. A refused position is the same as none.
- **Stored per file:** the position, in ten-millionths of a degree, what the reading found (*found*, *none* or *could not tell*) and the version of the reader. *Could not tell* is for damage, for a type that Folium cannot read for this, and for a file that was too long to search. It is never shown as *No GPS*. A newer reader may read again and replace what an older one said, because the bytes are the same.
- **A photo** has the position of its lead file, or else that of the first of its files that has one. Files that are still at hand come before departed ones (ADR 022). Position, state and place of the photo are derived by one trigger, whenever a file joins, leaves, departs, returns or is read. An edited version that takes over stars takes over no position. If it has none of its own, it has none.
- **Files that are in the catalog already** were read without this. They are read once more **from the archive drive only**, after everything that was never read. A card is never read for it and nothing is fetched from a source for it. There a position is taken only when the file is read for another reason. What has no copy on the drive counts as *cannot be read now*.
- **That reading is an operation of its own.** It writes the position and its state and nothing else: not the date, the state of a copy, a pair, a Live Photo or a picture. It checks size and date before and after. A file that cannot be read is noted, so that it is not tried without end. Results are written in batches, and it stops with the connection like the reader of the rest.

## 2. What a place is called

- **A list inside the app**, made from GeoNames (CC BY 4.0, named below the map): settlements, parks, beaches, falls, lakes, islands, mountains, passes, ridges, capes, bays, forests, glaciers, castles, ruins and monuments, for the whole world. No position leaves the Mac to get a name.
- The list is 35 MB with 1.67 million names, and the shapes of the map are 7 MB. Both lie in `folium-catalog/src/atlas` and are made by `tools/places.py` and `tools/shapes.py`. They are data and touch nothing else.
- **The rule.** Each kind has a reach, and that of a town grows with its inhabitants. Inside a town of 50,000 or more, the town, also in a park or on a beach of it. Otherwise the thing whose distance is the smallest part of its reach. Settlements without a known number of inhabitants count with a small reach. Else the nearest settlement within 25 km, as *Near Forks*. Else no name: the position in degrees. The reaches stand in one table in the code, and 35 known positions are a test that was written before it. Six of them get another name than expected and were accepted, each with its reason in `known.tsv`, such as *Pacific Beach State Park* for Seabrook and *Olympic National Park* at the visitor centre of Hurricane Ridge.
- **A list of points knows no outlines.** A photo on the far shore of a long lake can get the name of a beach nearby. So the inspector shows the position too, on hover.
- **The position is the evidence and the name is derived from it.** A table `places` keeps name, region, country and position. Those together are its identity, because the numbers of the list can change. *Forks* and *Near Forks* are two places. Places without a name are one for each cell of 0.1 degrees. The version of list and rule is stored. A newer list has to be applied to all photos in one pass or not at all, and a row that nobody uses any more has to point to its successor, so that saved rules still find their photos. That pass is built with the first newer list.

## 3. Asking

- `Place(id)`, `PlaceNamed(text)`, which looks for words in name, region and country, and `Position(bool)` for *No GPS*. As in ADR 015, what a file does not say is unknown. So a photo without a position is never *not in Forks*: it is one that cannot be decided. `Position` is unknown only for a photo that was not read, or could not be.
- **A search finds names of places, regions and countries**, also of several words, and becomes `PlaceNamed` when it is saved, so later places are found too.
- **Photos without a position, by time.** At a chosen place Folium offers those that were taken within an hour of a photo there, by any camera. It is a suggestion and says so, because the clock of a camera can be on the time of another zone. Photos whose date has no time are left out. It is part of the view and of a pinned view, and cannot be saved in a rule: the button *Smart album* goes away with it.
- `places(filter)` gives each place with its count, one photo that stands for it and the position of the place, never a mean. It goes through the same conditions as every view.
- **At a million photos**, measured on a busy machine before the page was built: every place 0.9 s, the places of one summer 29 ms, the photos of a place 8 ms, a search for a place 23 ms, those near in time 0.6 s. The days of a wide view take 0.4 s, as before.

## 4. The page

- After the mockup: the map, the days below it, the places that are outside the map, *No GPS*, and the photos. A pin has the picture, the name and the count. A click narrows the photos to the place, a second one takes it back. A pin without matches under the present filter is faded.
- **The numbers on the pins follow every filter except the chosen place**, so that the next place can be chosen. The mockup sets all others to 0. A second difference: *No GPS* counts in the same way, and not the whole library.
- **Pins that would cover each other:** a label may stand up to 44 points above or below its place, with a line to it. Without room even there, the places share one label, *Lake Crescent + 2 · 24*. A click on it comes closer until they stand apart. It chooses nothing.
- **The map opens where most photos of the view are**, in an area as far as a day trip reaches (75 km). After that no filter moves it. It moves by itself only to a chosen place that it does not show, and it stays as it was while Folium runs.
- It zooms with +, −, a pinch or a double click. The third button shows all places, across the date line if that is shorter. It moves by dragging. Scrolling belongs to the page, as in the mockup, and the arrow keys to the photos.
- **Below the map** stand the two places with the most photos that it does not show. The mockup always names the same two.
- **The days** are the latest six with photos of the view, or those around a chosen day. Each has twelve bars of two hours, so that no hour is left out. The mockup has ten between 7:00 and 22:00. The bars grow with the number of photos up to the busiest one shown.
- **Photos that nobody has read for this yet** are counted beside the credit. They are never part of *No GPS*.
- **The map that Folium draws**: coasts, lakes and borders from Natural Earth (public domain), in the colours of the mockup's illustration, with the names of large towns from the list. It says *Offline map* and whom the names are from. The names of towns appear from zoom 5 on. Roads, rivers, contour lines and the dotted route of the mockup are left out, because the list has no such data.
- In the inspector: the small map with the pin, the name and the region, and the position on hover. A click goes to Places. Without a position it says so and offers the whole day. **It always is the offline map**, because otherwise each photo that is selected would be reported to MapTiler.

## 5. MapTiler, if Dave says yes

- MapTiler can draw a custom map into ordinary picture tiles. Folium shows those, and needs no web view and no other library. MapLibre has no official release for the Mac, and a web view would bring a browser into the app.
- **One Swift file may go online, and only to `https://api.maptiler.com`.** It asks for tiles by their numbers and sends nothing else. That file checks the host of each request and refuses redirects, which is tested with a recording protocol. The guard reads the source for every known way to the network and allows it in that file only. It is a tripwire and no proof, so it is widened first: today it looks for two names, and it cuts off lines at the `//` of an address.
- **What MapTiler learns:** the internet address and the areas that are looked at. The map opens on the photos, so that is roughly where they were taken.
- Nothing is asked for before Dave has typed a key. It is kept in the Keychain, and never in a log, a report or a file. Tiles are stored by their number, in memory, because a cache of the system would write the key and the visited areas to the disk. The offline map stays below and shows where tiles are missing.
- MapTiler's logo and the names of MapTiler and OpenStreetMap stay visible.  256-pixel tiles count once each against 100,000 a month in the free plan.

## Not in this step

Correcting or adding a position or a name by hand, positions that only Apple Photos, Google Photos, a settings file (XMP) or the telemetry of an action camera knows, trips, areas drawn on the map, and place names in other languages. A shared album must leave positions out (ADR 008), which is for the step that builds sharing.

## What this means for you

| When | Folium does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| A photo has a position | Stores it in the catalog, with the name of the place | **Stored data.** The catalog and its recovery points say where you live, and they are not encrypted by Folium | Names yes, by a later decision |
| You take a photo at home | It gets a pin like any other | Anybody who sees your screen sees it | Easy |
| The nearest thing on the list is wrong | Shows that name | You cannot rename a place yet | Easy |
| A camera without GPS lies beside the phone | Leaves its photos under *No GPS* and offers them by time | It does not copy the position | Easy |
| You photograph in a park or on a beach of a large town | Names the town | Fewer pins, and no name of the park | Easy |
| You choose a place and then *Include by time* | Also shows photos without GPS from within an hour | The clock of a camera can be wrong, so a photo from elsewhere can be among them | One click takes it back |
| Many places lie close together | Gives them one label with the sum | A click comes closer and does not choose | Easy |
| A photo has no position | Lists it among those that cannot be decided in an album *not in Forks* | | Easy |
| An edited version has lost its position | Takes over the stars and not the place | It leaves an album of that place | Easy |
| Photos of one afternoon lie on both sides of a boundary between two names | Shows two pins | | Easy |

## The challenge

A separate Claude read this design before any code and found 15 weak points. All are settled above. The largest: a damaged file would have been stored as *No GPS* for good, the late reading could have asked a card, one failed reading could have put a verified copy in doubt, and a pair that is taken apart would have kept the wrong position.

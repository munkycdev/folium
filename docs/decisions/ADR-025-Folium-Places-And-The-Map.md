# ADR 025 · Places and the map

**27 December 2026** · Under ADR 001, 002, 005, 010, 011 and 015
**Status** · Dave chose the map as the next step. How it is done are working defaults that Dave has not reviewed. Dave decided on 27 December, 11:35 AM Pacific, that Folium may go online to fetch map pictures from MapTiler, and from nowhere else: "Yes, once I enter my key".

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## In three parts

1. **Positions and names**, in the engine. No network.
2. **The page Places**, the small map in the inspector and the ways to them, on a map that Folium draws itself. No network.
3. **Dave's MapTiler map** in the same frame. It needs the network, so it needed Dave's yes and a change to the guard, and it needs his key. Parts 1 and 2 do not wait for it and stay as they are without it.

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
- **The rule.** Each kind has a reach, and that of a town grows with its inhabitants. What counts is the distance as a part of the reach.
  - The town of 1,000 or more that is closest in this way says which country and state it is, or a village if the photo is in one. No settlement of another country or state gives its name.
  - Inside a town of 50,000 or more, the photo is in the town, also in a park, on a beach or in a village of it. A town beside it that is hardly smaller keeps its own name, such as Edmonds beside Seattle.
  - Otherwise the closest thing. One whose inhabitants nobody has counted has a small reach.
  - Else the nearest settlement within 25 km, as *Near Forks*. One with a known number of inhabitants comes before a closer one without.
  - Else no name: the position in degrees.
- The reaches stand in one table in the code. 35 known positions are a test that was written before the rule, and 18 more came with its repairs. Eight of them get another name than expected and were accepted, each with its reason in `known.tsv`, such as *New York City* for a pier in Jersey City and *Olympic National Park* at the visitor centre of Hurricane Ridge.
- **A list of points knows no outlines.** A photo on the far shore of a long lake can get the name of a beach nearby. One beside a river can get the larger town on the other bank, even across a border: the waterfront of Windsor is called Detroit. So the inspector shows the position too, on hover, to a hundredth of a degree.
- **The position is the evidence and the name is derived from it.** A table `places` keeps name, region, country and position. Those together are its identity, because the numbers of the list can change. *Forks* and *Near Forks* are two places with one position. Places without a name are one for each cell of 0.1 degrees. The version of list and rule is stored. A newer list has to be applied to all photos in one pass or not at all, and a row that nobody uses any more has to point to its successor, so that saved rules still find their photos. That pass is built with the first newer list.

## 3. Asking

- `Place(id)`, `PlaceNamed(text)`, which looks for whole words in name, region and country, and `Position(bool)` for *No GPS*. As in ADR 015, what a file does not say is unknown. So a photo without a position is never *not in Forks*: it is one that cannot be decided. `Position` is unknown only for a photo that was not read, or could not be.
- **A search finds names of places, regions and countries** by the beginning of a word, so *wash* finds Washington and *man* does not find Germany. Capitals, accents, hyphens and apostrophes do not matter: *reykjavik* finds Reykjavík and *xian* finds Xi’an. *near* finds everything that is only near a settlement. Other spellings and languages are not known: *Cologne* does not find Köln.
- **Saved, it becomes `PlaceNamed` with a star**, *wash\**, which also finds places that come later. That happens only if a place with photos has the word when it is saved. A search that was pinned before places were known can show more photos than it did.
- **Photos without a position, by time.** At a chosen place Folium offers those that were taken within an hour of a photo there, by any camera. It is a suggestion and says so, because the clock of a camera can be on the time of another zone. Every photo at the place counts for it, also a rejected one or one that a filter hides, and a photo can be offered at several places. Photos whose date has no time are left out. It is part of the view and of a pinned view, and cannot be saved in a rule: the button *Smart album* goes away with it.
- `places(filter)` gives each place with its count, one photo that stands for it, the latest of those with the most stars and a rejected one only if all are, and the position of the place, never a mean. It goes through the same conditions as every view.
- **At a million photos**, measured on a busy machine before the page was built: every place 0.9 s, the places of one summer 29 ms, the photos of a place 8 ms, a search for a place 23 ms, those near in time 0.6 s. The days of a wide view take 0.4 s, as before.

## 4. The page

- After the mockup: the map, the days below it, the places that are outside the map, *No GPS*, and the photos. A pin has the picture, the name and the count. A click narrows the photos to the place, a second one takes it back. A pin without matches under the present filter is faded and cannot be chosen, like a pale card in Explore. If it is chosen already, it stays and can be taken back.
- **The numbers on the pins follow every filter except the chosen place**, so that the next place can be chosen. The mockup sets all others to 0. A second difference: *No GPS* counts in the same way, and not the whole library.
- **Pins that would cover each other:** a label may stand up to 44 points above or below its place, with a line to it. Without room even there, the places share one label, *Lake Crescent + 2 · 24*. A click on it comes closer until they stand apart. It chooses nothing. Places that a closer map would not take apart, such as a town and what is near it, open a menu with their names instead.
- **The map opens where most photos of the view are**, in an area as far as a day trip reaches (75 km). After that no filter moves it. It moves by itself only to a place that was just chosen, in the inspector, below the map or by going back, and that it does not show. It stays as it was while Folium runs.
- It zooms with +, −, a pinch or a double click. The third button shows all places with photos of the view, across the date line if that is shorter. It moves by dragging. Scrolling belongs to the page, as in the mockup, and the arrow keys to the photos.
- **The larger map** (Dave, 30 December 2026: "A larger map"). See *The larger map* below.
- **Below the map** stand the two places with the most photos that it does not show. A chosen place that was moved off the map comes first there, and a click leads back to it. The mockup always names the same two.
- **The days** are the latest six with photos of the view, or those around a chosen day. Each has twelve bars of two hours, so that no hour is left out. The mockup has ten between 7:00 and 22:00. The bars grow with the number of photos up to the busiest one shown. While a day is chosen, the others say 0. A chosen day takes the place of a chosen month, because both are the date of the view.
- **Photos of which Folium does not know it** are counted beside the credit, as *Not known for 3 photos*: those that nobody has read for this yet and those that could not be understood. They are never part of *No GPS*.
- **What was deleted at its source** has the places and days of those photos only.
- **An album from a pin follows that one place** and not what is near it. It keeps the name of the place when the last photo there is gone.
- The preview of a month in the timeline names no places yet.
- **The map that Folium draws**: coasts, large lakes and borders from Natural Earth (public domain), in the colours of the mockup's illustration, with the names of large towns from the list. It says *Offline map* and whom the names are from. The names of towns appear from zoom 5 on. Roads, rivers, small lakes, contour lines, the north arrow, the names of seas and parks and the dotted route of the mockup are left out, most of them because there is no such data in the app. So close in there is little more than land and the pins. Far out the world is drawn again beside itself, as online maps do, and each pin stands on it once.
- In the inspector: the small map with the pin, the name and the region, and the position on hover. A click goes to Places. Without a position it says so and offers the whole day, which photos with a position do not need. **It always is the offline map**, because otherwise each photo that is selected would be reported to MapTiler.

### The larger map

On the page the map is a strip, 224 to 430 points high. *Larger map*, in its upper left corner, gives it the whole window. *Smaller map* at the same place, or Escape, brings the page back. The mockup has no such button. What follows was chosen without Dave:

- **It is the same map.** The middle, the zoom, the turn and the tilt stay, and more of the area comes into view around it. It never begins anew.
- Everything else goes, as in Focus: the header, both bars at the left, the days, the photos and the buttons of the window. A window whose map is large cannot be moved, because a drag at its upper edge moves the map.
- **A click on a place chooses it and the map stays large.** At the lower edge a button then says *Show 11 photos* and leads back to the page, where they are. Somebody who presses Escape instead finds them there too.
- **No key reaches the photos**, because none is on the screen. So no key can rate or flag one by mistake. Command-K leads back to the page and to the search, and Command-[ to where somebody was before.
- **Scrolling zooms** there, with the wheel or two fingers, to where the pointer is, as on most maps of the web. On the page it still scrolls the page.
- When MapTiler stops working, the reason stands at the lower edge. The names of GeoNames, MapTiler and OpenStreetMap stay visible.
- It ends with the page. Whoever comes back to Places, or opens Folium again, finds the small one. A card that is put in ends it as well, and its question shows.
- **With the map of MapTiler it asks for more.** A window of 1400 × 860 took 30 to 45 more pieces than the strip, one of 2560 × 1400 70 to 95 more (measured with a made up map). What was fetched for the strip is not fetched again.
- On a screen that gives the map more than 4096 real pixels in width or height, such as a 5K display, the engine draws it a little coarser and macOS enlarges it.

One review found five things. Repaired: an Escape that went to the timeline of the Catalog, pins that would have stood up to 24 points off a peak because the net of heights got coarser with the size, a dead wheel, and a check that could not have shown a moving window. Written down: the 5K display.

## 5. MapTiler

- **The map has relief, and can be tilted and turned** (Dave, 29 December 2026, 9:04 PM Pacific). ADR 033 says how it is drawn and what holds the part that draws it. The first two ways are gone: finished pictures of the custom map, which MapTiler gives only with a paid plan and which nobody had tried with a real key, and *the bare map* with land and water alone, which Dave had for one evening.
- **One Swift file goes online, and only to `https://api.maptiler.com`:** `MapTiler.swift`. It asks for the pieces of the map that have a name in ADR 033, and sends the key and nothing else. It refuses every answer that leads to another address, gives up after 30 seconds, keeps no cookie and writes nothing to the disk. In the installed app only a service of its own can use this file (ADR 028, *The online map*). Its tests put a recorder in the place of the network.
- **The guard knows that file by its checksum**, so no change to it passes without a change to the guard, which a Claude that did not write it checks. In every other file it refuses the names that lead to a network, each address that is not a file's, and each framework that is not on a list, such as MapKit. WebKit is allowed in one file, which it knows by its checksum too (ADR 033). It reads the source and is a tripwire and no proof. The addresses of the copyright pages stand in the same file and are only handed to the browser, once somebody clicks on one. The key is never part of a description, so it cannot get into a log.
- **What MapTiler learns:** the internet address and the areas that are looked at. The map opens on the photos, so that is roughly where they were taken.
- **Nothing is asked for before Dave has typed a key.** The style is asked for first and alone, so a wrong key is sent once. Only when it has come does the page change and the key go into the Keychain, so a wrong one is never kept. A text that cannot be a key is not sent. One that is typed without a connection is not kept either and has to be typed again. Closing the dialog drops a key that is still being tried.
- **The key** is in the Keychain of the Mac, not in iCloud, and never in a log, a report or a file. The mockup forgets it when the page closes, which an app does not need. *Remove key* takes it out at once, without a question. *Use offline map* leaves it there and asks for nothing, also after a restart, until *Use Folium* is pressed. Folium has no lasting signature yet, so macOS asks for the password of the Mac before another build may read the key. When that is denied, *Use Folium* asks again, or the key can be typed once more. Each build has an entry of its own in the Keychain, so that a typed key can always be kept. An entry of an older build stays until *Remove key* is pressed. macOS never lets another build remove it, so Folium empties it and calls it *removed*, and macOS asks for the password before that too.
- **What is asked for:** only what the map shows, and nothing more once another page is open. None of it is kept on the disk, because a cache of the system would write the key and the visited areas down, and the terms of MapTiler allow no store. How many requests that takes is in ADR 033.
- **The offline map stays until the other one is complete.** When MapTiler refuses the key, or the month is used up, or nothing comes at all, the page goes back to it, says why in one line and offers *Retry Folium*. Without a connection it tries again by itself when the map moves, at most every 30 seconds. After a refusal, or when MapTiler was asked too often, it does not.
- The inspector's small map is always the offline one, so that looking at photos asks for nothing.
- MapTiler's logo and the names of MapTiler and OpenStreetMap can always be seen on its map. Its free plan asks for them.
- **Checked against MapTiler:** the form of the address is from its documentation, and a request with a made-up key is answered with 403, which Folium takes for a refusal. Dave's own key was refused at first (29 December), because the free plan has no finished pictures of a custom map. With the same key the style and the squares of map data are answered, as a command that Dave ran has shown. MapTiler names its reason in the header `statustext`: *Key usage restricted* for a key that is locked to websites or other apps, *Invalid key* for one that it does not know, and *… not allowed* for a good key whose plan does not include what was asked for. Folium now tells them apart in its own words, says beside the field that a locked key does not work, and no longer asks for a "browser key". An app sends no website, so any lock of that kind shuts it out. A key without a lock works for anybody who has it, and one that is locked to the User-Agent `Folium` works here too. The free plan has one key, so a website that uses the same one loses its lock. **NOT VERIFIED:** the map in the app with a real key. No check has one. The checks of the window use a painted map and never the network.

## Not in this step

Correcting or adding a position or a name by hand, positions that only Apple Photos, Google Photos, a settings file (XMP) or the telemetry of an action camera knows, trips, areas drawn on the map, and place names in other languages. A shared album must leave positions out (ADR 008), which is for the step that builds sharing.

## What this means for you

| When | Folium does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| A photo has a position | Stores it in the catalog, with the name of the place | **Stored data.** The catalog and its recovery points say where you live, and they are not encrypted by Folium | Names yes, by a later decision |
| You take a photo at home | It gets a pin like any other | Anybody who sees your screen sees it | Easy |
| You are at a border or beside a river | Goes by the closest town for its size | Now and then the larger town on the other side gives its name | Easy, with a newer rule |
| The nearest thing on the list is wrong | Shows that name | You cannot rename a place yet | Easy |
| A camera without GPS lies beside the phone | Leaves its photos under *No GPS* and offers them by time | It does not copy the position | Easy |
| You photograph in a park or on a beach of a large town | Names the town | Fewer pins, and no name of the park | Easy |
| You choose a place and then *Include by time* | Also shows photos without GPS from within an hour | The clock of a camera can be wrong, so a photo from elsewhere can be among them | One click takes it back |
| Many places lie close together | Gives them one label with the sum | A click comes closer and does not choose | Easy |
| You enlarge the map and choose a place | Keeps the map large and offers *Show 11 photos* | The photos are one click away, and not beside the map | Easy |
| You scroll over the large map | Zooms to the pointer | It does not move the map sideways. For that you drag | Easy |
| You enlarge MapTiler's map | Asks for 30 to 95 more pieces, by the size of the window | Your free plan has 100,000 a month | Easy |
| A photo has no position | Lists it among those that cannot be decided in an album *not in Forks* | | Easy |
| You enter your key for MapTiler | Asks it for what the map shows | **MapTiler learns where you look**, and the map opens where most of your photos were taken | *Use offline map* or *Remove key* |
| An edited version has lost its position | Takes over the stars and not the place | It leaves an album of that place | Easy |
| Photos of one afternoon lie on both sides of a boundary between two names | Shows two pins | | Easy |

## The challenge

A separate Claude read this design before any code and found 15 weak points. All are settled above. The largest: a damaged file would have been stored as *No GPS* for good, the late reading could have asked a card, one failed reading could have put a verified copy in doubt, and a pair that is taken apart would have kept the wrong position.

After it was built, two more read the code and looked for choices that were not written down. They found 11 faults with a consequence, all repaired, and 12 such choices, which are now above. The largest: on a large library the late reading would have searched the whole drive for each batch, a large town gave its name to its neighbours across a border, and a town and what is near it could never be chosen apart. One more look at these repairs found 7 things, among them that villages at a border had got the wrong country by the first repair.

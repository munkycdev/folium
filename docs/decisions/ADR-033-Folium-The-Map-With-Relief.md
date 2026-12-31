# ADR 033 · The map with relief

**Status** · Dave decided the direction on 29 December 2026. The bare map (ADR 025) had just been installed: "Well that's disappointing. I'm sad that I can't change the angle and see contours, etc. That's really what I was most interested in". Then, 9:04 PM Pacific, on a card: **"Raised mountains, in a closed-off part"**. The card said that this adds the web map engine MapLibre and loosens one safety check for it, a web view in its own process that sees no photos and is built to contact only MapTiler, and that the photos stay offline. How it is done are working defaults that Dave has not reviewed.

**Replaces** what ADR 025 says about the drawing of the online map (*The bare map* and the pictures of squares), and what ADR 028 says about what Folium can ask the map service.

## What Dave gets

The map *Folium* as it was made in MapTiler's editor: relief, hill shading, contours, water, woods, roads, borders and names. It can be tilted and turned. The photos stand on it as pins.

## Three programs, and what each one can do

| Program | Rights | Has | Has not |
| --- | --- | --- | --- |
| **Folium** | reads the picked folder, offline | photos, catalog, pins | network, web view |
| **FoliumMap**, the service of ADR 028 | goes online | the key, the one file that asks MapTiler | photos, web view |
| **FoliumRelief**, new, an extension with a view of its own (ExtensionKit) | the sandbox, and the right to go online, without which macOS shows no web view | the web view, MapLibre, one page | photos, places, the key |

1. **The page asks Folium, and nobody else.** It knows only addresses of a scheme of its own. A request goes from the page to Folium, from there to FoliumMap, and FoliumMap asks MapTiler. macOS would let FoliumRelief go online: without that right the process of a web page ends at once, as a trial on Dave's Mac showed. So the part with the engine has no key, and what holds it is WebKit's rules. The part with the key has no engine.
2. **What holds the page.** The content policy allows only its own scheme, also for its worker. A rule list blocks every other address. Every way to another page is refused, no window opens, and the page has no link to click. WebRTC and WebTransport are taken away before a script runs, because no rule of WebKit covers them. In a trial a server on the same Mac heard nothing in 29 ways out. The rehearsal tries them again in the finished app.
3. **Pieces have names, and nobody can write an address.** There are five kinds: the style, a set of squares, a square, letters and symbols. FoliumMap reads the name strictly and makes the address itself, always at MapTiler.
4. **The key never reaches the page.** MapTiler writes it into the style and into the description of each set. FoliumMap builds both anew from what the page needs, with Folium's addresses. If the key is still in there, it hands nothing on. A source that is not at MapTiler is left out with its layers.
5. **The page does not learn where photos were taken.** It learns what the map shows, which MapTiler learns too. *Show all places* tells it the corners of an area. The page reports how it projects and a net of heights, and Folium computes where each pin stands. In steep ground a pin can be some points off, most at the edge of the map.
6. **FoliumRelief gets no mouse and no key.** Folium draws everything that can be clicked, takes the hand of whoever moves the map and passes on the movement. So the page can never catch what somebody types.

## The camera

- **The page has it, and Folium follows.** The engine changes zoom and tilt itself so that nobody ends up inside a mountain. If Folium had a camera of its own, the pins would drift. Folium says what the hand did, and takes over where the page says that it is.
- **Drag** moves the map along the ground. **Pinch**, double click, *+* and *−* come closer or go away, as before. The wheel and two fingers still scroll the page Places.
- **Tilt and turn:** drag with the right button, or with Control held. Sideways turns, up and down tilts. Two fingers turn on a trackpad. A compass shows the direction and puts north up. A button *2D* or *3D* leads straight above, or to 55 degrees.
- The tilt goes from 0 to 70 degrees. The first look takes tilt and height of the relief from Dave's style.
- *Show all places* keeps tilt and direction. So does a visit to another page, and the offline map in between, which always lies flat with north up.
- Pins stand upright and are never hidden by a mountain. A pin behind the one who looks is not shown. While no height is known for a place, it has no pin.

## Around it

- The offline map shows until the map with relief is complete, and the button says *Loading Folium…*. It is back when something fails: the key, the limit of the month, no connection, a part that macOS does not start, or a page that ends or says nothing for too long. While somebody can see the map, Folium starts the part again twice, and then says what is wrong. A new map may take up to two minutes, as long as something of it keeps coming.
- **Two small things:** a double click and the buttons count each click, also quick ones. Without any place the map shows the world, and goes to the first place that comes.
- Somebody who leaves the page Places ends the part and everything that is under way.
- Pieces are kept in memory only, up to 150 MB, and for as long as Folium is open.
- **It needs many more requests:** a fresh view asks about 30 times when it lies flat and up to 100 times with a steep tilt. The bare map asked 6 times. The free plan has 100,000 a month. Folium waits until the map has been still for 150 ms, has at most eight under way, and asks for nothing twice.
- MapTiler's logo and the names of MapTiler and OpenStreetMap stay visible, drawn by Folium.
- **MapLibre GL JS 6.23.1** (BSD 3-Clause) is in the repository as two files, unchanged, with its licence. It is not fetched when Folium is built.
- A Folium that was started from its source has no such part and shows the offline map. Its settings say so.
- What the bare map brought, the reader of map data and the drawing, is taken out again.

## How it is checked

- Swift tests on every computer: the pins from a projection and a net of heights, the names of pieces, what each answer of MapTiler does, that the key is taken out, and what Folium does when the page is slow, wrong or gone.
- **The rehearsal of the installed app** on a Mac of GitHub uses a made up MapTiler with a mountain, contours, names and a red ring around the top. The colours of the style have to be there, and the pin of a photo has to stand in the middle of the ring: at first, turned and tilted with a mouse, and from straight above. The page says what it has drawn. A picture of the window is looked at too, but GitHub's virtual Macs show a page with three dimensions as a white area. So the screen itself was looked at on Dave's Mac. The page tries every way out that we know, and a server on the same Mac has to hear nothing.
- The rehearsal also makes the map as large as the window and looks for the ring under the pin there (ADR 025, *The larger map*).
- **The window checks of Places** run without the other program. A stand-in obeys the same orders, with a camera and a mountain of its own. The expected places of pins and marks were computed apart from both.

## The guard

It allows WebKit in the one file of FoliumRelief and nowhere else, ExtensionKit there and in the one file of Folium that shows it, and the rights of the new program. It keeps the checksum of that file, of the page and of the engine, and of the three files that say what MapTiler is asked and that take the key out of its answers. A page or a script anywhere else in the app is refused.

## Later

Searching for a place. The direction of a photo.

## The challenge and the review

A separate Claude found 12 weak points in the design before there was code. The worst: Folium was to hold the camera while the engine moves it too, so the pins would have drifted. Another Claude read the finished code and ran the page, and found 14 faults, which are repaired: a double click did not come closer, *Loading Folium…* could stay for ever, a click on a place threw the tilt away, and the guard did not cover the list of what can be asked.

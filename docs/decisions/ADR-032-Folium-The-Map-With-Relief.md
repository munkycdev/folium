# ADR 032 · The map with relief

**Status** · Dave decided the direction on 29 December 2026. The bare map (ADR 025) had just been installed: "Well that's disappointing. I'm sad that I can't change the angle and see contours, etc. That's really what I was most interested in". Then, 9:04 PM Pacific, on a card: **"Raised mountains, in a closed-off part"**. The card said that this adds the web map engine MapLibre and loosens one safety check for it, a web view in its own process that sees no photos and is built to contact only MapTiler, and that the photos stay offline. How it is done are working defaults that Dave has not reviewed.

**Replaces** what ADR 025 says about the drawing of the online map (*The bare map* and the pictures of squares), and what ADR 028 says about what Folium can ask the map service.

## What Dave gets

The map *Folium* as it was made in MapTiler's editor: relief, hill shading, contours, water, woods, roads, borders and names. It can be tilted and turned. The photos stand on it as pins.

## Three programs, and what each one can do

| Program | Rights | Has | Has not |
| --- | --- | --- | --- |
| **Folium** | reads the picked folder, offline | photos, catalog, pins, the camera of the map | network, web view |
| **FoliumMap**, the service of ADR 028 | goes online | the key, the one file that asks MapTiler | photos, web view |
| **FoliumRelief**, new, an extension with a view of its own (ExtensionKit) | the sandbox, and the right to go online, without which macOS shows no web view | the web view, MapLibre, one page | photos, places, the key |

1. **FoliumRelief never asks the network, although macOS would let it.** Its page knows only addresses of a scheme of its own. A request goes from the page to Folium, from there to FoliumMap, and FoliumMap asks MapTiler. So the engine that reads complicated data from outside has no key and no way out, and the part that has both has no engine. A trial on Dave's Mac showed why the right cannot be left out: without it the process of the page ends at once.
2. **Two locks hold the page.** Its content policy allows only its own scheme, and a rule list of WebKit blocks every other address. Any navigation away from the page is refused, and it opens no window.
3. **Folium passes requests on without reading what comes back.** It hands FoliumMap only paths that are on a list, and FoliumMap checks the list again: the style of Dave's map, its symbols, tile sets by name and three numbers, and letters by font and range. Nobody can name a host.
4. **The key never reaches the page.** MapTiler writes it into the style and the descriptions of its tile sets. FoliumMap takes it out before it passes them on.
5. **The page does not learn where photos were taken.** It learns the camera, which is what MapTiler learns too. After each picture it reports how it projects, and for the area on the screen a net of heights. Folium computes itself where each pin stands. A pin can be a few points off in steep ground, because the net is coarse.
6. **FoliumRelief gets no mouse and no key.** Folium moves the camera and draws everything that can be clicked. So a page can never catch what somebody types.

## The camera

- Folium has it: the middle, the zoom, the direction and the tilt. The page only draws it. The offline map uses the middle and the zoom, and always lies flat with north up.
- **Drag** moves the map along the ground. **Pinch**, double click, *+* and *−* come closer or go away, as before.
- **Tilt and turn:** drag with the right button, or with Control held. Sideways turns, up and down tilts. Two fingers turn on a trackpad. A button with a compass shows the direction and puts north up again. A button *3D* or *2D* tilts and flattens the map.
- The tilt goes from 0 to 75 degrees. The first look takes the tilt and the height of the relief from Dave's style.
- *Show all places* keeps tilt and direction.
- Pins stand upright and are never hidden by a mountain. A pin behind the horizon is not shown.

## Around it

- The offline map shows until the first picture of the map with relief is complete, and again when something fails: the key, the limit of the month, no connection, a web view that macOS does not start, or a page that ends. Then Folium says which, once.
- Somebody who leaves the page Places ends the extension and everything that is under way.
- Tiles are kept in memory only.
- **It needs many more requests:** contours, relief, landforms and names are tile sets of their own. A new view asks about 60 times, where the bare map asked 6 times. The 100,000 of the free plan are then some 1,600 new views in a month. When they are used up, MapTiler says so and Folium goes back to the offline map.
- MapTiler's logo and the names of MapTiler and OpenStreetMap stay visible, drawn by Folium.
- **MapLibre GL JS 6.23.1** (BSD 3-Clause) is in the repository as three files, unchanged, with its licence. The guard knows their checksums. It is not fetched when Folium is built.
- A Folium that was started from its source has no extension and shows the offline map. Its settings say so.
- What the bare map brought, the reader of map data and the drawing, is taken out again.

## How it is checked

- Swift tests on every computer: the camera, the pins from a projection and a net of heights, the list of paths, what each answer of MapTiler does, and that the key is taken out.
- The page is tried in the extension itself, in the rehearsal of the installed app on a Mac of GitHub, with a made up MapTiler that has a style with relief, a hill, contours and a font. The rehearsal looks at the colours of the window, tilts the map with a mouse, and checks that the pin of a photo stays on the top of the hill. It tries to reach a server of its own from the page, which must fail in every way it knows.
- The window checks of Places, which run without a bundle, use a stand-in that draws painted ground from the same camera.

## The guard

It allows WebKit in the files of FoliumRelief and nowhere else, ExtensionKit there and in the one file of Folium that shows it, the entitlements of the new program, and the three files of MapLibre by their checksums. Nothing else changes.

## Later

A larger map, searching for a place, and taking the direction of a photo into account.

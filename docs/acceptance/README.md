# What the window must look like and do

Each screen has a file here that says where its parts belong, which colours they have and
what clicks and keys must do. `tools/look.py` uses the running app and compares. It runs on
GitHub's Macs, for each pull request on the screens that the change can reach, and every night
on all of them (ADR 011, *Which window checks run*). Numbers come from the mockup at 1400 × 860.

A screen is finished when its checks pass **and** every row below that belongs to it has a
check. Without a run the result is `UI NOT VERIFIED`, never a pass. The same goes for a check
that could not be done, because the screen was locked or another app was in front.

The step `card` puts the sample card in, takes a card out or brings the one of the trip back `emptied`, and `source` lets a source have a photo `back` that was deleted there, or `all` of them, and `album-error` lets a change to an
album fail, because nobody clicks for that. `choose` opens the menu of a
part with Control and a click, and does what one of its entries does, and `pick` does so with a
button that has a menu. `hold` presses a key and stays on it. `at-once` types faster than any window can answer, `leave-and-return` lets another window have the keys for a moment, and `wait-for-menu` waits until a menu is open. `catch` waits for a part that stays only for a moment, and the next step sees the window as it is then. `keep` before it holds such a part until the next `wait`, because a slow Mac can miss it. `drag-to`
drags one part onto another. macOS gives a drop to whatever window lies there, so the window
first moves to a free place. Without one, or while somebody uses the Mac, the result is
`NOT VERIFIED`. `drive` connects or removes the archive drive. `export-folder` lets the folder for exports be `gone`, `full`, on another disk (`other-disk`) or `good` again, and the fact `exports` lists the names in it. `helper` lets the program that develops photos `stop`, stop each time it starts (`broken`), or work again (`repaired`), and `wait-for-edits` waits until the pictures of chosen versions are finished. `drive-changes` counts everything but reading that was ever asked of the drive. The fact `in-NAME` is how many photos an album holds, and `first-photo` is the
name of the first one. `moved`, `in-duplicates` and `in-undated` count what has moved on the drive and what lies
in its two folders.

A check with `"bars": true` sees the scroll bars that macOS always shows with a mouse attached. All others hide them, as the mockup does.

A click on a row of a system list needs an unlocked screen. Such a check moves the pointer first,
so that it counts as not verified behind a locked one.

Numbers can all be right while a page looks wrong. `--shots` with `--look` therefore keeps a
picture of what each check ends with, to be compared with the mockup before a screen is shown.
These pictures leave out that the window is blurred behind a dialog. A picture of the whole
screen on GitHub's Mac showed that it is.

| Screen | Checks |
| --- | --- |
| Catalog | `catalog.json`: 72 positions, 18 colours, 132 checks of what clicks and keys do |
| Explore | `explore.json`: 61 positions, 11 colours, 35 checks of what clicks and keys do |
| Places | `places.json`: 10 positions, 5 colours, 58 checks of what clicks, keys and drags do. For the map of MapTiler they use painted squares. The land is drawn by Folium, so it has the colours of the mockup and not its lines |
| Import | `import.json`: 5 positions, 2 colours, 13 checks that a card is never read without an answer. `importing.json`: 3 positions, 3 colours, 23 checks of every state of the page and of choosing files. The mockup has no such page, so the numbers come from its dialogs |
| A card without the drive | `trip.json`: 11 checks that its photos can be seen and rated, and that Folium says which card to keep. They use the page Import and the Catalog, so their places are checked there |
| Choosing items from a card | `choosing.json`: 1 position, 14 checks that its photos stand under their days and what clicks and keys choose. The mockup has no such dialog |
| Archive status | `archive.json`: 11 positions, 6 colours, 19 checks of what clicks and keys do |
| Identical pictures, Undated, Add date | `moves.json`: 36 checks. The mockup has no such dialogs, so they follow its others |
| Photos deleted at their source | `departed.json`: 17 checks of the line in Archive status, the view behind it, and what the Catalog leaves out. The mockup has none of this |
| Album details | `albums.json`: 18 checks, two of them with positions, one with colours |
| Rule editor | `rules.json`: 8 positions, 3 colours, 14 checks of what clicks and keys do. The mockup has no such dialog, so the numbers come from its others |
| RAW and JPEG side by side | `beside.json`: 3 positions, 3 colours, 9 checks. The mockup does not show it, so it has the frame of its Compare |
| Sharp pictures of RAW files | `soft.json`: 2 positions, 1 colour, 7 checks with a made up RAW file that has a small picture of its camera inside. A RAW file of a real camera is NOT VERIFIED |
| Edit | `edit.json`: 44 positions, 16 colours, 38 checks of what clicks and keys do, from opening a photo to the version that the Catalog shows |
| Crop | `crop.json`: 6 positions, 1 colour, 17 checks of straightening, turning and the frame over the photo. The mockup has only the four shapes, so the rest follows its panel |
| Curve, colors, detail | `color.json`: 1 position, 14 checks of the curve, whites and blacks, ranges of color, grading, sharpening, noise and the actual size. The mockup has none of these, so they follow its panel |
| Masks | `masks.json`: 17 checks of the gradient, the oval and the brush, their handles, the veil, the menu of a mask, its keys, and that masks stay on the photo when it is turned, left or saved. The mockup has none of this, so it follows the panel and the frame of the crop |
| Own presets | `presets.json`: 1 position, 10 checks of saving, applying, changing, renaming, putting away and bringing back. The mockup has only its five, so these follow them |
| Edit without the drive | `away.json`: 1 position, 6 checks of opening the smaller copy, of what waits for the original, of its return, and of the copies that are made in the background. `wait-for-small` waits for that of the open photo, and `small-copies` lets Folium make them. The mockup has no such state |
| Export | `export.json`: 14 checks of the dialog, of the ways to it, and of the names that lie in the folder afterwards. The folder exists only in memory. The mockup has no such dialog. The folder window of macOS itself is NOT VERIFIED |
| The app to double-click | `own-start.json`: 7 checks of the first page and of what it says when something is wrong. `own.json`: 18 checks with a made up folder that leaves, moves and changes. The mockup has no such pages. `tools/bundle.py --try` starts the real bundle in its sandbox on a made up folder, twice, and with `--with-map` a third time for the online map with a made up MapTiler |
| First look | `first-look.json`: 4 positions, 11 checks, all on a real read-only disk image with made up files. No page may say that something is archived. `tools/first_look.py --synthetic` tries 14 ways to change the image and prints the table. The mockup has no such page |
| Playing | `movies.json`: 17 checks of videos and a Live Photo in Quick Look. The mockup shows only stills. NOT VERIFIED by them: that sound is heard, because they are silent, that the picture moves, because their pictures show only the still below it (a photo of the window on Dave's Mac did, on 28 December), and that a video goes on from the drive when its card is given back |
| Suggested tags | `tags.json`: 20 checks of what stands below the keywords, of the search and its near words (ADR 043), the dialog and a Smart Album, with a made up model that sees the sea in every photo and a dog in every third. `tagger` turns it `on`, `off` or `slow`, lets the Mac be `unplugged` or its AI be `switched-off`, and `wait-for-tags` waits until it has seen all photos. The mockup does not show suggestions, so they follow its keywords. What the AI of macOS says is NOT VERIFIED here, because GitHub's Macs have none. Near words come from a made up list of three pairs. `tools/meanings.py` tries the real one |
| People & pets | `people.json`: 5 positions, 1 colour, 39 checks of the page, of the inspector, of a search for a name, of *Who is this?*, of the page of a person, of joining, taking off and erasing, and of the switch. Who is in a picture is played along: the first letter of its checksum says it, so the faces are only places in painted pictures. `finder` turns the looking `on` or `off`, lets macOS be too old (`old-system`), give no answer (`failing`) or mix two people (`mixing`), and the Mac be `unplugged`, and `wait-for-faces` waits until all photos were looked at. The mockup has only three cards there, so the rest follows its other pages. What macOS finds in photos of people is NOT VERIFIED |
| Shared | `shared.json`: 10 positions, 6 colours, 31 checks of the page, its dialogs and the guest preview, with a site that exists in memory only. `site` lets it answer, be `offline`, `refuses` everything or takes no entry (`refuses-entries`), `guest-sees` is what that site shows for the code on the page, and `copied` what could be pasted. Six of them play the installed app: `shares` says what it finds of the list of shared albums, which can be damaged with a `copy`, `lost`, or `taken` by another Folium, and of the site, which may not know this Mac (`stranger`) or have something of `others` |

## PRODUCT.md, line by line

**Checked** names the check in `catalog.json` that proves it, or the engine's own test.
**Built** means that it exists and nothing proves it in the running app. **Missing** means
that it does not exist.

### Window and Catalog

| PRODUCT.md asks for | State |
| --- | --- |
| Rail for Catalog, Explore, Edit and Shared, with an indicator | Checked: `places`, `module` |
| Aperture with one copper blade | Built. The blade follows the active module. Compared by eye, no check |
| The same mark as the icon in the Dock (Dave, 27 December 2026) | Checked: `app-icon` |
| Sidebar beside the rail, which can be filtered, folded and hidden | Checked: `sidebar`, `sidebar-filter`, `section` |
| Keeps selection, filters and position across navigation | Checked: `module`, `history` |
| History | Checked: `history` |
| Uniform grid, adaptive grid and list | Checked: `layouts` |
| Size of the tiles | Checked: `size` |
| One entry for each capture, files apart in the inspector | Checked: engine tests, `tabs` |
| Inspector that can be hidden | Checked: `inspector` |
| Inspector that can be resized | Checked: `resize-panels` |
| Selecting several photos | Checked: `select`, `several-look`, `keep-first`, `select-box`, `select-all-key` |
| Sorting, from the menu and the headings of the list | Checked: `sort`, `headings`, `heading-archive` |
| Capture folders | Checked: `folders` |
| Ratings and flags, by key and click | Checked: `rate-key`, `rate-click`, `rate-tile`, `rate-quickly`, `flag-key`, `flag-click` |
| Keywords | Checked: `tag`, `keywords-dialog`, `keywords-edit` |
| Lightbox across screens | Checked: `lightbox`, `lightbox-look`, `lightbox-empty`, `albums/drop-lightbox`, `explore/drop-lightbox` |
| Albums, made, filled and emptied by hand | Checked: `album-new`, `album-dialog`, `menu-take-out`, `albums/drop-album`, `albums/drop-row`. Nobody has seen the picture under the pointer during a drag |
| Compare | Checked: `compare`, `compare-look`, `compare-many`, `compare-winner`, `compare-arrows`, `compare-marks`. It shows the large previews |
| Zoom to the actual size of the original | Checked: `zoom`, `zoom-without-drive`, `zoom-compare`, and Swift tests |
| Rejecting photos without losing them | Checked: `reject-key`, `reject-place`, `reject-filter`, `reject-click`, `reject-quick-look`, `reject-list`, engine tests |
| Going on to the next photo after a rating | Checked: `next-after`, `next-quick-look`, `next-unrated` |
| Taking back several changes | Checked: `take-back`, `undo-steps`, `undo-button`, `albums/undo-album`, `albums/undo-last` |
| Quick Look | Checked: `quick-look`, `quick-look-place`, `quick-look-keys`, `sharp`. It shows the large preview until Z asks for the original |
| Pinned views | Checked: `pin` |
| Search for names, keywords, cameras, lenses, dates and kinds | Checked: `search`, `search-words`, `search-after-leaving`, `tag`, engine tests |
| Search for places | Checked: `places/search`, engine tests |
| Filters for format, camera, rating and archive | Built |
| Filters by colour label | Missing. The dots among the filters are the colours of photos, as in the mockup |
| Colours of photos in Explore and among the filters | Checked: `colours-look`, `colours-choose`, `filter-colour`, `colour`. NOT VERIFIED by them: real photos, and the line that says how many are not measured yet |
| Series of similar shots | Checked: `series-look`, `series-compare`, `series-menu`, engine tests with made up scenes. Missing: piles, and taking a photo out of a series (ADR 042). NOT VERIFIED by them: real photos |
| Keyboard for everything in the grid | Checked: `arrows`, and the keys above |
| Names for VoiceOver | Checked: `names`. Nobody has listened to VoiceOver |
| Reduced motion | Built. The window does not animate |

### Capture timeline

| PRODUCT.md asks for | State |
| --- | --- |
| Follows capture time, hides for other orders, comes back on request | Checked: `sort` |
| Groups by day, month or year, and by hour for one day | Checked: Swift tests |
| A preview with pictures, date, videos and flags | Checked in part: `timeline-hover` proves that it appears with pictures, `timeline-gone` that a search may take its photos away |
| Dragging moves the grid and keeps the selection | Checked: `timeline-drag` |
| Home and End | Checked: `timeline-keys` |
| Arrow keys on the timeline | Checked: `timeline-steps` |
| Escape cancels a drag | Checked: `timeline-escape` |
| Marks the destination for a moment | Checked: `timeline-steps` |
| Going to an exact date | Checked: `go-to-date`, and Swift tests for the nearest day. The mockup has no such dialog |
| Expanding a period | Checked: `timeline-open`, and Swift tests for years, months, days and hours, and for scrolling away |
| Fast at a million photos | Checked for the engine's queries only |

### Explore

| PRODUCT.md asks for | State |
| --- | --- |
| Suggestions that wait for a decision | Checked: `suggestion` |
| Time, seasons, time of day, cameras, lenses, keywords | Checked: `timeline-look`, `timeline-choose`, `seasons`, `hours`, `gear`, `subjects` |
| Photos of this day in other years | Checked: `anniversary` |
| Places on a map | Checked: `places/pins`, `choose`, `together`, `one-spot`, `pale`, `way-back`, `world`, `outside`. The map is drawn by Folium and needs no network |
| Dave's MapTiler map | Checked with painted squares: `places/online-*`, and Swift tests. Dave used it with the real key on 30 December 2026 |
| A map in the whole window | Checked: `places/large*`, and with the real page by `tools/bundle.py --try --with-map` |
| A way to items without a position | Checked: `places/no-gps`, `inspector-none` |
| Trips | Checked: `trips-look`, `trips-choose`, `trips-homeless`, engine tests with made up lives |
| People by name | Checked: `people/*`, and engine and Swift tests. NOT VERIFIED: real faces |
| Pets by name | Missing. No part of macOS tells them apart, and the page says so |
| Recently rediscovered | Missing. The page says why: `honest` |
| Combining filters, and saving them as a rule | Checked: `combine`, `smart-album` |
| Keeping what was chosen on the way to the Catalog | Checked: `to-catalog` |

### Other parts

| PRODUCT.md asks for | State |
| --- | --- |
| A card always asks, and nothing is read before the answer | Checked: engine contract, `not-now`, `escape`, `return`, `elsewhere` |
| Importing everything, or chosen items | Checked: `import/import-new`, `importing/select`, `importing/finished` |
| An import that stops, waits or goes wrong says so | Checked: `importing/wrong-drive`, `needs-card`, `resume`, `problem` |
| Archive coverage apart from source coverage | Checked: `archive/coverage`, `archive/waiting`, `archive/attention` |
| Start a catalog, or restore one | Missing in the window |
| Edit: straighten, turn by quarters, move and draw the crop | Checked: `crop/straighten`, `crop/turn`, `crop/corner`, `crop/free`, `crop/move`, `crop/escape`, `crop/before`, and Swift tests of the frame. With VoiceOver the arrow keys move it, and adjusting makes it larger or smaller. Nobody has listened to that |
| Edit: adjustments, presets, crop, before and after, undo, versions | Checked: `edit/edit-slide`, `edit-preset`, `edit-crop`, `edit-split`, `edit-save`, `edit-choose` |
| Edit: RAW | Checked with a synthetic DNG: `edit/edit-raw`. No RAW file of a real camera was tried. **NOT VERIFIED** |
| Edit: the camera's JPEG at hand for comparison | Checked: `beside.json`. ⇧C shows both files side by side, and in Edit the title opens the other file |
| Edit while the drive is away | Checked: `away.json`, and Swift and Rust tests that the instructions are the same, letter for letter, and the picture nearly. A RAW file of a real camera was not tried. **NOT VERIFIED** |
| Edit: exports | Checked: `export.json`. One version at a time, in full size. An export that waits for its original (*deferred*) is missing |
| Edit: curves, whites and blacks, color ranges, color grading | Checked: `color/curve`, `color/curve-point`, `color/curve-red`, `color/ends`, `color/ranges`, `color/grading`, and Swift tests that the drawn line is the one of the engine. With VoiceOver each point of a curve can be adjusted and taken away. Nobody has listened to that |
| Edit: sharpening, noise reduction, actual size | Checked: `color/detail`, `color/detail-raw`, `color/actual-size`, `color/actual-size-move`. The noise of a real camera was not tried. **NOT VERIFIED** |
| Edit: masks | Checked: `masks/gradient`, `masks/oval`, `masks/brush`, `masks/brush-on-gradient`, `masks/handles`, `masks/menu`, `masks/turned`, `masks/close`, `masks/kept`, and tests of the helper and of the page without a window. With VoiceOver a mask can be chosen, set and moved. Painting needs a pointer. Nobody has listened to that |
| Shared: invitations, preview, taking back | Checked: `shared.json`. Changes to an album that is live are missing |

# Folium · development state

**Engine through M4, window after the mockup, first edit of M5** · 27 December 2026

Keep the full preservation rule in AGENTS.md loaded throughout every session.

- **Done.** M0, the engineering environment and guard. M1, one safe import on a
  synthetic card: engine, catalog, headless driver and a minimal SwiftUI app.
  M2: an offline library window with grid, date strip, search and inspector, on top
  of browsing, coverage, drive inventory and recovery points.
  M3, synthetic half: Apple Photos, Google Photos and OneDrive feed the same queue as
  a card, and a Sources screen shows what each left out.
  M4, without models: albums, Smart Albums with nested rules, Explore, and the
  reasons why a photo belongs. Summaries in `docs/reviews/`.
  An exact RAW and JPEG match counts as one photo (ADR 013, item 1).
- **The interface**, on `claude/match-mockup` (draft PR 7). `docs/acceptance/`
  holds its finish line: positions, colours and behaviours, judged by `tools/look.py` in
  the running app. `docs/acceptance/README.md` lists every line of PRODUCT.md as checked,
  built or missing. **The Catalog matches**: all 95 checks passed in one run on Dave's Mac
  (MacBook Air M5, macOS) and it was compared with the mockup side by side. **Explore
  matches too**, written and checked on the Mac page by page: 115 checks and 78 tests in
  one run. On this day works. **Archive status and album details** are dialogs like the
  mockup's. **The rule editor and Import** follow its dialogs, because it shows neither.
  With the large previews, 83 tests and 167 of 176 checks pass on the Mac and none fails.
  The other 9 need an unlocked screen. **GitHub's Mac passes all 177 checks in one run**
  (commit 0e48744), after it found that Folium stopped when a search took away the photos
  under the pointer on the timeline. Places, People & pets, Events & trips, Colours and Recently
  rediscovered are not built and say why, like Edit and Shared. The engine gained ratings, flags, keywords, the Lightbox and pinned views
  (ADR 016).
- **Repairs of the window**, on `claude/review-fixes` (PR 9). A second Claude used the
  finished window and found faults that 177 passing checks had missed. `docs/reviews/Window.md`
  lists each with the check that holds it now. Rating keeps its place, an only copy is never
  shown as safe, every card gets its question, search finds cameras, lenses, dates and kinds,
  photos can be dragged into albums, and the headings of the list sort. A third Claude then
  found ten faults of haste and size, such as a rating that lands on a photo of the last
  place. They are repaired, and 112 Swift tests pass. GitHub's Mac ran all 226
  checks (commit d18ff89) and all pass. A real right click opens the menu of the photo under it
  (`right-click`, on `claude/sorting-tools`). Real scrolling and VoiceOver are **NOT VERIFIED**.
- **Tools for sorting**, on `claude/sorting-tools`, stacked on `claude/review-fixes`. Dave put
  them before new screens. A reject mark that hides nothing and touches no file, going on after
  a rating, a hundred steps back with an Undo button, Compare that picks winners, and zoom to
  the pixels of the original (ADR 017). GitHub's Mac has passed its window checks
  in parts. Two separate Claudes then reviewed the code and the choices. Their findings that could mark
  the wrong photo, lose a mark or claim too much are repaired, and 138 Swift tests pass on Linux.
  One look at the repairs found 11 smaller faults, which are repaired and, as agreed, not reviewed again.
  Two full runs passed 244 and 245 of 247 window checks. Three fails were repaired. The other two were
  input that the checks lost: events that an app posts to itself hold no button and move no pointer. On
  GitHub's Mac `tools/hand.py` now moves the real pointer for drags, right clicks and clicks after a
  menu, and 56 of 56 drags and 100 of 100 clicks arrived. The last full run is on PR 10.
  ADR 017 lists the rest.
- **Reviewed.** An independent review of M0 to M3 found 18 defects. All are fixed, each
  with a regression test except the scroll position. None could remove a file. M0's
  guard became stricter: `guard/trusted.py`, `guard/isolation.py`, `guard/verify.py`.
- **Evidence.** `evidence/M0` and `evidence/M1`. The contract passes 8 of 8 cases,
  and 21 scenarios pass. `evidence/M2` has speed at one million photos,
  `evidence/M3` maps ADR 006's first tests to scenarios, and `evidence/M4` maps
  ADR 005's checks and lists 34 planted faults.
- **Skipped.** Input by a person: clicks, keys, right clicks, scrolling and VoiceOver on a real Mac. The
  checks create their events inside the app, which cannot show that macOS delivers them.
- **Owner decisions.** Dave adopted the rules for finished work in ADR 011 on 25 December 2026. Dave allowed pushing branches, and
  on 26 December merging finished pull requests. Deploying is not allowed, except for the site that Dave asked for on 28 December: Dave runs its setup, and since 29 December each merge that changes it goes live by itself. Exact RAW and JPEG pairs join without asking. The app must match the
  mockups. `design/` stays out of Git while the repository is public.
- **Waiting for Dave.** ADR 012 items 1 and 2: where interrupted files live, and
  the folder layout.
  ADR 014 and ADR 015 list defaults for sources and albums, none of them blocking.
- **Remaining risk.** Large Smart Albums take about two seconds to open at one million
  photos, against a target of 200 ms (ADR 015). The Import menu may not refresh when a
  card arrives. The guard is enforced only by convention until a protected branch
  requires it. No adapter for real media exists, and none is authorised.
  Large previews stop at 20 GB, about 25,000 photos. Photos beyond that show the small
  picture and say so. In the rule editor a time of year inside five groups is
  about 18 points too wide.
- **Faults against our own rules**, found on 26 December 2026 by an inventory of choices nobody
  asked for, and confirmed in the code. Archive and stored data, so the full review of ADR 011:
  a challenge to the design first, then two reviewers. ADR 018 is the design.
  1. *Repaired on `claude/trust-the-drive`.* Folium trusted its last scan of
     the drive. It now lists the drive in each connection before it copies, and reads a copy
     back before it says that a photo is already archived.
     All 251 window checks pass on GitHub's Mac at 8e65c5e. One of them, `lost-many-asks`, had looked for the
     sidebar's words behind an open dialog. Dave agreed on 26 December to correct it.
  2. *Repaired on the same branch.* A verified copy that disappeared was never
     queued again. It is now, if a connected source has it. A card is never read for this.
     More than 20 files gone at once lead to a question before anything is written.
     Evidence: five new scenarios and two engine tests, seen to fail first. All 26 scenarios
     passed, and two separate reviewers still found more than 20 faults. A last look at the repairs found
     6 more. All are repaired, with 19 tests in `crates/folium-headless/tests/drive.rs`. The guard first learned two requests that can only read, `archive-list` and
     `archive-read`, on `claude/guard-reads-drive`.
  3. *Repaired on `claude/picture-picker`, as Dave decided on 26 December.* An approved card is read at
     once when the drive is away, so that its photos can be seen and rated. Folium says that none is
     archived and which card to keep, over all imports. Nothing is written to a drive before it is here.
     The guard's case `reinsertion` counted those reads against the time after the card came back. Dave agreed
     on 26 December that it counts from the pull on, and `claude/guard-pulled-card` does so. What it expects is
     unchanged, and it passes.
- **Choosing items shows pictures by day**, on the same branch, the last refinement that Dave chose. The
  guard learned one request for it on `claude/guard-picker`, `source-peek`, which works only while a picker
  is open. Two reviewers and one look at the repairs found 24 faults with a consequence in both parts. All
  are repaired. ADR 018 lists what Claude chose, and what it leaves. In the window all 9 checks of a trip pass
  on GitHub's Mac at 8b2fbd5, and all 20 of the picker after the repair of a fault that they found: a row
  that was made while the dates were read kept only its first photo. The full window run is still to come.
- **Waits for Dave's answer, do not build.** Whether Dave can tell Folium that photos deleted in the camera
  are gone on purpose, and what happens to the library of another photo program on the drive.
- **What is not built stands back**, on `claude/quiet-unfinished`. Share and Edit have a line instead of
  the green, and five pages of Explore stand under "Coming later" (ADR 016). Four checks were seen to fail
  and pass in the window. One separate review found no fault that a user would meet.
- **The archive drive is read by itself**, on `claude/scan-by-itself` (ADR 018, part 4). A challenge to the
  design found 10 weak points before any code, and all are settled. Each safeguard has a test that was seen
  to fail without it. Two separate reviews then found 10 faults with a consequence, and all are repaired:
  *Scan* no longer reads on its own past a card or past the question about a damaged drive, and a copy that
  disappears from inside another program's library is reported. All 33 window checks of *Archive status* pass on
  GitHub's Mac at c0d4dd8. The full window run is still to come.
- **More types of files**, on `claude/more-file-types` (ADR 019): every type of image that macOS shows, the
  RAW of nearly every maker, many videos, and settings files that lie beside their photo. The challenge
  to the design found 10 weak points, two reviews 15 faults with a consequence and one look at the repairs
  2 more. All are settled, and each repair in code has a test that was seen to fail without it. The gravest:
  edited settings could get the name of another photo's. Gaps: AVI in 4:2:2 and WebM show no picture, and
  most video types other than MOV and MP4 give no date.
- **Confirmed by Dave on 26 December, being built**, on synthetic files, with the full review: moving pictures with identical content on the
  archive drive into a Duplicates folder when Dave presses Move, and moving photos out of `Undated` once
  their date is known. Nothing is deleted or overwritten, and every move can be put back. Also: a photo
  that was deleted at its source stays if the archive has it, and otherwise leaves the grid, with its entry.
- **The guard for the two moves** is on `claude/guard-moves` (ADR 020). It allows exactly the two that Dave
  confirmed. A separate Claude found five gaps in it, such as a video or the oldest copy that could be moved,
  and a second one found that a reading on one drive counted for another. All are closed, each with a check.
  **Dave accepted it on a card**, 26 December 2026, 5:06 PM Pacific: "Yes, accept these two moves". No approval for a real drive.
- **The two moves**, on `claude/moves` (ADR 020): engine, catalog, and the pages *Identical pictures*, *Undated*
  and *Add date*. A move was interrupted at each of its requests in four ways, 37 and 27 of them, and always
  ended whole, with a catalog that says the same. That found two faults before any review. Two separate reviews found no way
  for Folium itself to lose or overwrite a file, and 15 and 20 faults in what moves together and in what the pages say. The
  gravest: *for all files in Duplicates* although some had never been read, which could have led Dave to
  remove an only copy. They are repaired, with 17 tests, or listed in ADR 020. One look at the repairs found that the
  guard lets nothing through but these moves, in 150,000 random runs, and 10 smaller faults. Those are repaired, each
  with a test that was seen to fail without it, and as agreed they are not reviewed again. All 30 checks of the pages
  passed on GitHub's Mac at 23328c0, at their first run, so they were never seen to fail. A separate Claude then looked at
  the pictures and found 9 faults, most of them sentences that promise too much, and checks whose picture does not show
  what they claim. They are repaired and there are 36 checks now. The full run at ae98353 passed 319 of 323. It found
  a real fault: letters typed right after Command-K could rate or open a photo before the search field had the
  keys. They wait for the field now. Small pictures were missing on these pages until something changed. One colour was
  looked for beside the page, and one check expected a button too many. The repairs were then looked at in the running app: these checks passed in a short run on GitHub's Mac, and the new one for *Command-K* failed there against the older code, as it should. No check covers *Stop* while files move. No adapter for a real drive exists.
- **Two window checks failed by chance** on GitHub's Mac, and both causes are repaired. `timeline-steps` looks for a
  mark that is shown for 0.87 seconds, and that Mac was slower: in a check it now stays for five, and the check waits
  until it is gone. `other-drive` clicked beside its row, because the sidebar grew while the real pointer was on its
  way. The pointer now looks again when it arrives, as a person does.
- **Photos deleted at their source**, on `claude/deleted-at-source` (ADR 022), on the moves. A photo that the archive
  never had, that no card and no source has, and of which a source said that it is gone, leaves every view and count.
  Its entry stays, *Archive status* leads to a list of such photos, and any of its files brings it back. A challenge
  found 14 weak points before the code, two reviews found 27 after it, and a look at the repairs 4
  more. Those with a consequence are repaired, each with a test, and the rest is listed in ADR 022. 22 engine tests and 3 Swift tests. Each safeguard was taken out once,
  and a test noticed. The 14 window checks were written before the pages, and all passed in a short run on GitHub's Mac. A separate
  Claude then looked at the pictures and found 10 faults, among them a page that named a copy on the drive that never
  existed. They are repaired, with 3 more checks, and so are 7 smaller ones that a look at the repairs found.
  All 17 passed in the full window run of 26 December (343 of 344 checks). The one failure,
  `import/archive-waiting`, came from the check: it took the card out at a random moment, and this time half a
  file stayed on the drive. It now happens between two files. A new test takes the card out at every
  possible moment, also halfway: nothing is lost, copied twice or counted wrongly.
  Dave decided on 26 December, 5:06 PM Pacific, that a photo edited at OneDrive before it was archived hands its stars, flag,
  keywords and albums to the new version. It does, with 5 more tests. Its first design was replaced before the code,
  because it could hide a photo, and a review after the code found three faults, all repaired.
- **Edit builds on Greycard**, as Dave prefers (26 December). Evaluated with synthetic files outside this
  repository, and proposed in ADR 021. Dave chose GPL-3.0 for Folium, which it needs. A slider in a window on Dave's
  Mac shows its picture after about 60 ms, 95 of 100 times within 83. The same window without an engine needs 57 and
  66. Not proven: real RAF files.
- **The first step of Edit**, on `claude/edit-helper` (ADR 023). A program of its own, `develop/`, develops a photo with
  Greycard. It gets bytes and gives pixels, and its sandbox lets it read no photo, write nothing, reach no network and
  start nothing. Folium stores each state with undo, redo, named versions, the version that the Catalog shows and
  finished pictures, and nothing of it is ever changed or removed. The grid and the large view show the chosen
  version. A photo is read once, and only if its content is still what Folium has checked.
- **The Edit page**, on the same branch, after the mockup. Light and colour, presets, five crops, before and
  after beside each other, undo and redo, versions, and the version that the Catalog shows. A slider shows a
  smaller picture while it moves and the exact one after it. Dave decided on 26 December, 8:03 PM Pacific, that a
  finished edit is kept in full size, so *Actual size* shows the version too. Its 37 checks were written from
  the mockup before the page. All 37 failed without it, and 34 passed in the first run on Dave's Mac. The other three are
  repaired: a slider that slipped from the hand when the helper stopped, a false *No photo selected* for a
  moment, and a check that looked for a message after it had gone. A million photos with 20,000 edits answer
  as fast as before. Not proven: RAW files of a real camera.
- **The review of the Edit page.** A separate Claude found 11 faults with a consequence and 6 choices that nobody
  had written down. One look at the repairs found 5 more. All are repaired, with tests. On Dave's Mac 165 of the
  166 checks of Edit and Catalog passed with them, 16 when repeated because the Mac was in use. `right-click` needs GitHub's.
- **Dave accepted the change to the guard** on 26 December, 9:26 PM Pacific: "Yes, only this one, closed off". Folium may
  start one program of its own, which develops photos for Edit, and no other. The guard allows it in one file only.
- **Faster checks**, on the same branch, decided by Dave on 26 December, 9:30 PM Pacific (ADR 011). A pull request
  runs the window checks of the screens it can reach, shared by up to four Macs, and `main` gets a full run every night.
- **The second full run of the photos deleted at their source** passed 343 of 344 on a slow Mac that then ran out of
  its 110 minutes. `albums/drop-row` made an album whose name was not the one that was typed. Its picture was lost with
  the run, so the cause is read from the code: the check typed before the field had the cursor. It waits for that now.
- **The first full run shared by three Macs** passed 371 of 372. `catalog/timeline-renewed` had passed before only because
  the check before it left the pointer on the timeline. It points there itself now, and each check starts with the
  pointer in the menu bar. Each Mac compiled Greycard for 25 minutes first, so that is kept from now on.
- **Two window checks failed on a slow Mac** in the full run of 30 December. `shared/new-share` looked for a message that had gone again after 2.4 seconds: 3 of 40 times on a
  busy Mac before, and 0 of 40 now that a check can hold such a message. `explore/suggestion-menu` lost the movement of the pointer once. It did not happen again in 40 tries, so its
  repair, moving the pointer again as a person would, is **NOT VERIFIED** against that failure.
- **Merged on 27 December, 12:25 AM Pacific**, pull requests 21 and 22, after a second full run in which all 372 window
  checks passed. With Greycard kept, a part takes 34 to 40 minutes.
- **The first full run of `main`**, started by hand because GitHub had not started the one at 1 AM, passed all window
  checks, the tests and the helper. But the basic checks on GitHub's Mac stopped responding there, as they had after the
  last merge, until the job was ended after 45 minutes. **The cause is not known.** GitHub kept no log. The same commands then passed on
  eight of its Macs, four times one by one and four times as `tools/dev.py`. From now on a step that
  runs for 15 minutes is ended and named, with a sample of what it does, and a run that was cancelled or ran out of time stops merges
  like a failed one. Before, it would not have.
- **The map**, on `claude/map-places` (ADR 025), which Dave chose on 27 December. Folium reads where a photo was taken
  from its file, gives it the name of a place from a list on the Mac (GeoNames) and shows it on a map that it draws itself (Natural
  Earth). Nothing goes over a network. The page Places has pins with pictures, the days of the photos, what is outside
  the map, *No GPS* and photos without a position that were taken within an hour. Places work in the search, in
  Smart Albums and in the inspector. Files that are in the catalog already are read once more from the archive drive, and
  nothing but the place is noted. A challenge to the design found 15 weak points, two reviews 23 and one look at the
  repairs 7. All with a consequence are repaired, with tests. The 23 window checks were written before the page.
  In their first run on GitHub's Mac one failed: its expected value was a wrong calculation, by 14 points at the edge of the map, and
  the same calculation done again agrees with the app. Three checks came with the repairs. The sample library now has a photo in Ocean
  Shores and one beside it, in place of two at Pacific Beach, so that two places lie on one spot.
  A search for *lake* now finds the photos at Lake Crescent too, so ten checks that looked for the file of that name type *Lake.jpg*.
  **Known limits:** close in, the map shows little more than land. A name can be that of a larger town across a river or a border,
  and nobody can correct it yet. The catalog and its recovery points hold exact positions, and Folium does not encrypt
  them: Dave has to know that before real photos are read.
- **Dave's MapTiler map**, on `claude/guard-maptiler` (ADR 025, part 5). Dave said on 27 December that Folium may go online
  to fetch map pictures from MapTiler, and from nowhere else, once he has typed his key. One file does so, and the guard knows it by
  its checksum and refuses every other way to a network. A separate Claude checked the guard first and found 5 gaps, all
  closed: among them that the key could have got into a log. The key is typed in a dialog and kept in the Keychain once a picture has come with
  it. The offline map lies below and is back, with the reason, when MapTiler says no or cannot be reached. 11 window checks
  use painted squares, never the network. They were written first, and all failed without the code. A review found 9 faults with a
  consequence and one look at the repairs 6 more, all repaired. The Keychain and the refusal to follow an answer elsewhere were tried on GitHub's Mac. **NOT VERIFIED:** Dave's map with a
  real key, and what macOS asks when Folium is built anew.
- **Both maps are in `main`** since 27 December, 4:16 PM Pacific, pull requests 25 and 26, after full runs in which all window
  checks passed. Dave took the required check `build`, which Folium does not have, out of the rule on `main`.
- **Export of finished edits**, on `claude/export` (ADR 026), which Dave chose on 27 December. *Export…* makes a new JPEG of
  one version, in full size, in a folder that is picked each time. Dave said yes to new files there, for exports only.
  One small crate makes them, and the guard knows it by its checksum. Nothing there can be replaced, moved or removed. A challenge to
  the design found 8 weak points before the code. The window checks were written before the page, all 11 failed without it and
  passed with it at the first run. Two separate reviews found no way to replace or remove a file, and 11 faults with a
  consequence, among them a dialog that waited for ever and a damaged picture that was never made again. One look at the repairs
  found one more way to wait for ever. All are repaired, each with a test but for the wiring of the window.
- **Faster window checks**, on the same branch. Colours are read by macOS instead of by Python, and nothing is waited for
  twice. Building the engine with optimisation would save about 1 second of each start and cost 4 to 6 minutes, so it is left out.
- **The first full run of the export** passed all window checks but one, `archive/from-empty`, and that one was right: the
  buttons of an empty library went for a moment whenever the library was read again, and a click just then was lost. The
  faster checks click sooner after the start, so they met it. On GitHub's Mac 18 of 80 such
  clicks were lost. The page now stays, and 80 of 80 arrive.
- **The second full run of the export** found, before the window checks began, that a version could be called impossible to
  export although Edit had just opened its photo: about 1 time in 75, when that happened while the catalog was asked. It is
  repaired, and a test holds the answer back until just then.
- **The third full run of the export** passed all window checks but one, `albums/open-rule`. The rule had opened, but later than the
  check looked, on a Mac so slow that this one check took a minute. 40 repeats on a busy Mac and a pointer that was late did not
  bring it back. A click that macOS hands over 1.5 seconds late did, 4 times in 4, with the very same lines. A check now
  waits until the app has its click, and says so if the pointer never answers.
- **Icon**, merged with the export. Dave asked for the mark with one copper leaf. The app draws it at the
  start, because it has no bundle yet, and `app-icon` checks which leaf is copper. A bundle will need
  the same picture as a file. **NOT VERIFIED:** how the Dock itself shows it.
- **Merged on 27 December, 10:53 PM Pacific**, pull request 27 with the export, the faster checks and the icon, after a fourth full
  run in which all window checks passed.
- **A first look at real photos** (ADR 024), which Dave chose on 28 December to have built and tried
  on made up files. `tools/first_look.py FOLDER` turns a folder with up to 500 copies into a disk image that macOS keeps
  read-only, and Folium opens the image and never the folder. One small crate reads it, the guard knows that crate by its checksum, and
  apart from it only the exporter and the store of finished pictures open files, their own. The catalog is new each time. No page says that a photo is archived. A table compares date,
  camera, lens, place and shape with what macOS reads, and names no photo. A separate Claude challenged the plan before
  any code and found six faults, and two more read the result and found about a dozen, which are repaired but for two that ADR 024 names. On a Mac 14 ways to change
  such an image were tried and none worked. Dave said yes to what the guard newly allows, for reading only and for this trial,
  and he filled the folder himself, both on 28 December. A rehearsal on his Mac with made up files passed. He starts the look himself.
- **The first look has run** on 28 December, by Dave's own hand. Every photo was read and developed, every date, camera, lens and
  place that macOS reads too was the same, and the copies and the image were unchanged at the end. It found that the RAW files of one
  camera had no picture, because macOS cannot open them. Folium now takes the picture that the camera has put inside, also
  where macOS shows only the small stamp at the beginning of a RAW file, and in the picker of a card, all in `main`, with a pointing hand over the stars, a table that comes before the developing, and at most 12 files of each kind to develop. **NOT
  VERIFIED:** Live Photos, and whether colours are right.
- **The second look**, the same evening: all 269 photos have a picture, RAW files take 4 to 5 seconds to develop, and the copies
  were unchanged. Some RAW files hold only a picture of 1616 pixels, which looks soft in Quick Look. The JPEGs beside Dave's RAW
  files were edited by hand, so they say nothing about Folium's colours.
- **RAW and JPEG side by side** (ADR 023), in `main`, because Dave looked for it. ⇧C shows both files of a
  photo in the frame of Compare, developed and without changes. Checks in `docs/acceptance/beside.json`.
- **Shorter checks** (Dave, 28 December, ADR 011). Before a merge only targeted window checks run. The engine's checks took
  more than six minutes and take about 80 seconds, because they go side by side and keep the catalogs of tests in memory.
  Each night they use the ordinary disk.
- **Not proven:** a real source, a real drive, VoiceOver and real scrolling.
- **Videos and Live Photos play** in Quick Look (ADR 027), in `main` since Dave tried them on real files. A Mac found that the clock stood still and
  the Live button lay in the wrong place, and one separate review found seven faults, among them a clock that stops after dragging and
  sound without a picture. All are repaired. A made up RAW file of 40 megapixels now develops in about 5 instead of 7 seconds.
- **An app to double-click** (ADR 028), in `main`. Dave chose it on 28 December, and that it opens Dave's own photos, read
  only. Built on made up files: a reader for a folder that keeps changing, a catalog of its own for each folder, the first page, the
  folder's card and page, and a bundle in Apple's App Sandbox with a service for developing. **Dave allowed it to read real
  photos** on 28 December ("From now on"), for each folder that Dave picks, together with what the guard newly allows.
  Dave decided on 28 December that a photo which another program changes in the folder starts without stars. The old entry keeps them.
  All window checks passed in a full run at 3a6c45a. The rehearsal of the real bundle never got a folder dialog there: GitHub's Macs
  with an Intel processor hang when a program asks for the icon of a folder. It has a job of its own now, `open`, on a Mac with Apple's
  processor. There all of it passes: a folder picked in the dialog, a RAW file developed by the service, a second start with
  the stars, the same bytes afterwards, and macOS says of each of the three programs that it can change nothing. GitHub has few such
  Macs, and sometimes gives none for a quarter of an hour. After the merge the reader's tests failed on a Mac: a picked folder that
  was removed while Folium was open still counted as there, only empty. Folium asks before it believes that a whole folder is empty, but a folder
  that went in the middle of a look could have sent some photos to *Deleted at source*. It now counts as away, and pull
  requests run these tests on a Mac. The full run of `main` at 7b04134 passed all window checks, the helper and, at the second
  try, the basic checks on a Mac, which had stopped responding once more without a log. GitHub had no Mac for `open` that night. Such a
  job never begins, and the night no longer counts as failed for that alone. The same try had passed on the same code before the merge. On Dave's Mac the dialog opens within seconds. **NOT VERIFIED:** an external disk, what macOS asks for Documents and
  Desktop, and the double click in Finder.
- **The online map in the installed app** (PR 39, ADR 028, *The online map*). Dave said yes on 29 December. The app
  that reads the photos stays offline. A second service in the bundle goes online, only to MapTiler, sees no file and keeps the key. A challenge
  before the code found 12 weak points and a review after it 9, all repaired. The rehearsal now tries the real
  bundle with a made up MapTiler, and no longer trusts `sandbox_check` about the network, which always says no. **NOT VERIFIED:** the map
  with a real key, and what macOS asks when the service has changed.
- **The site** (ADR 029). Dave asked on 28 December for a landing page at folium.munkyc.dev that also begins shared albums, and chose
  the page only for its launch. It is live since 29 December, and all its checks passed at its own address. Dave decided that each merge
  that changes the site goes live by itself. **NOT VERIFIED:** Safari and VoiceOver.
- **Shared albums** (ADR 030), begun on 29 December at Dave's word. Step 1, the site, is in `web/`: a store that only grows, a journal
  signed by the Mac, the door for publishing and the door for guests, with taking back and closing. 120 checks of the server, three of
  them on Azurite, and 777 in a browser at seven sizes, with drawn albums that a pretend Mac publishes. With 26 safeguards taken
  out one at a time, the checks noticed each. Two reviewers found no way in without a code and about 20 faults, which are repaired: the
  worst were a wall of upright photos that shrank to strips, and shutting guests out after a rollout that did not start. It is live since 29 December, 4 PM Pacific (PR 40), and the questions after the rollout passed. **Nothing is published.** The storage is an
  account of its own, at Dave's word, made by `setup.ps1 -Albums` and checked in Azure: the site may read and add there, and nothing else.
  **NOT VERIFIED:** what the real storage answers to a second file of the same name, and the way back to the version before after a bad rollout.
  Step 2, the engine, is merged (PR 41): shared albums, codes and the pictures for guests are kept beside the catalogs, and it says
  what to send, what to stop and what to take back. It never goes online, and nothing of the app uses it yet. 47 checks play the site,
  with an answer lost at every step, a restart, a restore, an older copy of the file, a new Mac and requests that arrive late. One of them walks through
  random histories, 3,000 of them once. It also published, changed and closed an album at the real site's program on this computer. Two reviewers found
  no way to lose a photo and about 20 faults, which are repaired: the worst was that a restored or copied file published an album that somebody had stopped. A look at the repairs found ten more, three of them serious, which are repaired too: after a restore
  without a network it said that an album was closed while guests could still get in.
  With 49 safeguards taken out one at a time, the checks missed seven at first. They notice six of them now, and the seventh is there twice.
  Step 3, the page *Shared* with a site that exists in memory only, is PR 42. Its checks in `shared.json` were written first, with places and
  colours from the mockup. The first 19 passed on Dave's Mac on 29 December. A separate review against the mockup then found 19 things, two of them serious:
  an edited photo whose picture was damaged would have gone to guests unedited, and closing the window while guests could still get in left Folium
  without a window to ask in. A second reader found 11 smaller ones in the repairs, and Dave's Mac that Command-W never did anything and that the window's buttons were half cut off after full screen. All are repaired except that the cover can be chosen with the
  mouse or VoiceOver and not with the keys alone. There are 24 checks now and 9 tests without a window, and the merge waited for all of them on GitHub's Macs.
  Dave decided on 29 December to be able to erase the title and introduction of an album that was stopped or closed. The engine overwrites them in its
  file, and pictures and photos stay. **NOT VERIFIED:** VoiceOver, a real mouse, real RAW files in an album, and a thousand photos. It is merged (PR 42).
  Step 4, real sending, is merged (PR 52, 30 December), and its part of the site went live by itself. Dave said "From now on" on 29 December. The installed app keeps shared albums for all picked folders, and a second service that goes
  online, `FoliumSend`, signs with a key in the security chip and talks to `folium.munkyc.dev` alone. The guard knows its two files and its rights. The page has six new checks for the
  installed app, five of them written first. Two reviewers found 16 things that count: after a loss the page could say that nothing is shared before it had asked, a number too low for a handover would have opened closed albums again,
  and an answer from something before the site was taken for one of the site. They are repaired, or written down in ADR 030 as not built. **The site does not know the key of Dave's Mac, and gets it only after Dave has said yes to albums with Dave's own photos.** A rehearsal on GitHub's Mac shares an album with the program of the real site.
  Its first complete run found that the installed app stopped as soon as somebody shared a photo with a mouse attached: macOS then always shows scroll bars, the last pictures fitted without the bar and not with it, and it came and
  went without end. The window checks had always hidden the bars. `SteadyScroll` keeps the width, two checks look at it with the bars, and all 553 window checks were done once that way: nothing else stops. **NOT VERIFIED:** the key after a restart of the Mac, a slow or broken line for real,
  and an album on the live site. **Not built:** a new key after a move to another Mac, and showing there what the old one has shared. Next: a test album with public domain photos on the live site, for the questions after each rollout.
  `web/tools/test-album.cs` makes it. On a copy of the site on Linux six photos of Olympic came out right on a wide and a narrow window, and all eleven questions of `probe.sh` pass with
  its codes. Dave said yes on 30 December, and the album is on the live site
  since that evening: the same eleven questions pass there, and a browser shows every photo on a wide and a narrow window. Every rollout now asks for it. The same evening Dave allowed
  own photos "From now on": pressing *Publish* is the yes for an album. **NOT VERIFIED:** Folium with sharing on Dave's Mac. The site doesn't know its key yet. **Seen, not repaired:**
  on the page for lost albums the button *Begin with what the site shows* is cut off. Next: the key of Dave's Mac, which takes over after entry 4 of the test album. The first page has a field
  for a code at its top right since the same evening, at Dave's word, and says that shared albums exist. 912 checks in a browser at eight sizes pass. **NOT VERIFIED:** Safari.
- **A key that MapTiler refuses** (30 December): Dave's key was refused in the installed app. It is a good key without a lock. Folium asked
  for finished pictures of the custom map, which MapTiler's free plan does not have, and nobody had tried that with a real key. Folium now
  tells a locked key from an unknown one by MapTiler's own header, and no longer asks for a "browser key" (ADR 025).
- **The bare map** (30 December, replaced by the next entry): Dave chose that Folium draws the custom map itself from MapTiler's data, and
  that the first version has no roads, hills or names. The service takes the colours of land and water from Dave's style, reads the squares of
  map data and draws them into the same pictures as before (ADR 025, *The bare map*). It still goes online only to MapTiler. The guard's
  checksums of the two files it knows have changed, and what it allows has not.
- **The map with relief**, on `claude/map-with-relief` (ADR 033): Dave wanted to tilt the map and see contours, and chose raised mountains in a
  closed-off part. MapLibre draws Dave's style in a program of its own, which has neither a photo nor the key. Folium takes the hand, asks for
  the pieces and places the pins on the ground. The bare map's drawing is gone. The guard allows a web view in one file, which it knows by its
  checksum, with the page and the engine. Dave used it with the real key in the installed app on 30 December: "it works!".
- **Sharp pictures of RAW files**, on `claude/large-raw-pictures` (ADR 031), which Dave chose on 29 December. Some RAW files hold only a small
  picture. Folium develops its own when somebody looks at such a photo large, keeps it, and shows every pixel at actual size. Eight new
  window checks (`docs/acceptance/soft.json`), seven tests with the program that develops, one review and one look at the repairs.
  **NOT VERIFIED:** a RAW file of a real camera in this view, and whether its colours please.
- The full run of main f2b37a2, built as for real photos, passed on 29 December: 509 window checks and the rehearsal of the installed app.
- **Another home for the code** (ADR 032), begun on 29 December at Dave's word: a trial of Entire, Buildkite and Octopus Deploy. In the end GitHub only
  runs the checks on a Mac. Phase 1 copies `main` and the branches of open pull requests to Entire with `.github/workflows/entire.yml`. It only adds there,
  and its self-test fails if somebody lets it force. GitHub still decides and deploys. The first copy ran on 29 December: `main` and the
  one open branch have the same newest commits on both sides, read back through Entire's own interface. After a day every
  run of the copy that started had passed (19), and every open branch was there. **NOT VERIFIED:** whether Claude's cloud
  sessions can push there, which needs a stored secret.
  Phase 2 began the same evening: `.buildkite/` runs the Linux checks and those of the site on Buildkite as well, and decides nothing. The guard's sandbox
  works there in a container of its own, because Buildkite's refuses `pivot_root`. The guard is unchanged. Both jobs passed there, and a webhook starts them for each change.
  On 30 December every run of both was compared. The Linux jobs always agreed. Those of the site differed on three commits, because a new question had not been copied
  to Buildkite. It is there now, and a fault made on purpose failed on both. Dave does not want to wait for a week of nights, so Buildkite took over the app's Linux checks
  the same day, and GitHub no longer runs them. The site was checked on both until Octopus rolled out the live one.
  Phase 3 is written (ADR 032, *Octopus Deploy*): `web/infra/octopus.ps1` makes a staging site and the project in Octopus, and Buildkite hands each new version of the site over.
  A separate Claude reviewed it and its repairs are in. Dave ran the script on 31 December. Azure made everything of the staging site, but the site could not
  read its storage for 18 hours: the storage never heard of the new role, although role and assignment were right. Dave saved the same role again on 1 January, and the site could read
  within two minutes. That Azure lost it is our reading of this, not something Azure says. The script now waits for the site and saves the role again by itself after five minutes, tried with
  stand-ins. Dave's second run went to the end, and the merge of 1 January (c353b2e) made release 1.0.75. Buildkite's sign-in, the package and the release
  worked. Two faults showed only there. Buildkite may not read a release's own list of its steps, so it asks the lifecycle now. And Docker on Octopus's machine gives its containers
  no access to a folder there. The first repair of that took `/tmp` for the cause and was wrong: release 1.0.79 stopped at the same place. The same error came here with a Docker that maps
  users (`--userns-remap`), and there the rollout now gets past it: it shares no folder any more. Nothing had touched the staging site by then. The same merge was the first on Entire that changed `web/`, and GitHub rolled the live site out as before.
  `octopus.ps1 -Live` makes the live site the second environment.
  **Octopus put its first version on the staging site** on 1 January, 3:09 PM Pacific (release 1.0.83, 9a753dc): it started, and all questions had the right answers. The next one (1.0.90) too.
  **A bad version went back by itself** at 4:27 PM (release 1.0.90-goes-back, made with `bad` in `Project.AddsImage`): it started and answered 400 to everything, Octopus brought 1.0.90 back, asked all
  questions again and ended red. Guests would have met the bad one for about a minute and a half. Until 2 January that could only happen on the live site to a version that staging had passed.
  **The live site comes from Octopus** since 1 January, 10:21 PM Pacific (release 1.0.96, 0bae439). Dave ran `octopus.ps1 -Live`, the next merge went to staging and then live, and all 11 questions had the right answers on both.
  GitHub's rollout was off by then, and its checks of the site are gone too. **NOT VERIFIED:** a bad version on the live site. The script that goes back there is the same one. Release 1.0.100 (7d8e7dc) was the first after
  GitHub had no part in the site any more, and it went live the same way at 11:00 PM. Dave then removed GitHub's old sign-in to Azure, its rights and its variables, which nothing used any more. That is Dave's word, because
  Claude can't look into Azure or read those variables. With that the move is done: GitHub runs what needs a Mac, decides what each change has to pass, and copies.
  Remaining risk: Buildkite's price. Its free plan has 2,000 processor minutes a month, and the last four days used about 2,500, much of it for this move.
  Tried on 2 January (draft PR 69, not merged): the Linux checks and the site's pass on the free plan's smaller machine too, in 8 and a half minutes instead of 5 to 6, and use about a quarter fewer processor
  minutes. That alone does not fit into 2,000. At this pace the paid plan costs about $90 to $105 a month on the larger machine and $65 to $75 on the smaller one, which is an estimate.
  Dave wants to spend about $5 a month and chose the Mac for the Linux checks ("On your Mac, free", 2 January). The closed Linux machine for it is written (ADR 032, *The checks on Dave's Mac*).
  The checks, the guard and the helper pass on an ARM processor. A separate Claude found four ways around the machine's locks before it ever ran, and all are closed. A trial in such a machine on GitHub
  tries each of them, and whether it reaches the computer it runs on or its network. NOT VERIFIED: the machine on the Mac itself.
  The trial passed: every way around the locks was refused, neither the computer nor its network could be reached, and the checks, the guard and the helper passed in the machine. `setup.ps1` made the machine there
  and refused a made up token. A real sign-in is NOT VERIFIED.
  The site's images move to GitHub's registry, which costs nothing (ADR 032). Octopus has the token for it from Dave. The registry in Azure and the staging site stayed until Dave said yes.
  The first release from there, 1.0.121, went to staging and live by 1:36 AM Pacific on 2 January. All 11 questions had the right answers on the live site. It was the first one since GitHub's old sign-in to Azure was removed.
  **No staging site any more.** The Linux checks run on the Mac since 4:33 AM, so all else was validated, and Dave chose "Yes, remove both" (2 January, 9:12 AM). From this change on Octopus puts each version straight on the live
  site, asks it the same questions and goes back by itself. `octopus.ps1`, `setup.ps1` and `golive.sh` know one site only. Tried with stand-ins for Azure and Octopus. Dave deletes the staging site and the registry in Azure,
  once one release has gone straight to live. NOT VERIFIED: the way back on the live site.
  Until the registry is gone, `setup.ps1 -Albums` stops and names the right to it. Shutting guests out and changing the Mac that publishes work as before.
  Dave ran `setup.ps1` at 1:26 AM. The Mac took its first job and lost it a minute later, because the machine belonged to the terminal window and ended with it. So the script lets macOS run it now. It runs that way since 2:15 AM,
  and the real Mac was asked again: no folder of it is visible in the machine, and a program that listens on the Mac can't be reached. NOT VERIFIED: the repaired script itself on the Mac, and a restart of the Mac.
  The checks with the guard passed on the Mac in 3.5 minutes (Buildkite's build 122), after 34 minutes of downloads, since its line gets 50 KB a second from Ubuntu's server. So the tools are in an image now that stays there.
  The helper's checks ran out of the machine's 8 GB while linking (build 133). They are built without debug information now, which changes nothing that they check.
  Fetching the helper's sources took 20 minutes there, so they are in an image too. Tried without a network: nothing was left to fetch.
  The steps of the Linux checks are on the queue `mac` from this change on, and the site's run only when the site changed. Next action: measure how many of Buildkite's 2,000 free minutes a few ordinary days use,
  before the trial ends around 28 January.
  Changes that can't reach the installed app don't wait for GitHub's scarce Macs any more (Dave, 1 January: "From now on"; ADR 011). `tools/reach.py` decides that, and the nights still try the app.
  Dave moved the switch forward ("switch now", 29 December, 10:36 PM Pacific): changes merge on Entire now, and `entire.yml` brings `main` back to GitHub,
  whose checks a change needs as before (ADR 032, *Where changes merge*). The change of the switch merged on GitHub, because it changes a workflow, and Entire
  followed to the same commit. A trial went into `main` there before its last checks had passed. They passed later, and GitHub's `main` had not moved.
  The first real merge on Entire was on 30 December (76236db): within a minute GitHub's `main` had the same commit and its checks had started.
  Next in this trial: Buildkite's own link to Entire, so that Entire refuses a merge without passed checks.
- **The search field lost the keys**, found by the full run of main of 31 December (`first-look/stamp`, 1 of 509 checks) and repaired on
  `claude/repair-search-keys`. Folium takes the focus from the search field once when its window opens, because macOS puts it there by itself. That
  moment could come much later: the first time Folium's window got the keys back from another one. Whoever was typing a search then went on with
  shortcuts, which can rate or reject a photo. Seen again in 1 of 228 repeats on busy Macs, with this cause in the log. The new check `catalog/search-after-leaving` fails without the repair.
  The checks of this change met a second fault, in a test only: `itGoesOnPastTheEndOfAPageDuringAScan` read the drive while the reader behind an import still
  held it, so it read nothing. Made slow on purpose, it failed in the same way, and passes now that it waits for that reader.
  The next full run failed once in `catalog/sort`, as on 30 December. About 3,000 repeats on busy Macs failed 7 times, for three causes, none of them in Folium: when the Mac stood
  still in the middle of a click, macOS took it for a held button and closed the menu; the tool that clicks and types looked before the menu had faded and done what was chosen; and
  by all signs another program that started or ended closed the menu (the last event was number 21, macOS's own notice about programs). The tool now opens a menu again after the first and the third and says so, never when Folium
  closed it, and waits for the menu to end. After that 1 of about 960 repeats on Macs with twice as much to do as they can still failed, cause unknown. The log of a check now says
  whether the menu was closed or a letter chose nothing. It also tries again when macOS refuses to make the disk image for a first look, which it did in 8 of 140 repeats on busy Macs.
- **The larger map**, merged on 30 December (ADR 025, *The larger map*), which Dave chose on 30 December. A button gives the whole window to the
  map, and Escape or the same button brings the page back. It stays the same map, with its place, turn and tilt. Twelve new window checks, ten of them
  written before the code, and the rehearsal of the installed app looks at the real page in the large size.
- **Suggested tags** (ADR 034), on `claude/suggested-tags`, which Dave chose on 31 December. The language model that macOS has on the Mac looks at each
  photo's small picture in the background, one at a time, while the Mac is plugged in. What it saw stands below the keywords, a click keeps it, and a
  search finds it. What the model said lies beside the catalog, and only what the photographer said about it is in the catalog (table `tag_answers`). One file may
  use the model and one may ask for the plug, both kept by the guard. Two separate Claudes reviewed it: taking a keyword off 5,000 photos took 28 s and now takes
  0.04 s, and "baby elephant" became *child*. Each fault has a test now. `tools/tagger.py` tries the real model on Dave's Mac with drawn pictures: all 15 named, also in
  the sandbox without a network. 15 window checks with a model that plays along. **NOT VERIFIED:** what the model says about real photos, how long thousands of them
  take, and low power mode, heat and the plug on a real Mac.
- **Order of what is missing** (Dave, 1 January 2027): Lightroom's stars and keywords are dropped, because Dave never used them. The real archive
  drive comes only after all features. So: editing, finding and choosing, sharing, then archiving and backup, both built and tested with made up drives.
- **Straighten, turn and crop** (ADR 035), on `claude/edit-crop-and-color` (PR 66). *Straighten*, two quarter turns, and *Adjust crop* with a frame over the
  whole photo. The stored text gets format 2 only if one of them is used, so an older Folium goes on reading the rest. Three looks by separate Claudes
  found 24 points in the design and the code, all repaired. **Skipped:** nobody has used the frame with a real trackpad or with VoiceOver, and the speed on
  Dave's RAW files is not measured. **Not corrected:** the lens, which ADR 023 had said wrongly.
- **Curve, colors and detail** (the second half of ADR 035), on `claude/edit-light-and-color`. Four more groups in the panel of Edit, and the actual size with Z.
  The stored text gets format 3 only if one of them is used. 14 window checks, 13 of them written before the page. UI verified on GitHub's Macs (run 53306454213).
  **Skipped:** the noise of a real camera, and the speed of the actual size with Dave's RAW files.
- **Masks** (ADR 036), on `claude/edit-masks`. Gradients, ovals and a brush, each with nine sliders of its own. What is painted is stored once, in a table
  of its own (migration 020), and format 4 is used only if there is a mask. Four looks by separate Claudes, all repaired. 17 window checks, written before the
  page. UI verified on GitHub's Macs (run 53306454213). **Skipped:** a real trackpad, VoiceOver, and the speed of painting on Dave's RAW files.
- **Own presets** (ADR 037), on `claude/edit-own-presets`, together with the two before it. Light and color under a name, in two tables of their own (migration
  021) whose rows are only added. Three looks by separate Claudes, all repaired. 10 window checks, written before the page. UI verified on GitHub's Macs (run 53306454213).
  ADR 037 lists eight choices that Dave has not seen. **Skipped:** VoiceOver.
- **The round trip to another editor** is dropped (Dave, 2 January 2027, "No, leave it out"). Folium starts no program but its own.
- **Editing while the drive is away** (ADR 038), on `claude/edit-without-the-drive`. Folium keeps a smaller copy of what the light and color of a photo start from,
  2048 pixels long, beside the small pictures. Edit opens it when the file is away, and what is stored is the same as with the original. Finished pictures wait
  for the original, and the helper refuses to make one without it. Six window checks, written before the page. UI verified on GitHub's Macs (run 53306454213).
  Two separate Claudes reviewed it, all repaired. ADR 038 lists six choices that Dave has not seen. **Skipped:** RAW files of a real camera, and how long thousands of photos take.
- **Exports that wait for the original** (2 January, ADR 039, `claude/export-waits`): while the drive is away the dialog takes an order for a version and a folder. The file is made by itself when the
  picture is finished, once, also after a crash or a restart. Built with made up folders only, as all of export. A separate Claude challenged the design before any code, and 12 faults were corrected.
  UI verified on GitHub's Macs (run 53306454213).
- **Trips** (2 January, ADR 041, `claude/explore-trips-colours`): a page of Explore with a card for each stretch of days away from home, worked out from days and places, nothing stored. Every engine
  check passes. UI verified on GitHub's Macs (run 53314828620). `trips-look`, `trips-choose` and `trips-homeless` passed when they ran for the first time, so they were not seen to fail.
- **Colours** (2 January, ADR 041, same branch): how much of its small picture each of seven colours covers, measured on the Mac and stored in the catalog (migration 23), a page of Explore, a condition
  for Smart Albums and the dots among the filters, which the mockup has and which were taken for colour labels before. Every engine check passes. UI verified in the same run: `colours-look`, `colours-choose`,
  `filter-colour` and `colour`. No check shows the line about photos that are not measured.
- **Series of shots** (2 January, ADR 042, `claude/series-of-shots`): photos in a row by one camera that look alike say *3 of 6* on their tile, `S` selects them and `C` compares them. What a small
  picture looks like is measured with the colours and stored in the catalog (migration 24), and which photos are a series is worked out when asked. Nothing is hidden or joined. UI verified in the same run: `series-look`,
  `series-compare` and `series-menu`, written before the window was seen. Next in ADR 042: piles, and Dave's own word about a photo.
- **Opening a time on the timeline** (2 January, same branch): a double click on a year, a month or a day, or Return while the arrows go along the timeline, shows what is inside it. Escape or the head
  of the strip goes back. UI verified in the same run: `timeline-open`, written before the window was seen.
- **Merged on 2 January:** crop, curves, colours, detail, masks, own presets, editing without the drive and waiting exports, as PR 72 (main c79d914).
- **Searching by a description** (2 January, ADR 043, `claude/describe-scene`): little words count for nothing, a search that finds nothing takes words near in meaning and says which, and the empty page offers
  the search without a word that nothing has. Nothing is stored and no file is opened. At 50,000 photos a search that finds something takes about 10 ms longer, and only once there is a list of meanings. One that finds nothing counts once more, about 0.16 s, for every step.
  A separate Claude reviewed it and found nine faults and then three in the repairs, all repaired. The installed app asks macOS's list of word meanings (`WordMeanings.swift`, sealed by the guard), which Dave
  allowed on 2 January, "from now on". The window checks have a made up list of three pairs, and `tools/meanings.py` tries the real one. **UI NOT VERIFIED.** `near-words`, `near-words-off`, `near-words-add`, `near-words-list` and `shorter` were written before the window was seen.
- **Export in the installed app** (2 January, ADR 039 part two, `claude/export-installed`), which Dave allowed the same day, "from now on, one file at a time".
  A service of its own, `FoliumSave`, shows macOS's window for saving and makes one new file, read back and compared. Folium itself
  still can only read. A name that is taken is refused before macOS can ask whether to replace. Rust judges each place as before, and now also refuses the
  folders with photos. NOT VERIFIED: the real window, which `tools/bundle.py --try` uses on a Mac of GitHub, and the sheet with VoiceOver.
- **Next.** Merge trips, colours, series, the timeline and searching by a description once their run has passed. Then the export in the installed app, and people by name (ADR 045).
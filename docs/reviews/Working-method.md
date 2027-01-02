# What the first trial of ADR 011 showed

**25 December 2026.** Dave's aim is to learn how an agent can work on its own and still get
things right. This is the evidence behind the rules added to ADR 011.

## What happened

| | Checks | Built where | Before the first run in the app | Result |
| --- | --- | --- | --- | --- |
| M1 to M4, overnight | None for the window | Cloud, and a Mac for tests | All screens of four milestones | The engine held. The window looked nothing like the mockup, and Dave found it |
| Catalog | Written first, but completed after the code | Cloud, which cannot compile SwiftUI | About 30 states | 7:22 to 10:38 AM. Several rounds of corrections after each run on a Mac. 95 checks pass |
| Explore, 12 pages | First, and seen to fail | On the Mac that runs it | One page | About 40 minutes in 8 rounds. 115 checks pass |
| Archive status and album details | First, and seen to fail | On the same Mac | One dialog | About 45 minutes. The full run found a broken way and a late grid before anybody saw them |
| Rule editor, Import, large previews | First, and seen to fail | Window on the Mac, engine in the cloud | One dialog | On the Mac 167 of 176 checks pass and none fails. 9 need an unlocked screen. GitHub's Mac passes all 177 |

The comparison is not clean. Explore and the dialogs reused parts and tools from the Catalog, so
not all of the difference comes from the method.

## Why nothing stopped the first version

- ENGINEERING.md asked for an interaction check of every change to the window. No program
  enforced it, it was skipped, and the summary still said that all checks passed.
- PRODUCT.md and the mockup were read, but no line of them was tied to a check.
- The builder judged its own work.
- "Finished" meant that the engine's tests passed.

## Escaped defects

| Found by Dave | Why nothing caught it | What catches it now |
| --- | --- | --- |
| The window did not look like the mockup | Nothing compared them | `docs/acceptance`, `tools/look.py` |
| Told to answer a permission prompt that did not exist | An automatic notice was passed on unchecked | Rule: check that something really waits |

Found by the checks and not by Dave: two real defects that Dave's Mac did not show, a dialog
that lost what was typed and a stop of the whole app when a search took away the photos under
the pointer; keys that went into the search field, a timeline stuck
inside a row, a drag that Escape did not take back, a grid one second behind its album.
Found by running it: a lookup of previews that took half a second in a new catalog.
Found by comparing pictures: large photos looked soft, because only small previews were kept,
and a refusal of the engine was shown as code. Every number was right and the page was still not. That is why rule 5 asks for a second pair of eyes. The first full run on a
second kind of Mac was worth as much as any rule: on Dave's nothing had failed.

## Barriers that rules alone do not remove

| Barrier | What would remove it | Whose step |
| --- | --- | --- |
| The builder judges itself | A separate reviewing agent for each screen. It costs extra tokens | Approve the rule |
| No Mac that is always there. A locked screen stops 9 checks, and GitHub's Macs are often busy | A Mac of its own as a runner. GitHub advises against that for public repositories, so the repository should be private first | Dave |
| Merging is held back only by a written rule, because Claude acts with Dave's account | A GitHub account for Claude without admin rights, and a rule on `main` | Dave |
| A permission given in a conversation does not reach every session. A push was refused for that reason, or one like it | Standing permissions in `CLAUDE.md` | Approve the rule |
| Only synthetic photos have been used | A first real source with a test account | Dave |

In one full run 2 of 247 checks failed although Folium was right, and both had passed before. Repeating them with
a record of every event took two hours and showed why, and a real pointer ended it. Running them again until they
pass would have hidden the cause, and every full run costs more than an hour.

Two barriers stay on purpose: access to real photos, and anything that could remove a file.

## What the reviews find

Dave agreed on 25 December 2026 to keep each kind of review only as long as it pays. This records the
next three features.

| Feature | Review | With a consequence | Only taste | Cost |
| --- | --- | --- | --- | --- |
| Tools for sorting | Quality of the code | 11, among them a mark on the wrong photo during an import | 2 | 8 minutes, 177,000 tokens |
| Tools for sorting | Unlogged choices and use | 20, among them a winner that is forgotten when Compare closes | 3 | 4 minutes, 176,000 tokens |
| Tools for sorting | One look at the repairs | 11, most of them quick keys while an import moves the photos | 0 | 6 minutes, 136,000 tokens |
| Trusting the drive | Challenge to the design, before code | 12 weak points, settled in ADR 018 | 0 | not recorded |
| Trusting the drive | Quality of the code | 9, among them "already archived" for a file that a scan had just missed, and an import without end | 0 | 8 minutes, 180,000 tokens |
| Trusting the drive | Unlogged choices | 13, most of them where the written record was wrong or silent | 1 | 3 minutes, 171,000 tokens |
| Trusting the drive | One look at the repairs | 6, four of them ways past the question about a damaged drive | 1 | 15 minutes, 206,000 tokens |
| Quieter Share and Edit | One review at the end | 0. It asked for one more check | 1 | Half a minute, 72,000 tokens |
| Reading a card ahead, and pictures by day | Challenge to the design, before code | 14 weak points, settled in ADR 018 | 0 | not recorded |
| Reading a card ahead, and pictures by day | Quality of the code | 6, among them photos of earlier evenings left out after a clock shift | 2 | 7 minutes, 209,000 tokens |
| Reading a card ahead, and pictures by day | Unlogged choices | 15, among them a sentence before the import that no longer said what an approval does | 0 | 4 minutes, 193,000 tokens |
| Reading a card ahead, and pictures by day | One look at the repairs | 3, among them a repair that lost the same file in another way | 4 | 3 minutes, 156,000 tokens |
| The drive is read by itself | Challenge to the design, before code | 10 weak points, settled in ADR 018 | 2 | 2 minutes, 169,000 tokens |
| The drive is read by itself | Quality of the code | 3, among them a *Scan* that read a drive which may be damaged, and a test that passed without what it tests | 5, all repaired but one | 4 minutes, 156,000 tokens |
| The drive is read by itself | Unlogged choices | 7, most of them sentences that were not true in every state | 3 | 2 minutes, 138,000 tokens |
| The drive is read by itself | One look at the repairs | 3, among them a damaged copy that would have been "to check" for ever, and two window checks that could fail by chance | 3 | 3 minutes, 160,000 tokens |
| More file types | Challenge to the design, before code | 10 weak points. Most fell away when the link between a photo and its settings file was no longer stored | 0 | 2 minutes, 178,000 tokens |
| More file types | Quality of the code | 5, among them edited settings that land under the name of another photo, and a window check that could not pass | 5, two repaired | 7 minutes, 228,000 tokens |
| More file types | Unlogged choices | 10, among them an edit in Photoshop that joined its RAW without a question | 5 | 4 minutes, 215,000 tokens |
| More file types | One look at the repairs | 2, both about the promise that settings never look like those of another photo: it held only if the photo was there first | 6, four repaired | 3 minutes, 181,000 tokens |
| Moves on the archive drive | Challenge to the design, before code | 13 weak points, among them a file in *Duplicates* that could have made Folium say a card may be erased, and two names for one file | 1 with six smaller points | 3 minutes, 178,000 tokens |
| Moves on the archive drive | Check of the guard | 5 gaps: videos and Live Photos, the oldest copy, another drive, other content, one file under two names | 5, four repaired | 4 minutes, 86,000 tokens |
| Moves on the archive drive | Quality of the code | 15, among them "for all files" although some in *Duplicates* had never been read, and an older photo from the same card that got a false date | 6 | 8 minutes, 278,000 tokens |
| Moves on the archive drive | Unlogged choices | 20, among them *Put all back*, which meant every move ever made, and a date that could not be taken back | 5 | 4 minutes, 208,000 tokens |
| Moves on the archive drive | One look at the repairs | 10, among them a date that was taken back and still moved its file, and a drive that fails after it moved a file and before it says so. The guard held in 150,000 random runs | 5 | 30 minutes, 246,000 tokens |
| Moves on the archive drive | A look at the pages in the running app | 9, among them "every move can be put back" right below the advice to clean up, and a hint at another drive format that did not say that changing it erases the archive. All 30 window checks had passed | 7, three repaired | 2 minutes, 136,000 tokens |
| Photos deleted at their source | Challenge to the design, before code | 14 weak points, among them a photo whose copy was lost and that would have left the view as if Dave had deleted it, and a file that a source had only moved | 1 | 4 minutes, 209,000 tokens |
| Photos deleted at their source | Quality of the code | 12, among them a good copy on the drive that was read back wrong once and would have been called gone, a file on the drive that nobody had read yet, and window checks that clicked a grid where the list was open | 9 | 12 minutes, 328,000 tokens |
| Photos deleted at their source | Unlogged choices | 15, among them a photo that has lost its RAW and still said RAW, and an edited photo that leaves its albums without a word | 8 | 3 minutes, 174,000 tokens |
| Photos deleted at their source | One look at the repairs | 4, among them a photo that left the view because a folder on the drive could not be opened, and one damaged copy that kept every photo of its size in view. Two came from the repairs themselves | 5, four repaired | 6 minutes, 223,000 tokens |
| An edited version takes over the words of the old one | Challenge to the design, before code | 10, among them a photo that was still there and would have vanished behind another one, and a deleted picture shown instead of the edit | 10, by another design | 4 minutes, 233,000 tokens |
| An edited version takes over the words of the old one | One review of the result | 3, among them a rejection that went on from a RAW to its edited JPEG long after they were parted, and a question that would have taken an hour with many albums. 5 unlogged choices | 3 | 4 minutes, 126,000 tokens |
| Photos deleted at their source | A look at the pages in the running app | 10, among them a copy on the drive that the page named and that never existed, an archived photo whose details spoke of a damaged copy, and a search for such a photo that led nowhere. All 14 window checks had passed | 6 | 2 minutes, 154,000 tokens |
| Photos deleted at their source | One look at the repairs of the pages | 7, among them a RAW with an edited JPEG that was called *Partly gone* although nothing was lost, and a copy that never was if the drive leaves at the wrong moment | 3 | 3 minutes, 204,000 tokens |
| The first edit | Challenge to the design, before code | 11, among them finished pictures that a recovery point promised and did not hold, and a chosen version that would have vanished when a RAW joined its JPEG | 11 | 2 minutes, 131,000 tokens |
| The first edit | Review of the code | 11, among them warmth that stayed on a JPEG after its slider was back at nothing, a look at an old version that left hours of later work behind, and a sandbox check that would also have passed if its programs had not started at all | 10 | 3 minutes, 162,000 tokens |
| The first edit | Search for unlogged decisions | 15, among them photos of a Fujifilm at DR200 or DR400 that would have started one or two stops too dark for ever, a JPEG that was sharpened twice, and colours that a Mac shows and the kept pictures did not | 8, and 7 written down | 2 minutes, 174,000 tokens |
| The first edit | One look at the repairs | 6, among them a photo opened while another was being finished, which threw the finished picture away, and a step back that ignored which version it had come from | 0 | 3 minutes, 132,000 tokens |
| The Edit page | One review of the result, code and pictures | 11, among them a held slider that went on at the next photo, a last change that was lost when Folium quit, and ⌘Z that took back something other than the version just chosen. All 37 window checks had passed. 6 unlogged choices | not counted | 9 minutes, 251,000 tokens |
| The Edit page | One look at the repairs | 5, among them *Leave out the last step*, which put the step back if a slider was held, and *Save version*, which could store a change that was no longer on the page. Two came from the repairs themselves | 3, two repaired | 3 minutes, 195,000 tokens |
| Window checks by reach | One review of the result | 6, among them a page of Explore whose use from *Album details* was not checked, models that store data and would have got fewer checks than Dave's rule says, and a failed night that nothing made anybody look at | 3 | 2 minutes, 183,000 tokens |
| Places and the map | Challenge to the design, before code | 15, among them a damaged file that would have been stored as *No GPS* for good, and one failed reading that could have put a verified copy in doubt | not counted | not recorded |
| Places and the map | Review of the code | 11, among them a reading that on a large library would have searched the whole drive for each batch, a search for *India* that found Indiana, and two places on one spot that could never be told apart | 2 | not recorded |
| Places and the map | Search for unlogged decisions | 12, among them a large town that gave its name to its neighbours, even across a border, and three sentences in the record that were not true | not counted | not recorded |
| Places and the map | One look at the repairs, and at the pages beside the design | 7, among them villages near a border that had got the wrong country, 413 of 42,041 in a sample against 13 before. That came from a repair, and so did pictures that were read by the window itself. The first 23 window checks had passed but for one wrong expectation | 2 | 6 minutes, 215,000 tokens |
| The map of MapTiler | Check of the change to the guard, before the rest | 5, among them a key that would have got into a log, and files of the app that could still have read from an address they were given | not counted | 9 minutes, 94,000 tokens |
| The map of MapTiler | One review of the result, code and pictures | 9, among them a map that stayed empty after a wrong replacement key, a removed key that was used again if macOS had not let it go, and a check for the rule on `main` that a run by hand could have given. All 37 window checks had passed. 5 unlogged choices | not counted | 4 minutes, 153,000 tokens |
| The map of MapTiler | One look at the repairs | 6, among them macOS asking for the Keychain several times at once, and a reason that vanished with the dialog. Both came from the repairs | 5 | 3 minutes, 108,000 tokens |
| Export of finished edits | Challenge to the design, before code | 8, among them a waiting export that would have written into a folder nobody thinks of any more, and the place in the file | not counted | not recorded |
| Export of finished edits | Review of the code | 6, among them a dialog that waited for ever after one failed try, a damaged picture that was never made again, and a folder window that stayed open for the wrong version | 4, one repaired | 7 minutes, 209,000 tokens |
| Export of finished edits | Search for unlogged decisions | 6 in use, five of them new, 12 sentences that were not true, and 7 choices that nobody had written down, among them Artist and Copyright, which are left out | 5 | 2 minutes, 157,000 tokens |
| Export of finished edits | One look at the repairs | 1: a dialog that waited for ever if the photo was still opening in Edit. The fault was there before the repairs, and two reviewers had missed it | 4, three repaired | 6 minutes, 143,000 tokens |
| A first look at real photos | Challenge to the design, before code | 6, among them a window that would have called the photos safely archived, and names that could leave through error texts | not counted | 3 minutes, 265,000 tokens |
| A first look at real photos | Review of the code | 7, among them files that Folium could not read and that the table did not mention, and a false alarm that photos had changed | 8, five repaired | 4 minutes, 210,000 tokens |
| A first look at real photos | Search for unlogged decisions | 8 in use, among them no word that a dragged file is moved, and a table that came without a sign of life until its end. 7 sentences that were not true | 7, two repaired | 2 minutes, 172,000 tokens |
| A first look at real photos | One look at the repairs | 4, among them a table that said *neither says one* where only Folium had read something, which came from a repair, and names that an error of macOS would have printed | 6, five repaired | 2 minutes, 151,000 tokens |
| Repairs after the first look | One review of the result | 2 in use: the picker read whole RAW files from a card only for their picture, and the table said nothing of files that macOS cannot open | not counted | not recorded |
| Playing videos | One review of the result | 7, among them sound that went on without a picture, a clock that stopped after a drag, and a card video that broke off when its import ended. All window checks had passed | not counted | not recorded |
| The app to double-click | Challenge to the design, before code | 15, among them a reading that would have stopped for good after 21 changed files, a top folder without permission that made every photo *missing*, and a reused file name that handed stars to another picture | not counted | 12 minutes, 237,000 tokens |
| The app to double-click | Review of the code | 7, among them a window that would have started twice and lost its folder, videos that begin again for ever, and a damaged catalog without a way to its copies. No way to change a photo | 6, two repaired | 7 minutes, 266,000 tokens |
| The app to double-click | Search for unlogged decisions | 6 in use, among them a wrong answer that nobody could take back, about 15 sentences that were not true, and 6 states without a word | not counted | 4 minutes, 277,000 tokens |
| The app to double-click | One look at the repairs | 6, five of them from the repairs: a line that did not compile, a damaged file of thumbnails that passed for a damaged catalog, a wrong *yes* that hid the catalog of another folder, and a full disk that was filled again each hour | 4, one repaired | 3 minutes, 160,000 tokens |
| RAW and JPEG side by side | One review of the result | 6, among them a RAW file that was developed unseen after the view was closed, and a dragged JPEG that moved the RAW beside it to its middle. All 8 window checks had passed | 4 | 5 minutes, 152,000 tokens |
| The online map in the installed app | Challenge to the design, before code | 12, among them two keys that would have ended each other's questions, a rehearsal that would have tried painted squares, and an app that would have gone online with a key typed elsewhere | not counted | 3 minutes, 126,000 tokens |
| The online map in the installed app | One review of the result | 9, among them a rehearsal that could not pass because two programs never run together, a service that macOS would have kept from the Keychain, and two rules of the guard that one line could have passed by. No way for a photo to leave the Mac | 3 | 4 minutes, 169,000 tokens |
| Sharp pictures of RAW files | One review of the result | 7, among them a sharp picture that stopped the finishing of a version somebody had chosen, an actual size that showed the original after that version was finished, and three window checks that never pressed a key while something was being developed. No danger for a photo | 4 choices, now logged | 3 minutes, 153,000 tokens |
| Sharp pictures of RAW files | One look at the repairs | 1, from the repairs: the actual size waited for the version and then showed the original | 0 | 1 minute, 110,000 tokens |
| Why MapTiler refuses a key | One review of the result | 1: the lock on the app was not named. The guard allows nothing new | 2 choices, both settled | 1 minute, 90,000 tokens |
| The bare map | One review of the result | 9, among them a square of 30 bytes that stopped the service, a true reason that turned into "cannot be reached" after a moment, and a rehearsal that never looked at what was drawn. None about photos or the key | 8 | 3 minutes, 139,000 tokens |
| The bare map | One look at the repairs | 4: two of the new tests could not fail, and one unreadable square turned the whole map off for good. All three came from the repairs | 3 | 3 minutes, 157,000 tokens |
| The map with relief | Design challenge before code | 12, among them pins that would have drifted because two sides moved the camera, and a height of 0 taken for true where nothing was known | 0 | not measured |
| The map with relief | One review of the result, which also ran the page | 14: 2 serious (double click did nothing, "Loading" without end), 8 real, 4 small. A gap in the guard's own list was among them | 0 | 11 minutes, 254,000 tokens |
| The map with relief | One look at the repairs | 6: 1 that had to be repaired, 3 that should be, 2 notes. All came from the repairs | 0 | 4 minutes, 159,000 tokens |

The first full run of the export had one failed check, and it was no weak check: a click in an empty library was lost while
the library was read again. It had been so since the page was built. Repeating the check 80 times instead of running it
once more showed how often: 18 times. A check that fails once is repeated until its cause is known.

The first run that was shared by three Macs found a check that depended on the one before it. It had passed
in every run, because the pointer still lay where the other had left it.

Several runs went into a folder dialog that never came on GitHub's Mac, each with the whole app. Then a program of ten lines
asked for the icon of a folder on two kinds of their Macs, and in two minutes it was clear that the machine was at fault
and which one works. When something of macOS fails on a runner, try the smallest program first.

Both found four of the same: what happens at the end of Compare, twice, a camera's JPEG that passed for
the actual size, and a step back that did not return each file's own mark. All 18 window checks had
passed before. Every finding of the first kind was proved with a test or by reading the lines, and none
turned out to be wrong.

The window checks then found what two reviewers, 152 Swift tests and the engine's tests had not: in the
picker each row of the second day showed one photo instead of five and two. A row that was made while the
dates were still being read did not grow. The checks had been written before the screen. It shows again
that a screen is not finished before it has been used.

## Step 4 of the shared albums, 30 December 2026

| Review | What it found | What came of it |
| --- | --- | --- |
| Built well? | 9 faults, most of them shown with a small test: a revoked code that opens again, a page that says *Nothing is shared* without having asked | 6 repaired. A new key can't close what the old one shared: the page says so now, and it is written down as not built. An endless answer of a hostile site, and the key in settings of macOS, are on the list |
| Did Dave agree? | 11: the promise to ask before Dave's own photos was held by nothing in the app, and Dave was not told before *Publish* that the pictures stay in Azure | 8 repaired, 3 written down with what holds them until they are built |

Four of them came from both. The second one read no test and still found the wrong advice after a loss, which would have
brought back an old catalog. The window checks and the first trial on GitHub's Mac had not finished when they read.

## The larger map, 30 December 2026

| Review | What it found | What came of it |
| --- | --- | --- |
| One, at the end, by reading | 5: an Escape that did nothing after the timeline was used, pins up to 24 points off a peak on a large map, a wheel without effect, a check that could not show what it said, a coarser picture on a 5K display | 4 repaired, the last written down in ADR 025 |
| One look at the repairs | 1: the wheel would have moved the map under the list of a card's photos | Repaired |

The second one had been there since the map with relief and only grew with the size. No check could see it, because the made up mountain
stands in the middle, where the net of heights has a point.

### The search field that lost the keys, 31 December 2026

An ordinary repair, so one reviewer who had not written it.

| Look | Findings | What became of them |
|---|---|---|
| One, at the end, by reading | 2: the new check needs a start at which the window had the keys first, and it failed instead of trying again when another app was in front | The first was measured by running the check several times without the repair, the second repaired |

Left as it was, because no photo is selected then: the very first click, straight into the field while another app is in front, can still lose the field.
The nightly full run found this fault, not the checks of any change. It had been there since the first window.

The repair of the tool that clicks for the window checks, on the same day, had one reviewer too. The reviewer found that a second click could hide a menu that
Folium itself closes. Now the tool clicks again only after a click that took too long, and says so in the log.

### Suggested tags, 1 January 2027

Stored data and a change to the guard, so a design challenge before the code, two reviewers at the end, and one look at the repairs.

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | "Not this one" had no place to be kept, and the model's words belong beside the catalog, because they can be made again | Both in ADR 034 |
| Two at the end, one on what Dave agreed to and the guard, one on the code | 18: 28 seconds to take a keyword off 5,000 photos, "baby elephant" became *child*, pictures that always fail stopped the work for hours, two ways around the guard | 17 repaired, each with a test. That the Mac may go to sleep is written down as a choice |
| One look at the repairs | 6: a repair of the word lists let "elderly couple" through again, and an album saved from "mount" would never have had the photos with *Mountain* | Repaired, and not reviewed again but for the checksum of the sealed file |

Entire's own reviewers then read the finished change and left 7 remarks. Three were real and had been missed by all three looks: a keyword came off
and its suggestion was put away in two steps, so a full disk between them left something that could not be undone; taking this back could also take back
an earlier *Not This One* of the other file of a pair; and a late answer could show suggestions after the switch was off. They are repaired, each with a test.

The window checks were run on Dave's Mac against the build without the screens: 13 of 15 failed, as they should. One of the other two asked too
little and asks more now. The other tests a search that the engine could already do by then. A sentence that should have kept the model from
reading words in a picture changed nothing in the trial with the real model and made its other answers worse, so it is gone.

## The crop in Edit, 1 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | 10: a crop would have jumped to the middle while a slider moves, and a literal reading of the stored text would have shut out an older Folium | All in ADR 035 |
| Two at the end, one on what is stored and the engine, one on the page | 12: on a straightened photo the largest frame could not be moved at all, a crop near an edge shrank to nothing while the photo was straightened, and a rare one at the edge was still taken from the middle | Repaired, each with a test |
| One look at the repairs | 2: a crop that was drawn out to the whole photo snapped back and then stuck, and *Undo* with *Redo* moved the place that Escape leads to | Repaired, each with a test, and not reviewed again |

The builder's own test drew thousands of frames on leaning photos and asked only whether they stay on the photo. A frame that never moves passes that. A test
of a movement has to ask whether something moves. And the repair of one reviewer's smallest finding made the largest new fault, which the test written for it
did not see, because it began with a fresh photo and not with a stored crop.

## Curve, colors and detail in Edit, 1 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | Part of the ten points of ADR 035 | In ADR 035 |
| Two at the end, one on what is stored and the engine, one on the page | 9: with sharpening the photo looked up to 70% too rough while any slider moved, a window that moves to another screen kept the wrong actual size, the actual size stayed on after the helper had stopped, and one window check would have passed with the part missing | Repaired, each with a test where Linux can run one |

No stored edit of today is lost or looks different: six of them, made with the code before this change, gave the same text and the same pixels.

## Masks in Edit, 2 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | 9: painting would have stood still after some dozens of strokes, and a photo that was painted a lot would have made the catalog 100 MB larger | All in ADR 036 |
| Two at the end, one on what is stored and the engine, one on the page | 12 faults and 5 window checks that could not pass: the picture stayed soft after a stroke that rested, a stroke right after *Undo* brought the undone one back, each painted mask of an upright photo took 390 MB of memory, and the handle that turns an oval could lie outside of the window | Repaired, each with a test where Linux can run one |
| One look at the repairs | 2, both repairs that went only half the way: the same soft picture after a slider, and the same undone stroke after one that is quicker than the catalog | Repaired, each with a test, and not reviewed again |

Nothing that is stored could be lost in any of them. Both half repairs had a test that passed, because each test did only what the reviewer had described.
A test of a repair has to try its cause in the other places where it can be, and not only the steps of the report.

The review agents of Entire then found the same undone stroke a third time: whoever left the page before the catalog had answered got it back. Three repairs of one
cause, each for the steps that somebody had described.

## Own presets, 2 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | 8: one click could have emptied a preset, and one that cannot be drawn would have closed Edit for every photo | All in ADR 037 |
| Two at the end, one on how it is built, one on what Dave agreed to | 8 to repair: taking back two updates led to the wrong settings, *Undo* jumped to another photo, a preset could still be saved empty, and small pictures misled | Repaired, each with a test where one is possible on Linux |

The design had already named the preset that is emptied and "takes back only that". The code kept to the words for the case that the first look had described, and not for the next one: the same preset without exposure, and two updates instead of one.

## Editing without the drive, 2 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | It was corrected after the riskiest part was tried: what the page starts from has to be kept, and not a smaller RAW file | ADR 038 |
| Two at the end, one on what is stored and the engine, one on the page | 12 to repair: a smaller copy could be kept under the photo that was open before, black and white cameras got a color cast, two window checks could never pass, a message promised a finished picture too early, and a drive that left cost a photo its turn | Repaired, with tests where a test can show it |
| One look at the repairs | 4: a window check expected a frame that no app could show, the comparison of two files still ran beside the background work, and the message was right for the reported case only | Repaired, not reviewed again |

Both found the first one independently, by reading. It never happened in 240 quick changes of photo, and would have stayed for good once it had. The cause was a
question to the helper that did not say which photo it meant.

## Exports that wait, 2 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | 12: a right to all of Downloads that the question to Dave did not mention, an order that blocks all others, a name that could not be stored first with the code as it was, and finished exports that come again after a recovery point | All in ADR 039, and the question was taken back |
| Two at the end, one on what is stored and the engine, one on the page | 9 to repair: closing the dialog while the file was written made it twice, the app did not compile, and a dialog that promised too much | Repaired, each of the first kind with a test that fails without the repair |
| One look at the repairs | 2 small ones: success was not said beside a failure, and a menu that might not follow the page | Repaired |
| The new checksum of the sealed file, by a Claude that did not write it | Nothing new is allowed: the six new lines give out the number of the folder, and the only write is still that of a new file | Merged |

The question to Dave was sent before anybody else had read the design behind it. From now on such a question goes out after that look.

A window check of masks failed on the first Mac that ran it, and the check was wrong: it expected that a soft brush takes a soft stroke away without a trace. The
numbers are tried on Linux first now, in `aHardStrokeTakesAllOfASoftOneAway`.

Crop, color, masks, presets, editing without the drive and these exports go in as one change. Each round on the Macs takes about 45 minutes, and one after another they would have needed it three times.

## Trips, 2 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | 16, tried on made up lives | In ADR 041 |
| One at the end | 6: an outing beside home, or outings in all directions, counted as a second home and their trips vanished. One photo that somebody sent was a trip | Repaired, one of them put into the table of choices |
| One look at the repairs, and a second | 3, one of them new: three months in one foreign city became a home. Then 2 small ones | Repaired, each with a life that fails without it |

The rule for a second home was written without trying the lives that it must not catch. The first look at the design had tried only the lives in its own list. What a rule must leave alone belongs into the tests as much as what it must find.

## Colours, 2 January 2027

The design was challenged together with trips. Two separate Claudes at the end, one for what is stored and one for the app.

| Reviewer | Found | What became of it |
| --- | --- | --- |
| What is stored | 5, none of which loses data: a rare colour took 1.3 s in a library of 200,000 photos, the window was told too often, arithmetic while the engine was locked, a wrong sentence in the ADR, a picture that failed once was never measured again | Repaired |
| The app | 6: a wrong type that no check on Linux can see and that would have cost a run on GitHub's Macs, missing allowance for the font in a check, a rule opened as filters did not know colours, and no test noticed if nothing was measured in the background | Repaired |

Worth keeping: a reviewer who reads the app's code as strictly as the compiler saves an hour on the Macs.

## Series of shots, 2 January 2027

| Look | What it found | What came of it |
|---|---|---|
| The design, before the code | 10, tried on made up scenes and a library of 200,000 photos | Most of the first design was left out: ADR 042 |
| What is stored, at the end | 8, none of which loses data: a cropped export cut the series of its original in two, a photo exported twice was a series, and a page sorted by stars could hold everything up for 0.3 to 0.7 s | 5 repaired, 3 put into the table of choices |
| The app, at the end | 13: two positions in a check were calculated wrong, the made up seventh photo was nearly alike, the menu could act on another photo than the one clicked, *Compare* left six photos selected for the next X | 10 repaired, 3 put into the ADR |
| One look at the repairs | 4: starred photos inside one long time lapse read it again and again, 1.7 s for a page. S could take the place of a later click | Repaired, one put into the table of choices |

The made up bursts of the first tests had no export among them. What Folium itself adds to a library belongs among the made up photos of every feature that looks for likeness.

## Opening a time on the timeline, 2 January 2027

An ordinary feature, so one look at the end: 6 findings. Photos that came in closed an opened month by themselves, and a hand that moved a little on the second click sent the photos elsewhere. All repaired. The test had reloaded without new photos.

## Searching by a description, 2 January 2027

| Look | What it found | What came of it |
| --- | --- | --- |
| The design, before the code | 12, then 6. The first version wanted a sentence for every photo | The second version is much smaller |
| One at the end | 9: the map and the file count stayed at the answer without near words, *dog cat* became *cat*, an empty page stayed empty while tags arrived, a line that was not true, *happy puppy* led nowhere, and every search counted twice | Repaired, seven with a test or a window check. One stays as a known risk: a rule can have only 100 parts |
| One look at the repairs | 3, all in the repairs: a filter brought the stale map back, *hound snow* led nowhere, and *puppy and kitten* became *cat* | Repaired, each with a test |

The examples of the design were each tried alone. Two of them together, *happy* and *puppy*, led nowhere. Examples belong into the tests in pairs.

## The sharpest of a series, 2 January 2027

The design was tried by its author with frames of one scene that stood still, where it was right every time. A separate Claude tried what photographers take in series: birds, surfers, portraits, waves. There it was wrong so often that the design was put off before any code. One look of half an hour saved a feature that would have told Dave to reject the good frame. A measure has to be tried on what it is for first.

## Export in the installed app, 2 January 2027

It writes a file where somebody picks, so it had a challenge before the code and two separate looks at the end.

| Look | What it found | What came of it |
| --- | --- | --- |
| The design, before the code | The right to the folder Downloads also covers reading, changing and deleting all that lies there. Then 11 more in the list of how it works | The program gets only what somebody picks in the window of macOS |
| Two at the end, one of them for safety alone | The window of macOS did not get the keys, a quick Cancel was lost, and an export after one that nobody is sure of could have met that file | Repaired |
| One look at the repairs | The guard had no rule against a second file in a folder of that program, and a name typed by hand was not looked for again | Repaired, and looked at once more. The checksum and 125 broken versions agree |
| The pictures, on Dave's Mac | The chip of the search cut off the second word that had stood in, though every check had passed, because the text was there for VoiceOver | Repaired, and the check now measures the chip |

Worth keeping: `text:` in a check says that the words are in the window, not that somebody can read them. Where space is short the check has to measure.

# ADR 019 · Which files are photos, videos and companions

**26 December 2026** · Under ADR 006, ADR 011 and ADR 013
**Status** · Dave decided what is wanted. How it is done are working defaults that Dave has not reviewed.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Decided by Dave

26 December 2026, about pictures such as PSD, GIF and WebP that Folium left out: "5 should display all image types that it can render and we should build in support for all file types possible." Dave was told, and did not object, that this means photo, video and RAW formats with the files that belong to them, and no documents.

## Defaults

### 1. What Folium takes

- **The name decides, as before.** It says what a file is for the catalog. It is never proof of what is in it.
- **Images**: every type that macOS 26 says it can show, except documents. A Mac was asked for its list on 26 December 2026. It can show Photoshop's format for very large images (`psb`) too, although it does not say so.
- **RAW**: the formats of every maker that Folium knows, also where macOS cannot show them. **Videos**: the same. A file that macOS cannot show is archived, verified, found and marked like any other. It has no picture, and Folium names the possible reasons.
- **Files that belong to a photo** (*companion files*): settings of other programs, a camera's small proxies, voice notes, and the subtitles of a drone.
- **An ending that mostly means something else is left out**, because what enters the catalog stays: `ts`, `mod` and `dat` (video of some camcorders, and program text or data), `cap` and `ptx` (RAW of two makers, and network or project files). On a card they can still be chosen by name.
- **Settings that lie in a folder of their own are left out for now**: Nikon's `nksc` and Capture One's `cos`, `cop` and `cot`. Without that folder beside the photo no program would find them again. They stay named among what was left out.

The lists are in `crates/folium-domain/src/media.rs`.

### 2. Companion files

Until now each of them was a photo of its own in the grid, without a picture, and it mostly lay in `Undated`, because few of them hold a date. With more types that would fill the Catalog with files that nobody can look at.

- **They are archived and verified like any other file, and hidden from the grid.** *Not archived yet* shows them while they lack a copy, and *Only on the drive* where the drive has the only one. The filter *Format: Companion files* shows them all, and *Archive status* says how many there are.
- **No link to a photo is stored.** The first design joined each one to its photo in the catalog. The challenge found ten ways in which that link could be wrong or change what Folium says about the photo. The names say enough: the inspector lists under *Files* what lies on the archive in the same folder with the same name (`DSCF1.XMP`, and `DSCF1.RAF.xmp`). If there is nothing, it asks the sources that are connected and says *Beside it at its source*. It does not ask cards, because a card may have been used again.
- **A new copy lies beside its photo.** Companions are copied after the photos of their import, into the folder of the photo and under the name that the photo got there. If the photo has no copy that Folium made, the companion goes to the folder of the photo's date. Without a photo it goes under its own date, which only small proxies have, or to `Undated`.
- **It never stands under the name of another photo.** Every program would apply the settings there. A second version is called `DSCF1.2.XMP`. Where a photo that is not its own has the name already, it is called `DSCF1 (other photo).XMP`. And a photo that arrives later takes a number if settings that are not its own have its name.
- **A file of unknown type that was chosen by name stays in the grid**, because somebody wanted it.

### 3. Dates

PNG, WebP, PSD and JPEG XL say when they were taken in places of their own. Folium reads them now, in files that it reads for the first time. Where it finds no date the file goes to `Undated`, as before. It reads no date from:

- videos other than MOV, MP4 and their relatives: AVI, MTS and M2TS, MPG, VOB, WMV, MKV and WebM
- GIF, BMP, EXR and the other images that have no place for one
- JPEG XL whose metadata is compressed, and PNG whose date stands far behind the picture

### 4. What was left out before

- On the archive drive, the next look finds it.
- A source that reports only changes would never name it again. So when this version opens the catalog, it queues the files that it left alone there as unknown. It copies one only if the source still has the version that it named. What is away at that moment is copied when it comes back.
- On a card, the next *Import new* brings it. An import that is over is not taken up again.

## What this means for you

| When | Folium now does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| This version first runs with a source connected, or with an export that was added | Copies the files of the new types that it had left alone there. It does not ask again and does not announce it | You approved the source and not each type. More space is used on the archive | **The copies stay** |
| You have a folder of old camcorder films | Archives them all in `Undated` | Folium reads no date from these types yet | **The copies stay** until you move them |
| You save an edit as PSD, TIFF, PNG or WebP under the name of its RAW, with the same date | Asks whether the two are one photo | Only a camera's JPEG or HEIC joins its RAW without a question, as you decided. Until now a TIFF did too. What joined already stays joined. If the edit is there before the JPEG, both are questions, because three files are unclear (ADR 013) | Easy |
| The archive drive holds graphics, icons or surfaces of games | Enters them as photos | **Stored data.** Entries stay. You can reject or filter them | Hard |
| A folder with music or recordings in WAV is on the drive | Enters each as a companion file, which the grid does not show | They count in *Archive status*, and not as photos | Hard |
| A settings file arrives later than its photo | Puts it beside the photo, if the source or the card still has the photo too. *Choose items* with the settings alone puts them in `Undated`, and calls them *(other photo)* if a photo there has their name | In the first case it is easy to find. In the second it is not | The copy stays |
| A settings file arrives before its photo | Puts it in `Undated`, and leaves it there when the photo comes | The two lie apart. The move out of `Undated` covers photos only, for now | Easy |
| Two photos have settings with exactly the same content | Keeps one file on the drive | The second photo has no settings beside it. The rule for identical files covers them too | Hard |
| You edit a photo in another program, and its settings file changes | Archives the new version beside the old one, as `DSCF1.2.XMP` | A program that opens the photo **on the archive** finds the oldest settings, because nothing there is ever replaced. The inspector names all versions | **The copies stay** |

## Chosen while building, not asked for

| What you see | Why | To change it later |
| --- | --- | --- |
| JPEGs called `.jpe`, `.jfif` or `.jif` are under *JPEG*. All types without a filter of their own are under *Other images* | Six filters are quicker to read than fifty | Easy |
| *Companion files* cannot become a Smart Album. If you add one to an ordinary album, the album does not show or count it | An album holds photos | Easy |
| After an import, the number of files without a date leaves settings files out | Hardly any of them has one | Easy |
| A small proxy or an unknown file that turns up again under the name of a video or photo becomes one, and is called after it | It would never be shown otherwise | Easy |
| `dscf1.xmp` beside `DSCF1.RAF` is not taken for its settings, because capitals differ | Two files that differ only so can both exist | Easy |
| A RAW and a JPEG of two cameras can get the same name in one folder of the archive. Settings of either are then named with both | Each file keeps its own name if it can | Easy |
| Small pictures that could not be made before are tried once more with this version. The large view of those photos stays the small picture | Folium can show more types now | Easy |
| Animated images and files with several pages show the first one | One picture for each file, as in the grid | Easy |
| An image of more than 256 MB has no picture, as before, unless it is a RAW with a preview in it | Folium would have to hold all of it in memory | Easy |
| Videos of an action camera that macOS does not know by name (`.insv`, `.360`) are shown as the usual kind they are made of. Both show a round or stretched picture | Better than none | Easy |
| Some RAW formats are given to macOS as a whole file, because Folium cannot find the preview in them | It takes longer than with Fujifilm, Canon, Nikon and Sony | Easy |

## Not decided here

- AVI films of many older cameras. macOS shows AVI only if its pictures are JPEG in one of two common forms (4:2:0). For the other one (4:2:2) and for DivX there is no picture yet. The first of these could be read from the file directly.
- PDF, SVG, tracks (`.gpx`) and the documents of drawing programs.
- The folders in which Nikon's program and Capture One keep their settings.
- Whether a settings file should move out of `Undated` together with its photo.

## How it is proven

- `folium-domain`: every ending has one meaning. Dates of the four new kinds, and damaged files that must not stop anything.
- Scenarios with a recording drive: a companion lies beside its photo, also when the photo's name was taken; a companion alone; settings that were edited, or whose name another photo has; the queue of what was left alone in a source, only with the version that it named.
- `crates/folium-testkit/src/types/`: 24 small synthetic files, one for each type that other programs write. In the running app, `docs/acceptance/catalog.json` asks that each has its picture (`types`), that settings are named with their photo (`types-beside`), and that the filters find them (`types-companions`). WebM has none, and the check says so.

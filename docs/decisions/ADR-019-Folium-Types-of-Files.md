# ADR 019 · Which files are photos, videos and companions

**26 December 2026** · Under ADR 006, ADR 011 and ADR 013
**Status** · Dave decided what is wanted. How it is done are working defaults that Dave has not reviewed.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Decided by Dave

26 December 2026, about pictures such as PSD, GIF and WebP that Folium left out: "5 should display all image types that it can render and we should build in support for all file types possible." Dave was told, and did not object, that this means photo, video and RAW formats with the files that belong to them, and no documents.

## Defaults

### 1. What Folium takes

- **The name decides, as before.** It says what a file is for the catalog. It is never proof of what is in it.
- **Images**: every type that macOS 26 says it can show, except documents. A Mac was asked for its list on 26 December 2026.
- **RAW**: the formats of every maker that Folium knows, also where macOS cannot show them. **Videos**: the same. A file that macOS cannot show is archived, verified, found and marked like any other. It has no picture, and Folium says so.
- **Files that belong to a photo** (*companion files*): settings of other programs, a camera's small proxies, voice notes, and the subtitles of a drone.
- **An ending that mostly means something else is left out**, because what enters the catalog stays: `ts`, `mod` and `dat` (video of some camcorders, and program text or data), `cap` and `ptx` (RAW of two makers, and network or project files). On a card they can still be chosen by name.

The lists are in `crates/folium-domain/src/media.rs`.

### 2. Companion files

Until now each of them was a photo of its own in the grid, without a picture, and it lay in `Undated`, because it holds no date. With more types that would fill the Catalog with files that nobody can look at.

- **They are archived and verified like any other file, and hidden from the grid.** *Not archived yet* shows them while they lack a copy. The filter *Format: Companion files* shows them all, and *Archive status* says how many there are.
- **No link to a photo is stored.** The first design joined each one to its photo in the catalog. The challenge found ten ways in which that link could be wrong or change what Folium says about the photo. The names say enough: the inspector lists under *Files* what lies in the same folder with the same name (`DSCF1.XMP`, and `DSCF1.RAF.xmp`).
- **A new copy lies beside its photo.** Companions are copied after the photos of their import, into the folder of the photo and under the name that the photo got there. If the photo has no copy that Folium made, the companion goes to the folder of the photo's date. Without a photo it goes to `Undated`.
- **A file of unknown type that was chosen by name stays in the grid**, because somebody wanted it.

### 3. Dates

PNG, WebP, PSD and JPEG XL say when they were taken in places of their own. Folium reads them now. Where it finds no date the file goes to `Undated`, as before.

### 4. What was left out before

- On the archive drive, the next look finds it.
- A source that reports only changes would never name it again. So when this version opens the catalog, it queues the files that it left alone there as unknown. It copies one only if the source still has the version that it named.
- On a card, the next *Import new* brings it. An import that is over is not taken up again.

## What this means for you

| When | Folium now does | What follows | Can it be changed later? |
| --- | --- | --- | --- |
| This version first runs with a source connected | Copies the files of the new types that it had left alone there, without asking again | The connection was approved for everything the source has. More space is used on the archive | **The copies stay** |
| The archive drive holds graphics, icons or surfaces of games | Enters them as photos | **Stored data.** Entries stay. You can reject or filter them | Hard |
| A folder with music or recordings in WAV is on the drive | Enters each as a companion file, which the grid does not show | They count in *Archive status*, and not as photos | Hard |
| A settings file arrives later than its photo | From OneDrive and the other sources, puts it beside the photo. From a card in a later import, puts it in `Undated` | From a card the two lie apart | The copy stays |
| A settings file arrives before its photo | Puts it in `Undated`, and leaves it there when the photo comes | The two lie apart. The move out of `Undated` covers photos only, for now | Easy |
| Two photos have settings with exactly the same content | Keeps one file on the drive | The second photo has no settings beside it. The rule for identical files covers them too | Hard |
| You edit a photo in another program, and its settings file changes | Archives the new version as a new file beside the old one | Every version is kept, each under its own name | **The copies stay** |

## Chosen while building, not asked for

| What you see | Why | To change it later |
| --- | --- | --- |
| JPEGs called `.jpe`, `.jfif` or `.jif` are under *JPEG*. All types without a filter of their own are under *Other images* | Six filters are quicker to read than fifty | Easy |
| *Companion files* cannot become a Smart Album | An album holds photos | Easy |
| Animated images and files with several pages show the first one | One picture for each file, as in the grid | Easy |
| A file of more than 256 MB has no picture, as before | Folium would have to hold all of it in memory | Easy |
| Videos of an action camera that macOS does not know by name (`.insv`, `.360`) are shown as the usual kind they are made of. Both show a round or stretched picture | Better than none | Easy |
| Some RAW formats are given to macOS as a whole file, because Folium cannot find the preview in them | It takes longer than with Fujifilm, Canon, Nikon and Sony | Easy |

## Not decided here

- PDF, SVG, tracks (`.gpx`) and the documents of drawing programs.
- Whether a settings file should move out of `Undated` together with its photo.

## How it is proven

- `folium-domain`: every ending has one meaning. Dates of the four new kinds, and damaged files that must not stop anything.
- Scenarios with a recording drive: a companion lies beside its photo, also when the photo's name was taken; a companion alone; the queue of what was left alone in a source, only with the version that it named.
- `crates/folium-testkit/src/types/`: 24 small synthetic files, one for each type that other programs write. In the running app, `docs/acceptance/catalog.json` asks that each has its picture (`types`), that settings are named with their photo (`types-beside`), and that the filters find them (`types-companions`). PSB and WebM have none, and the check says so.

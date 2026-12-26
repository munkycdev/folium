# ADR 019 · Which files are photos, videos and companions

**26 December 2026** · Under ADR 006, ADR 011 and ADR 013
**Status** · Dave decided what is wanted. How it is done are working defaults that Dave has not reviewed.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Decided by Dave

26 December 2026, about pictures such as PSD, GIF and WebP that Folium left out: "5 should display all image types that it can render and we should build in support for all file types possible." Dave was told, and did not object, that this means photo, video and RAW formats with the files that belong to them, and no documents.

## Defaults

### 1. What Folium takes

- **The name decides, as before.** It tells what a file is for the catalog, and never what is in it.
- **Pictures**: every type that macOS can show as one, except documents such as PDF.
- **RAW**: the formats of every maker that is known to Folium, also where macOS cannot show them. **Videos**: the same. A file that macOS cannot show is archived, verified, found and marked like any other. It has no picture, and Folium says why.
- **An ending that mostly means something else is left out**, because what enters the catalog stays: `ts` (a camcorder's video, and program text), `mod` (the same) and `dat`. They can still be chosen by name on a card.
- **Files that belong to a photo** (*companions*): settings of other programs, voice notes, small proxies of a camera, tracks and masks.

### 2. What a companion is

Until now each of them was a photo of its own in the grid, without a picture, and lay in `Undated`, because it says no date. With more types that would fill the Catalog with files that nobody can look at.

- **A companion joins the photo or video beside it**: from the same import or the same folder of a source or drive, with the same name (`DSCF1.XMP`, and also `DSCF1.RAF.xmp`). If the RAW and the JPEG of that name are one photo, it joins that. If there are several different photos of that name, it joins none. It stands among the files of the photo, and *Not archived yet* counts it.
- **A companion alone is not shown as a photo.** It is archived and verified like the rest. *Archive status* says how many there are.
- **It lies beside its photo on the archive drive**, in the folder of the photo's date. So it is copied after the photos of its import. If there is none, it goes to `Undated` as before. What lies in `Undated` already stays there for now (the move out of `Undated` is a feature of its own).

### 3. Dates

The new types say when they were taken in other places. Folium reads the EXIF block of PNG, WebP, PSD and JPEG XL as well. Where it finds none, the file goes to `Undated`, as before.

### 4. What was left out before

- On the archive drive the next list finds them.
- In a source that reports only changes they would never come again, so what was left alone as unknown there is queued when the catalog is opened with the new types.
- On a card they come with the next *Import new*. An import that is over is not taken up again by itself.
- A file of an unknown type that was chosen by name before gets its right type.

## Not decided here

- PDF, SVG and the documents of drawing programs.
- Animated pictures show their first frame. So do files with several pages.

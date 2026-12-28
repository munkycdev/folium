# ADR 024 · A first look at real photos

**27 December 2026** · Under ADR 001, 002, 009, 011 and 012
**Status** · Dave chose on 28 December 2026 to have it built and tried on synthetic files. No real photo may be opened until he says that the folder is ready. That is a separate yes, and so is what the guard newly allows.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## What it is for

Everything so far ran on synthetic files. A few real ones answer what those cannot: whether the X-T5's RAW files develop, whether dates, lenses, orientation and pairs are read correctly, and how fast large files are. It is no import and no archive. Nothing is copied to a drive.

## What Dave does

Puts about 50 **copies** into one new folder: some RAW files of the X-T5 with their JPEGs, a few edited pictures, a Live Photo, a video, and some from other cameras or phones. The originals stay where they are.

## Defaults

1. **The folder becomes a read-only disk image, and Folium sees the image only.** macOS then refuses every write, whatever a fault in Folium asks for. The copies in the folder are read once to make the image and are not touched again. A sandbox around the whole app would do the same, but the program that develops photos has one of its own, and macOS does not put one inside another.
2. **A new adapter that can only read** (`folium-reader`). It lists, opens and reads, does not follow links and stays inside the image. Creating and moving are not refused at run time, they do not exist in its type. It is a crate of its own, so that the guard can check that it opens files in no other way.
3. **The image plays the archive drive with its lock on.** The first version of this decision made it a source. Then its photos would have no picture, because Folium shows what is on the archive or on an approved card, and new code would have to be written only for the trial. As a locked drive, the image goes through the code that will one day read the real drive: list, read in full, facts, thumbnails, previews, *100%*, videos, Edit. Photos show as *only known copy*, which is true for Folium. *Move* is not offered, as on a drive whose format cannot move safely.
4. **A catalog of its own, in a new folder.** The trial never opens another catalog. It can be put aside afterwards without losing anything but the trial.
5. **Nothing of it leaves the Mac.** Reports to the project hold counts, formats, times and errors. No picture, file name, place or face goes into Git, a pull request, a check or a message, unless Dave asks for one.

## What is proven first

- With synthetic files on such an image: every request to create, move, change or remove fails, from Folium, from the program that develops photos, and from a test that tries on purpose.
- The content of each file in the folder and in the image is the same before and after, by checksum.
- The guard accepts the new crate only without any call that writes, and says so when one is added.
- The exact version has passed a full run (ADR 011).

## What Dave decides

- Whether to do it at all, and when the folder is ready. That is a separate yes.
- What the guard newly allows: one part of Folium that opens real files, for reading only.

## How it is built

| Part | What it does | What it cannot do |
| --- | --- | --- |
| `tools/first_look.py`, started by hand | Checks the folder, writes down the checksums of its files, makes the image with `hdiutil create -srcfolder` (format UDRO), attaches it with `-readonly -nobrowse`, starts Folium with it, compares the checksums again at the end | Deletes nothing, not even the image. Never opens the folder for writing. Replaces no file: `hdiutil create` runs without `-ov` |
| `folium-reader`, a new crate | `ReadOnlyImage::open(path)` and the port `DriveReader` | Has no other public function. Its source is kept by checksum in the guard, like that of the exporter |
| `folium-ffi` | A second constructor, `first_look(image, catalog)`. The drive becomes a type with two cases, synthetic and image. For an image, `create_new`, `relocate` and `can_move` answer *no* without asking the reader | The card slot and the sources stay synthetic and empty |
| The app | `--first-look IMAGE CATALOG` starts it that way. A line in the sidebar says *First look, read only* | Import, sources, the menu of synthetic events, the online map and Export are not there |

**`ReadOnlyImage::open` refuses** a path that is not the top of a mounted volume, a volume that macOS does not report as read-only (`statfs`, `MNT_RDONLY`), one that is not on this Mac (`MNT_LOCAL`), and one with more than 200 files or 20 GB. It keeps the top folder open and reaches every file from there without following a link, and it refuses everything that is not an ordinary file or folder on that same volume. Each call asks macOS again whether the volume is still read-only. If it is not, or if it is gone, the drive is *not connected*.

**The script refuses** a folder that has more than 200 files or 20 GB, that is inside `Library`, a photo library or another package, that is on another disk, or that holds a file whose content is still in a cloud. Reading such a file would download it. It says which rule applied and does nothing else. It makes one new folder, `~/Folium First Look/DATE TIME/`, with the image and the catalog. Dave removes it by hand when he no longer needs it.

**What the trial measures.** After the drive is read, Folium goes through all photos once and prints one table: for each file type how many there are, how many have a date, a camera, a lens and a place, how many got a thumbnail and a preview, how many Edit could develop, and how long that took. Then the pairs, the Live Photos, and the errors by kind. Only counts, types, times and kinds of errors. The script keeps it in the new folder and prints it.

**The two ways to run it are kept apart.** The window checks take pictures of the screen and print names. They run only with `first_look.py --synthetic`, which makes its own files. For a folder that somebody chose, the script passes none of their arguments, and Folium refuses them together with a volume that was not made that way.

## Known risks

- The catalog holds exact positions, and thumbnails and previews of the photos. Folium does not encrypt it. Its folder is as safe as the Mac's disk.
- Backups of the Mac include that folder.
- A damaged or hostile picture is opened by macOS' own decoders inside Folium. The RAW developer is in a sandbox, those are not.

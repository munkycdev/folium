# ADR 024 · A first look at real photos

**27 December 2026** · Under ADR 001, 002, 009, 011 and 012
**Status** · Dave chose on 28 December 2026 to have it built and tried on synthetic files. No real photo may be opened until he says that the folder is ready. That is a separate yes, and so is what the guard newly allows.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## What it is for

Everything so far ran on synthetic files. A few real ones answer what those cannot: whether the X-T5's RAW files develop, whether dates, lenses, orientation and pairs are read correctly, and how fast large files are. It is no import and no archive. Nothing is copied to a drive.

## What Dave does

Puts about 50 **copies** into one new folder: some RAW files of the X-T5 with their JPEGs, a few edited pictures, a Live Photo, a video, and some from other cameras or phones. The originals stay where they are. Finder *moves* a file that is dragged to another folder on the same disk, so they are copied with ⌘C and ⌘V, or exported from Photos with *Export Unmodified Original*.

## Defaults

1. **The folder becomes a read-only disk image, and Folium sees the image only.** macOS then refuses every write, whatever a fault in Folium asks for. The copies in the folder are only read: for their checksums, to make the image, and at the end to compare. A sandbox around the whole app would do the same, but the program that develops photos has one of its own, and macOS does not put one inside another.
2. **A new adapter that can only read** (`folium-reader`). It lists, opens and reads, does not follow links and stays inside the image. Creating and moving are not refused at run time, they do not exist in its type. It is a crate of its own, so that the guard can check that it opens files in no other way.
3. **The image plays the archive drive with its lock on.** The first version of this decision made it a source. Then its photos would have no picture, because Folium shows what is on the archive or on an approved card, and new code would have to be written only for the trial. As a locked drive, the image goes through the code that will one day read the real drive: list, read in full, facts, thumbnails, previews, *100%*, videos, Edit. The window must not say what the real drive would let it say, because nobody may think that a photo is safe because of this trial. The drive is called *Test image*. A line that stays says *Temporary copies. Nothing here is archived. Keep your originals.* No page or label calls a photo *archived* or *verified*, also not the list, the order menu, the sum of several photos or the guide. *Archive status*, *Identical pictures*, *Undated* and *Move* are not there.
4. **A catalog of its own, in a new folder.** The trial never opens another catalog. It can be put aside afterwards without losing anything but the trial.
5. **Nothing of it leaves the Mac.** Reports to the project hold counts, formats, times and errors. No picture, file name, place or face goes into Git, a pull request, a check or a message, unless Dave asks for one.

## What is proven first

- With synthetic files on such an image, on a Mac, in each full run: 14 ways to create, move, change or remove a file fail, tried on purpose from outside Folium. Folium itself has no call that would try, and the program that develops photos cannot open a file at all.
- The content of each file in the folder and in the image is the same before and after, by checksum.
- The guard accepts the new crate only without any call that writes, and says so when one is added.
- The feature has passed a full run (ADR 011), built as Dave will use it. A small repair after it runs its own checks and one trial with synthetic files on the Mac that will read the photos. The usual runs take the build for tests, because the other one takes GitHub's Macs 20 minutes. So this one is started by hand, with `release`.

## What Dave decides

- Whether to do it at all, and when the folder is ready. That is a separate yes.
- What the guard newly allows: one part of Folium that opens real files, for reading only.

## How it is built

| Part | What it does | What it cannot do |
| --- | --- | --- |
| `tools/first_look.py`, started by hand | Checks the folder, writes down the checksums of its files, makes the image with `hdiutil create -srcfolder` (format UDRO), attaches it with `-readonly -nobrowse -mountpoint` inside the trial's own folder, compares folder and image, starts Folium, and compares both again once Folium has been quit. After Ctrl-C it says that it did not compare | Deletes nothing, not even the image. Never opens the folder for writing. Replaces no file: no `-ov`. Never passes `-shadow` or `-skipunreadable`. Never answers a password prompt |
| `folium-reader`, a new crate | `ReadOnlyImage::open(path)` and the port `DriveReader` | Apart from these it only says whether the image is still there. Its source is kept by checksum in the guard, like that of the exporter |
| `folium-ffi` | A second constructor, `first_look(folder)`. The drive becomes one field with two cases, synthetic and image, and every place that reads the drive uses it. For an image, `create_new`, `relocate` and `can_move` answer *no* without asking the reader | The card slot and the sources stay synthetic and empty. What would add a card or a source is refused |
| The app, built for release | `--first-look FOLDER` starts it that way, and never through the synthetic show. A line stays under every page, and what leads to something that is not there opens one dialog that says so | Import, sources, the menu of synthetic events, the online map and Export are not there. The key for MapTiler is not read |

**One folder holds the whole trial**: `~/Folium First Look/DATE TIME/`, with the image, the place where it is mounted and the catalog. Each start makes a new one. Dave removes it by hand when he no longer needs it. `first_look` takes that folder and nothing else. It refuses if a catalog is already in it. So neither a card with its lock on nor another catalog can be opened by mistake (ADR 006).

**`ReadOnlyImage::open` refuses** a path that is not the top of a mounted volume, a volume that macOS does not report as read-only (`fstatfs`), and one with more than 500 visible files. It keeps the top folder open and reaches every file from there without following a link, and it refuses everything that is not an ordinary file or folder on that same volume. Each call asks macOS again whether the volume is still there and read-only, also after a read that failed. If it is not, the answer is *not connected*, and never *the file is gone*.

**The script refuses** a folder that has more than 500 files or 20 GB, that is inside `Library`, a photo library or another package, that is on another disk, that needs more room than there is, that holds a file of another owner or one that cannot be read, that holds a link, or a file or folder whose content is still in a cloud. Reading such a file would download it. It says which rule applied before it makes anything. The name of the file is not printed. It goes into `~/Folium First Look/not done.txt`. Hidden files are neither counted nor compared, because Finder rewrites its own whenever it likes.

**What the trial measures.** The purpose is to see whether things are read *correctly*, so counting what was read is not enough. The table begins with the pairs, the Live Photos, how many photos have a small and a large picture, and how many files could not be read or were left out. Then it says for each file type how many there are, for how many the camera and the lens agree with what macOS reads from the same file, differ or are missing, and how long each step took. After that Edit tries up to 12 files of each kind, one at a time and for two minutes at most, and says how many it could develop. The first trial developed all of 190 RAW files before it said anything, and was closed after an hour with nothing to show. Date and place are compared as well, but Folium has one of each for all files of a photo, so a RAW file whose place was read from its JPEG counts as right. Edit is tried also where macOS cannot open the file. Only wide and upright are told apart, so a picture that stands on its head is not noticed. Videos are counted and not compared. A short list then tells Dave what only eyes can judge: the RAW beside its JPEG, and pictures that stand upright.

**Nothing else is printed.** Error texts can hold names. So the table is made of fixed words and numbers, and every other output goes into a file in the trial's folder, also what the compilers say. What was wrong with a command is not repeated. Dave starts the script himself, and no session looks at the screen meanwhile.

**The two ways to run it are kept apart.** The window checks take pictures of the screen and print names. Folium accepts their arguments only if the image holds a marker that `first_look.py --synthetic` puts there with its own files. The script refuses a chosen folder that holds that marker.

## Known risks

- The catalog holds exact positions, and thumbnails and previews of the photos. Folium does not encrypt it. Its folder is as safe as the Mac's disk.
- The trial holds a second full copy of the copies, up to 20 GB each time it is started. Backups of the Mac include it. The script says so before it begins.
- A damaged or hostile picture is opened by macOS' own decoders inside Folium. The RAW developer is in a sandbox, those are not.

## Challenged before it was built

A separate Claude tried to break this plan on 28 December 2026. It found no way to change a file. It found that the window would have called the photos safely archived, that Folium would have started the synthetic show beside them, that a locked card or an existing catalog would have been accepted, that names could leave through error texts, that the table counted what was read and not what was right, and that times would have come from a debug build. All six are repaired above.

## Reviewed after it was built

Two separate Claudes read the result on 28 December 2026. Neither found a way to change a file. The window still said *Files verified* for several photos together, and had an *Archive* column. The table left out a file that Folium could not read, and a RAW file that macOS cannot open was never tried in Edit. A rewritten `.DS_Store` would have been reported as a changed photo. A command without quotation marks would have printed the name of the folder. The guard did not see five other ways to open a file. These are repaired, and checks hold most of them.

**Dave ran it on 28 December 2026** with copies of real photos. Everything was read and developed, nothing differed from macOS, and the copies were unchanged. Two faults showed. The RAW files of one camera had no picture, because macOS does not know that camera. And for some RAW files macOS shows only the stamp of a few pixels with which they begin. In both cases Folium now shows the largest JPEG that the camera has put inside the file, and in the actual size it says so. It finds that JPEG in files that are built like a TIFF, and in those of Fujifilm and Panasonic. Canon's CR3 is not searched, and neither is what Olympus hides in its own notes, so there it depends on macOS. Pictures that were already made are not made again, because only trials have a catalog so far.

Known, and left as it is:

- Every photo says *Only known location*, because Folium cannot know of the originals.
- The program that develops photos is optimised in a first look and not elsewhere, so *Developing* is what a finished Folium would need, and the sliders of a test build are slower.
- Edits of a first look cannot be exported or taken to another one. They stay in its catalog.

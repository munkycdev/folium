# ADR 024 · A first look at real photos

**27 December 2026** · Under ADR 001, 002, 009, 011 and 012
**Status** · Proposed, on paper only. Nothing is built, and no real photo may be opened, until Dave chooses it and says that the folder is ready.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## What it is for

Everything so far ran on synthetic files. A few real ones answer what those cannot: whether the X-T5's RAW files develop, whether dates, lenses, orientation and pairs are read correctly, and how fast large files are. It is no import and no archive. Nothing is copied to a drive.

## What Dave does

Puts about 50 **copies** into one new folder: some RAW files of the X-T5 with their JPEGs, a few edited pictures, a Live Photo, a video, and some from other cameras or phones. The originals stay where they are.

## Defaults

1. **The folder becomes a read-only disk image, and Folium sees the image only.** macOS then refuses every write, whatever a fault in Folium asks for. The copies in the folder are read once to make the image and are not touched again. A sandbox around the whole app would do the same, but the program that develops photos has one of its own, and macOS does not put one inside another.
2. **A new adapter that can only read.** It lists, opens and reads, does not follow links and stays inside the image. Creating and moving are not refused at run time, they do not exist in its type. It is a crate of its own, so that the guard can check that it opens files in no other way.
3. **Its photos are a source, not the archive.** They show as *only known copy*, and no page offers *Move*, *Import* or *Scan the archive* for them.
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

# ADR 013 · Catalog browsing defaults

**25 December 2026** · Chosen during M2 under ADR 011
**Status** · Working defaults. Dave decided item 1 and has not reviewed the rest.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Decided by Dave

1. **A camera's RAW and JPEG pair is one photo without asking** (25 December 2026). The two join when their source, folder, name and capture time all match, and neither matches another file. The inspector says that Folium did it and why, and **Keep Separate** undoes it. That answer survives rescans. Pairing never affects which files are archived or verified.
   Anything less clear stays a suggestion, with a banner that confirms every waiting pair at once. A third file with the same name, such as an export, makes it unclear. If the export turns up after the pair was joined, the pair stays and only the export is a question.

## Settled by the existing decisions

- **A pairing is a pointer.** Undoing it restores two photos. An answer survives rescans.
- **Coverage counts files, not photos.** A RAW without a verified copy is a gap even when its JPEG is safe.
- **A drive scan reads every file once.** Later scans read a file again only if its size or date changed, or when asked to read everything. The catalog keeps the time of the last full read.
- **Missing needs proof.** A copy becomes missing only after a scan reached the end of the right drive, and only outside folders it could not open. A drive that shows no files at all is treated as an empty mount folder. The catalog entry always stays.
- **Only a local capture time counts as a capture time.** That is the camera's own time in a photo, or Apple's local creation date in a video. A file date, a UTC header or a folder name never sets it, so some files show "No date".
- **Thumbnails live in a file beside the catalog.** They can be made again, so recovery points leave them out. A RAW shows the JPEG that the camera put inside it.
- **Large previews live in the same file.** They are up to 2560 pixels wide, enough for a full screen. Folium makes one at once for a photo that is opened, and the others when nothing else is waiting, the latest photos first. They take at most 20 GB and at most a quarter of what the disk could give them. Then no more are made. None is removed for another. A photo without one says so.
- **An unfinished copy found by a scan stays an unfinished copy.** It never appears as a photo.
- **Recovery points are not encrypted yet**, so they are only written beside the catalog on the Mac. ADR 009 requires encryption before one goes to the archive drive or OneDrive.
- **A schema change saves a recovery point first**, and does not proceed without it. Old recovery points are never removed, so they use space. At one million photos each is about 1.3 GB.

# ADR 013 · Catalog browsing defaults

**25 December 2026** · Chosen during M2 under ADR 011
**Status** · Working defaults. Dave has not reviewed them. Item 1 needs his decision before the grid is built.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Needs Dave

1. **Is a camera's RAW and JPEG pair one photo without asking?** ADR 002 treats pairing as a suggestion until it is confirmed. The catalog does exactly that, so a RAW and JPEG shoot first shows every photo twice in the grid, with a suggestion for each.
   I recommend pairing automatically when the source, folder, name and capture time all match, marked as automatic and undone in one step. Anything weaker stays a suggestion. Pairing never affects which files are archived or verified.

## Settled by the existing decisions

- **A pairing is a pointer.** Undoing it restores two photos. An answer survives rescans.
- **Coverage counts files, not photos.** A RAW without a verified copy is a gap even when its JPEG is safe.
- **A drive scan reads every file once.** Later scans read a file again only if its size or date changed, or when asked to read everything. The catalog keeps the time of the last full read.
- **Missing needs proof.** A copy becomes missing only after a scan reached the end of the right drive, and only outside folders it could not open. A drive that shows no files at all is treated as an empty mount folder. The catalog entry always stays.
- **An unfinished copy found by a scan stays an unfinished copy.** It never appears as a photo.
- **Recovery points are not encrypted yet**, so they are only written beside the catalog on the Mac. ADR 009 requires encryption before one goes to the archive drive or OneDrive.
- **A schema change saves a recovery point first**, and does not proceed without it. Old recovery points are never removed, so they use space. At one million photos each is about 1.3 GB.

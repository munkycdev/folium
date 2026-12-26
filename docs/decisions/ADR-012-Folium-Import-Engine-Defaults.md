# ADR 012 · Import engine defaults

**25 December 2026** · Chosen during M1 under ADR 011
**Status** · Working defaults. Dave has not reviewed them. Items 1 and 2 need his decision before a real drive is connected.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Needs Dave

1. **An interrupted file stays where it was being written.** If copying `DSCF0007.RAF` stops half way, the partial file keeps that name in its date folder. The next attempt becomes `DSCF0007-2.RAF`. The catalog knows which one is good. Someone browsing the drive in Finder does not, and the RAW no longer shares a name with its JPEG.
   The alternative is to write to an `Incomplete` folder and move the finished file into place with a rename that fails if the name exists. That is tidier. It also gives the archive writer a rename, which the current contract forbids, and some drive formats may not support the safe form. I kept the stricter reading.
2. **New files go to `YYYY/YYYY-MM-DD/`.** Files without a known capture date go to `Undated/` and are counted in the summary. The layout already on Dave's drive has not been seen and may differ.

## Settled by the existing decisions

- **A restart asks again.** Approval to read a card lives in memory only. Progress is stored. ADR 006 says to ask when continuity is uncertain.
- **Every approved file is read in full before anything is written.** Name, size and date never decide that a file is already archived. One open covers both passes, and the second pass must match the first. What counts as already archived is decided by a look at the drive, not by the catalog alone (ADR 018).
- **A same-named file on the drive is compared before it is avoided.** If its content is identical, it is recorded as the copy. Otherwise the new file gets another name.
- **A failed checksum waits for a person.** The damaged copy stays. Folium does not try again by itself.
- **Cancelling keeps the batch.** Resume import covers the original outstanding files only. If the app stopped before listing the card, there is no list to hold it to, so only Import new is offered.
- **Unknown file types are reported and left on the card**, unless the photographer picks them explicitly.
- **Return does nothing on the card prompt.** A stray key press is not consent. Escape means Not now.
- **A RAW and a JPEG with one name count as one photo in summaries.** The catalog stores no pairing. ADR 002 makes that a suggestion until it is confirmed.
- **The catalog has no delete.** Triggers refuse it, and the guard rejects such SQL in source.

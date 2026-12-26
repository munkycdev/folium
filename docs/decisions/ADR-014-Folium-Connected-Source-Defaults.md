# ADR 014 · Connected source defaults

**25 December 2026** · Chosen during M3 under ADR 011
**Status** · Working defaults. Dave has not reviewed them. None blocks further work on synthetic sources.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Defaults

- **A source is not a card.** Cards need a decision at every insertion (ADR 006). Connected sources have their own port, and it cannot open a card. The catalog refuses a card that has the identity of a source, and the reverse.
- **One queue, card first.** Every page of a source's listing becomes queue entries in the same transaction that stores where to continue. An approved card is served between any two files of the backlog.
- **Listing does not wait for the archive.** Folium learns what exists while the drive is away. Only copying waits.
- **Silence proves something only at the end of a whole listing.** Until then, and always for exports and selections, a file that is not mentioned stays as it was. If a listing that held files comes back empty, it is not believed.
- **A removal changes one fact.** That copy is marked as gone. If the file was never fetched, its source names it, and it needs no attention any more. ADR 022 says when a photo leaves the Catalog because of this.
- **A changed file is another file.** The earlier version keeps its catalog entry and its archived copy. A version that was replaced before Folium could fetch it is not recoverable, and only its listing is kept.
- **A renamed file is not fetched again.** The archived copy keeps its name.
- **A reduced version is never fetched in place of an original.** The gap is shown with the source's reason.
- **Live Photo parts join without asking** when they carry the same identifier or the source links them. A still whose motion is nowhere shows that gap. The two are two files, verified separately. The photographer can separate them. This is a stronger basis than the matching names in ADR 013 item 1, which stays Dave's decision.
- **A Takeout sidecar is kept as it came.** Its time is in UTC and does not say where the photo was taken, so it does not set the capture date.

## Known cost

Each file is read twice, once to learn what it is and once to copy it. For a cloud file that is two downloads. OneDrive publishes content hashes that could avoid the first one. That needs checking against the real service, and the copy would still be verified against the bytes that Folium received.

A connection that drops during a copy leaves a partial file on the archive drive, because nothing is ever deleted. Network sources will do this far more often than cards. That raises the importance of ADR 012 item 1, where Dave decides where partial files live.

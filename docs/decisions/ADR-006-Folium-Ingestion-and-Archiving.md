# ADR 006 · Confirmed card imports and automatic archiving

**24 December 2026** · Folium desktop  
**Confirmed direction** · Ask before every camera card import, then automate the approved work. Keep Apple Photos, Google Photos and OneDrive active. The assistance setting in ADR 007 cannot waive confirmation.

## The experience

Inserting a card opens a choice. Only an explicit import action starts work. Once approved, Folium checks for exact archive matches, copies missing originals, verifies them, builds previews and prepares the shoot for review. No per-file questions, tagging, rating or album decisions are required. The following control labels are proposed.

## One approval per card insertion

| Event or control | Behaviour |
| --- | --- |
| A card appears, including at launch | Show the card identity and archive availability using mount information only. Recognising the card supplies a friendly name. Do not enumerate media, read file contents, hash, generate previews, analyse, register assets or queue transfers. |
| **Import new** | Authorise discovery of the photos, videos and associated files present on this card for this batch. Establish the batch inventory once. Preserve provenance for verified matches and archive only missing files. A later addition requires a fresh decision. |
| **Choose items…** | Open an on-demand, read-only browser. Read only what the picker needs for the selection. Keep temporary selections outside the catalog. Require **Import selected** with a clear scope before ingestion. Show which companions are included. |
| **Not now**, Escape or dismissal | Leave the card alone. Do not prompt again for that insertion unless the photographer deliberately reopens Import. No deferred import, background retry or default action on timeout. |
| Removal and reinsertion | Expire permission to read that card. Offer **Resume import** for the outstanding approved batch if applicable. Confirm again before reading the reinserted source. A second card gets its own decision. |

Enforce the decision in the Rust engine before dispatching work. A recognised volume, remembered folder permission, watched parent folder, previously scheduled job or assistance level cannot bypass it. Bind the grant to the current card, mount session and approved batch. Repeated mount notifications and duplicate clicks cannot create duplicate jobs. If continuity is uncertain, ask again. No “always import this card” setting.

Keep already approved progress through a restart. Recheck the original batch and the mount session before further reads. Returning the designated archive alone may resume the approved batch while the source remains authorised. Missing or changed items stay visible. Do not silently broaden the selection. Independently authorised cloud ingestion continues on its own schedule.

A cloud source can provide a file first. Another source may later provide the same bytes, a different encoding, an edit or an extra component. Preserve each source’s evidence. Never infer what one service contains from another service’s inventory.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

Apply `AGENTS.md` to all paths. Read source media only. Never format or modify a card. Never propagate a disappearance. Retain source records, history and every copy. The archive writer is the only component permitted to create files on the designated removable drive.

## Set up once

1. **Identify the archive.** Record the selected volume and destination identity. Inventory its existing contents without reorganising folders. Include drive-only files. Never assume the drive is complete. Expect historical Apple Photos gaps.
2. **Connect the sources independently.** Let the user connect folders and accounts, and name familiar cards. Keep a record of the access actually granted. Naming a card never pre-approves imports. Resolve ambiguous devices before offering import.
3. **Make results useful immediately.** Start the browsable catalog as soon as metadata arrives. Queue missing files, then reconcile against the archive inventory before creating copies. Matching reviews and local analysis never hold up a known safe transfer.
4. **Offer launch at login.** The same app can keep working in the menu bar when its window closes. Quitting pauses work. Reopening reconciles pending jobs, connected cards, watched folders and provider changes. No separate background service is required.

## Active sources

| Source | Normal path | What Folium can claim |
| --- | --- | --- |
| X-T5 cards | After confirmation, process only the approved batch. Track RAW, JPEG, video and associated files independently, including companions arriving on another approved card. | Report only what was read from each card. Never claim that a missing companion is backed up. |
| OneDrive | Use Microsoft Graph delegated `Files.Read`. Enumerate, persist progress and follow changes while running. Catch up after a restart. | Report the last successful scan and its scope. A remote removal marks that copy unavailable. |
| Apple Photos | Accept unmodified original exports into a watched source folder. Allow selected imports. Detect still and motion files independently and preserve original metadata and supplied edits. | Report the scope of each delivery. A selection or export cannot establish whole-library coverage. |
| Google Photos | Support initial and recurring Takeout deliveries. Watch an authorised folder, recognise multipart batches, retain sidecar provenance and process archives without requiring a second full extraction on the Mac. Offer the Picker for selections. | Report which deliveries and parts arrived. Flag gaps, overdue deliveries and schedule renewal when known. Treat Picker selections as partial. |

For Google Photos, offer setup guidance for a Photos-only Takeout schedule where eligible. The user must set up the export and make the deliveries accessible. Do not rely on direct OneDrive delivery or silently connect another account. Keep existing export packages intact.

For Apple Photos, test whether a scheduled Mac Shortcut can deliver unmodified originals reliably. Require comparison against known originals, both Live Photo components, video, edited items, cloud-only assets, interrupted runs and late arrivals with old capture dates. This experiment is **unverified**. Keep original export available and never silently enable Photos library write permissions.

## Copy and verify

Use one durable queue across all sources. Give an approved card batch priority over the historical backlog so the photographer can finish a new import during a large cloud scan. Process in bounded streams. Keep each file’s source revision, copy history, checksum, target path and last successful verification. A queue entry or a preview cannot replace original bytes.

- If matching original bytes are already verified anywhere on the designated drive, record the existing copy. Coalesce concurrent requests for the same bytes. Preserve all source copies. Similar appearance, time and filename are insufficient.
- Create only missing files, exclusively, under the original capture date. Preserve existing folder structures. Choose a fresh name on collision. Flag uncertain dates for review. Never silently substitute the import date.
- Read each completed copy back and compare it with the source checksum. Track RAW and JPEG companions, videos, Live Photo components and imported edits individually. Preserve interrupted or mismatched files separately from verified media.
- If the drive is absent, wrong or full, pause affected transfers. Do not redirect originals to the Mac. If the card is removed too, request the card again unless the exact bytes are accessible elsewhere. Reconcile before retrying. Treat offline status, source coverage and archive verification as separate facts.

## Ask for attention only when useful

A completed card import gets one quiet summary with **Review shoot**. Routine cloud arrivals appear in the catalog. Group persistent problems in **Needs attention** and suppress repeated alerts while the situation is unchanged. Review is optional. A suggested album stays private.

| Example | Suggested message |
| --- | --- |
| A card holds 134 confirmed RAW and JPEG pairs plus 3 videos | **134 photos · 3 videos** — 259 files copied, 12 already on the archive. All 271 files verified. |
| The card was removed before the drive returned | **12 files still need the card** — Reconnect the card and archive, then choose Resume import. |
| One source is awaiting another export | **Apple Photos** — Last export processed. Newer items have not been checked. |

The first message covers that card alone. Never present a global “all backed up” badge based on partial source coverage.

## First implementation tests

Run with synthetic media and a recording storage adapter. Assert zero destructive requests, zero writes to sources and zero writes to a substitute drive.

- Insert a familiar card with assistance at maximum. Try launch, duplicate mount events, watched folders, scheduled retries, dismissal and timeout. Until explicit action, expect zero media reads, catalog additions, preview work or transfers from that card.
- Open the picker, then cancel. Only on-demand picker reads are allowed. Repeat with two selected captures and verify that only approved components enter the catalog or queue.
- Confirm a batch, interrupt it and reinsert the card with new files. Confirming **Resume import** authorises only the original outstanding files. A second card and new additions require separate choices.

1. Confirm two imports of the example card, including a restart and a simultaneous identical OneDrive arrival. Verify 259 new archive files on the first pass, zero additional files on the second and intact source records.
2. Remove both devices mid-import. Return a different drive at the same path, then the correct drive without the card. Show the unresolved files accurately. Reconnect the card, verify that work waits for **Resume import**, then finish without replacing partial files.
3. Supply a drive-only RAW, an Apple-only Live Photo, a Google-only video and an identical photo from all three services. Verify the union, one archive copy of identical content, and separate verification for each Live Photo component.
4. Skip a Takeout part, interrupt a OneDrive scan and provide a partial Apple export. Keep all three limitations visible even if every known file has been verified. Restore the missing inputs and reconcile.
5. Simulate a remote removal, a full disk, a filename collision, a changed file under the same name and a failed checksum. Preserve all existing bytes and keep invalid copies out of the verified count.

## Provider references

- [Microsoft Graph drive changes and permissions](https://learn.microsoft.com/en-us/graph/api/driveitem-delta?view=graph-rest-1.0)
- [Apple Photos access levels](https://developer.apple.com/documentation/photos/phaccesslevel) and [exporting unmodified originals](https://support.apple.com/en-ie/guide/photos/pht6e157c5f/12.0/mac/27)
- [Mac Shortcuts automation triggers](https://support.apple.com/guide/shortcuts-mac/add-automations-apdfbdbd7123/mac)
- [Google Photos API scopes](https://developers.google.com/photos/overview/authorization) and [Google Takeout schedules and delivery options](https://support.google.com/photos/answer/3024190?hl=en)

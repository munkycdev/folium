# Photo library project

## Overriding rule from Dave

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

### Two exceptions that Dave confirmed on 26 December 2026

Folium may **move** files on the archive drive in these two cases and in no other. Each exact change was restated to Dave and confirmed separately. Neither allows deleting anything, and neither is an approval to run on a real drive.

1. **Duplicates.** Pictures with identical bytes, no videos and no Live Photos, move to the folder `Duplicates` on the same drive, under their old paths, when Dave presses *Move*. The copy with the oldest file date stays. It is read again and compared before another one moves. Folium never deletes anything in that folder. Dave cleans it by hand.
2. **Undated.** Files in the folder `Undated` of the archive drive move to the normal folder for their date on the same drive: at once when Dave types the date, and when Dave presses *Move* for a date that Folium found. Files that belong together move together.

For both: each file is checked before and after, nothing is overwritten, every move is logged and can be put back, and sources are never touched. ADR 020 says how. Everything else in the rule stands.

## Required behavior

- Use read-only access to source media. Keep the catalog, analysis, ratings and edit instructions separate from the sources. Where a provider cannot enforce read-only access, prefer exported copies or a picker. Do not silently expand permissions.
- No trash, unlink, destructive move, replacement, truncation, in-place edits, pruning, automatic expiry or remote delete propagation. Never treat an original or user-created version as disposable cache data.
- A missing file, unplugged drive, permission failure or remote deletion marks that location unavailable. Retain its catalog entry, history and every other copy. Never mirror a deletion.
- Group duplicates and bursts virtually. Rejection is a reversible flag. Removing an item from an album changes membership only. Revoking an invite changes access only.
- Preserve existing capture-date folders. New copies use the original capture date when known, create new paths exclusively and never overwrite a collision. If the date is uncertain, flag it for review.
- Before connecting real media, verify every write path, including inherited Greycard commands, shortcuts, archive actions and background workers. Hiding a button is insufficient. Use synthetic fixtures and a recording storage adapter to test that no destructive request is attempted. Repeat these checks after upstream updates.

## Central removable archive

**The designated removable drive is the single destination for consolidation. Never assume it is complete or the only copy.** Keep every existing source copy. Build the catalog from the union of the drive, Apple Photos, Google Photos, OneDrive and any future connected sources. Discover and search media even when the drive is disconnected.

- Include Apple Photos in automatic archiving going forward. Its historical absence from the drive is expected. Inventory existing drive contents before backfilling accessible originals from every source. Treat existing drive-only files as archived with one known location.
- Track source identity, file version, locations, archive path, content checksum and last verification time per file. Track RAW, JPEG, edited versions, videos and both Live Photo components separately. Preserve provenance when multiple sources provide identical content.
- Queue missing files automatically. Persist work across app restarts. When the configured drive returns, verify its identity, reconcile the queue with current contents and resume automatically. Never write to a substitute drive or an empty mount folder. Pause if space runs out.
- Only the archive writer may create new files on the drive. Stream accessible originals into capture-date folders without requiring the library to fit on the desktop. Always use exclusive creation. If a verified identical file exists anywhere on the drive, link its location in the catalog instead of creating another copy. Preserve distinct files even if names collide.
- Read back each completed copy and compare its content checksum with the source before marking it verified. Track pending, copying, awaiting verification, verified and needs attention separately. Keep interrupted or mismatched writes separate from verified media. Never overwrite or delete partial files. If an original is inaccessible, show why and never count a preview as a verified original.
- Test repeated scans, identical files from two providers, different contents with the same name, Apple Live Photo pairs, a full drive, the wrong drive, unplugging mid-copy and failed verification. A retry must never replace an existing file or duplicate an already verified copy.

## Archive coverage

- Record what was scanned, when, and any limits or failures for each source. A picker selection or partial export establishes coverage only for the items provided. Distinguish unchecked, unavailable and absent from a completed scan.
- Report source coverage separately from verified backup coverage of known files. Show which files have only one known location and which copies remain unverified. Never infer that the entire archive is safe from a percentage of cataloged items.
- Verify copies by matching file content. Similar images, filenames, dates, previews and JPEG renditions cannot establish a backup of a RAW original. Track each file and its locations separately even when grouping assets for display.
- Test with a cloud-only video, a drive-only RAW, a corresponding JPEG online, an interrupted scan and a disconnected drive. All known items must remain discoverable, gaps must stay visible and no original may be changed.

## Initial product direction

Build a native client that can search the catalog while originals are offline. Sources include a removable drive, OneDrive, Apple Photos and Google Photos. Keep photo and video discovery independent of physical folders. Suggest albums, stack similar shots and suggest favorites reversibly. Keep all media accessible.

Publish only selected albums for anonymous guests with a valid album-specific invite code. Default to a reviewed selection. Keep new dynamic matches private until Dave approves publication. Guests receive viewing access to approved renditions only, with no library access or source credentials.

## Enforce the card decision across sessions

A recognised card still needs a decision on each insertion. On detection inspect mount information only. No scan, import, hashing or indexing before an explicit choice. An on-demand picker may preview items transiently. Only Import new, Import selected or an explicitly confirmed resume can authorise the relevant batch. Not now, dismissal and timeout leave it alone. An assistance setting can never grant access. See ADR 006.

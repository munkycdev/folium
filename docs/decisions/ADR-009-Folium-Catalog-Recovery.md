# ADR 009 · Catalog resilience and recovery

**Accepted direction · 24 December 2026**  
**Related decisions** · ADR 001, desktop architecture · ADR 004, local storage · ADR 006, archiving · ADR 008, publishing

## Decision

Keep one authoritative SQLite catalog on the Mac. Save versioned snapshots on the designated removable archive and support independent, encrypted catalog backups to a dedicated OneDrive app folder. Offer **Restore Folium** during setup and a documented, portable export for long-term access.

**A catalog backup preserves the work done in Folium.** Original photographs, videos, imported edits and published media need their own preservation and verification. If the Mac and the drive are lost together, a restored catalog can identify a missing drive-only RAW. It cannot recreate the file. Show catalog recovery, source coverage and verified media copies separately.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

Apply `AGENTS.md` throughout. The backup system has no authority to prune or replace media, prior snapshots or interrupted writes. Only the archive writer may create files on the designated volume. Give snapshots a separate directory outside the date-based media tree. Exclude snapshot packages from media ingestion.

## What a recovery point contains

| Include | Restore behaviour |
| --- | --- |
| Stable IDs, captures, assets, copies, source history, original dates, corrections, matching decisions, checksums and verification history | Preserve the catalog’s evidence. Label historical observations with their dates and recheck current availability. |
| Albums, rules and overrides, picks, ratings, flags, annotations and confirmed identities | Restore the photographer’s decisions before recomputing suggestions. |
| Version history, working edits, masks, recipes, preferences and any learned taste data required to reproduce the photographer’s work | Include non-rebuildable supporting files, recipe versions and renderer identifiers. Flag unsupported operations and retain their data. |
| Publishing configuration, approval history and edition identifiers | Reconcile with the host after authentication. Never reactivate a revoked invitation or publish a pending change during recovery. |
| Application preferences, assistance levels, offline pins, source checkpoints and pending work | Keep intent and progress. Revalidate destinations, permissions and outstanding jobs before further work. |

Exclude regenerable thumbnails, Smart Previews and analysis indexes. Preserve user corrections and any unique creative data independently of those caches. Exclude credentials, access tokens, raw invite codes, active sessions, recovery secrets and camera-card grants. Reconnect sources explicitly on the replacement Mac.

## Recommended v1 implementation

### Write and verify

1. After catalog changes, schedule a recovery point for each enabled destination independently. As a starting policy, coalesce changes into one daily snapshot while Folium runs, catch up on launch or reconnection and offer **Back up now**. Take a verified pre-migration snapshot before a catalog upgrade. Do not block cloud backup on drive availability.
2. Use SQLite’s online backup facility to capture a consistent catalog. Pin any referenced immutable side files to that revision. Record catalog ID, format and schema versions, creation time, dependencies and integrity information. Ensure every required dependency is recoverable from that destination alone.
3. Encrypt locally using an established authenticated backup format. Protect personal metadata inside the encrypted package. Create an exclusive, uniquely named recovery point. Never synchronise the live SQLite files through a cloud folder.
4. Read back from the actual destination, authenticate the contents, check the database and validate referenced files in isolation. Only a successful check advances that destination’s **Last verified** timestamp. Preserve incomplete uploads separately. If a quota is exhausted, retain the last known good snapshot and report the gap.
5. Show the date, size, destination and verification state of each recovery point, plus any unsaved interval. Provide a restore test that opens an isolated catalog without issuing external writes. Measure storage growth on a representative library before finalising the cadence.

### Independent access and recovery

Keep the OneDrive photo connector on delegated `Files.Read`. Request separate consent and use a separate token context for the backup adapter. Evaluate delegated `Files.ReadWrite.AppFolder` against a personal test account. Microsoft labels this delegated scope as preview. It permits changes and deletion within the app folder. Restrict Folium’s adapter to listing, reading and creating new backup objects. Require fail-on-conflict writes. Never silently request drive-wide write access if the narrow scope fails.

During setup, provide a recovery key the owner can store independently of the Mac, archive and backup account. Verify that it works before relying on encrypted recovery. The Mac can keep its working secret in Keychain. Losing the Mac must not require access to its old Keychain. Keep recovery secrets out of snapshots, exports, logs and guest services. Make clear that an encrypted backup cannot be opened if every usable key is lost.

### Restore Folium

1. Choose **Restore Folium** and select a drive snapshot or sign in to the backup account. Show available recovery points and their dates.
2. Request the recovery key. Restore into a fresh, isolated catalog. Verify before opening. If a package is incomplete, damaged or incompatible, leave the active catalog intact and offer another recovery point. Run any migration on a separate working copy.
3. Preview counts, named edits, unresolved dependencies and the latest recovered change. Activate the restored catalog only after confirmation. Retain the previous catalog. Keep a single active writer.
4. Reconnect authorised sources and verify the designated drive by identity. Reconcile jobs before resuming. Require fresh approval for camera cards. Keep unavailable items discoverable, regenerate previews progressively and report remaining gaps. Never substitute a JPEG for a missing RAW or assume a previous verification proves present availability.

A recovery point carries a seal, a digest of its content. One whose seal differs only in upper and lower case in the name of its own table is accepted (chosen by Claude on 26 December 2026). Before, it was refused although everything in it was right.

## Portable export

Offer a separate, explicit export to a new destination. Include documented, versioned UTF-8 JSON, a CSV inventory, stable identifiers, relative media references, checksums, album rules and memberships, annotations, edit recipes and supporting mask data. Include a human-readable field guide, units and relationship examples. Warn about names, places and other personal data before writing a readable export. Omit secrets. Preserve the instructions for proprietary effects even when another renderer cannot reproduce their appearance exactly.

## Acceptance checks

Use synthetic fixtures, an empty replacement Mac profile and recording storage adapters. Require zero destructive operations.

- Restore independently from each destination with the other offline, no original Mac and no saved session. Confirm named edits, masks, people, album overrides, assistance choices and publishing history.
- Lose the Mac and archive in the simulation. Restore cloud metadata for a drive-only RAW, show its original as missing, and verify a surviving cloud file independently.
- Exercise a wrong key, truncated upload, absent side file, unsupported schema, full drive, revoked cloud permission and a name collision. Preserve the working catalog and earlier recovery points.
- Replay an interrupted card import and stale publication after restore. Require a new card decision and honour current guest revocations. Record zero accidental imports or publications.
- Open the portable export using a separate parser and reconstruct a sample album and its edit references without launching Folium.

## Implementation references

- [SQLite online backup API](https://sqlite.org/backup.html)
- [OneDrive app folders](https://learn.microsoft.com/en-us/graph/onedrive-sharepoint-appfolder) and [Microsoft Graph permission scope reference](https://learn.microsoft.com/en-us/graph/permissions-reference#filesreadwriteappfolder)
- [OWASP key management and recovery](https://cheatsheetseries.owasp.org/cheatsheets/Key_Management_Cheat_Sheet.html)

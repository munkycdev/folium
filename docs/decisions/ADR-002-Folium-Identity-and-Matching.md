# ADR 002 · How Folium recognises a photograph

**Accepted 24 December 2026** · Catalog vocabulary and matching policy  
**Related decision** · ADR 001 · One Mac, one catalog, an embedded Rust engine

Organise the catalog around what the photographer captured. Track each distinct file and every known copy independently. A grouping decision can change what appears in the grid. It can never establish that a file is safe on the archive drive.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

## Catalog vocabulary

| Term | Meaning |
| --- | --- |
| Capture | One shutter release or recording. A Live Photo can include both a still and motion under a single capture. |
| Asset | One distinct file by content. The RAW, camera JPEG and an imported edited JPEG are separate assets. |
| Copy (`AssetCopy`) | An occurrence of an asset in storage, including the first one discovered. Keep each source reference and its history. |
| Source | A connected library, account, folder or drive. One source can hold several copies. |
| Place | Where the photo or video was taken. Reserve “Location” for geography. Use “Storage” and “Copies” in the inspector. |
| Version | A non-destructive interpretation of a capture, with a reference to its input and any edit instructions. |
| Rendition | A rendered representation of a version, such as the image approved for a shared album. |
| Stack | A reversible group of distinct captures, such as a burst. Each frame remains independently selectable. |
| Album | A curated collection. Membership changes leave all media intact. |
| Smart Album | A saved rule that finds matching catalog items as the library changes. New matches stay private until approved for sharing. |

An imported Lightroom export remains an asset even after someone identifies it as an edit. Folium can record that relationship without claiming to know the original editing steps.

## Matching policy

The Rust engine evaluates each relationship separately. Apply deterministic links automatically. Offer probable links for review. Keep all associations reversible and preserve the evidence behind them.

| Question | Evidence | Folium’s action |
| --- | --- | --- |
| Are these copies of the same file? | Matching lengths and full content checksums of the original bytes | Associate the copies with one asset. Preserve every occurrence and its provenance. |
| Do different files belong to one capture? | An explicit, unambiguous pairing from a trusted source, such as a linked still and motion component | Group under one capture. Track and verify each component separately. |
| Are this RAW and this image one shutter release? | The same source, folder, filename stem and capture time, cameras that do not contradict each other, and no third file that matches as well | Group under one capture, marked as automatic, and undo it in one step. *Amended by Dave on 25 December 2026. ADR 013, item 1, has the details.* |
| Might these files belong together? | Anything weaker, such as a second file with the same name and time | Suggest a pairing. Keep each file independently discoverable while the decision is pending. |
| Is this an edit or recompressed image? | A close visual match with a different crop, encoding or resolution, without a reliable derivation record | Offer a side-by-side comparison. A confirmed relationship still leaves two distinct assets. |
| Are these different frames of the same scene? | A burst sequence or a cluster of visually similar shots | Keep distinct captures. Suggest a stack when useful. |
| Is evidence missing or contradictory? | A preview alone, a reused filename, conflicting identifiers or an inaccessible original | Preserve observations and uncertainty. Defer the link until better evidence or a user decision is available. |

Evidence for one question cannot answer another. A user can confirm that two images came from one shutter release. Only verification of the file content can establish an exact archive copy. A chain of tentative suggestions never becomes a confirmed association.

## Reference behaviour for implementation

- Record the relationship, participants, supporting evidence, decision and origin of each link. Give users a plain-language explanation. Let them separate items again without losing ratings, edits, album references, source history or approved renditions.
- Respect a decision to keep items separate across rescans. Retain verified content facts even when the user chooses to display copies separately. Review can wait while discovery and safe archiving continue.
- Keep source observations separate until content is known. Repeated observations of the same source item and revision count once. A changed file at a familiar path requires fresh verification. Retain the prior history.
- Inventory the designated drive before backfilling it. Reuse an existing verified match anywhere on that drive. Only the archive writer may create a missing copy. Follow `AGENTS.md` for drive identity, exclusive creation, date folders, interruptions and read-back verification. A missing source changes availability only.
- Report verified archive coverage of known assets separately from the scope of each source scan. Keep unresolved originals visible. Never infer complete coverage from the items a picker or partial export supplied.

## Worked example and acceptance checks

A single X-T5 shutter release produced a RAF and a JPEG. The pair is confirmed. Each row describes a distinct asset whose copies have been compared by content.

| Asset | Known copies | Verified on designated drive |
| --- | --- | --- |
| DSCF4821.RAF | OneDrive, removable archive | Yes |
| DSCF4821.JPG | Google Photos, OneDrive | No |

The catalog shows **one capture**. The inspector reports **2 assets · 4 copies · 3 sources** and **1 of 2 assets verified on archive**. Queue the JPEG once. After successful read-back, expect five copies and two verified assets. Repeat the scan and expect zero additional writes.

Run these additional checks with synthetic fixtures and a recording storage adapter before connecting real media.

1. Change the Google JPEG’s bytes to simulate recompression. Expect a third asset, independently eligible for archiving, even if a person confirms the same capture.
2. Supply six similar burst frames. Stack and unstack them. Retain all six captures and each frame’s annotations.
3. Link a suspected export, undo the link, and rescan. Preserve both files, their histories and the decision to keep them separate. Leave existing guest access unchanged.
4. Supply only the still from a known Live Photo pair. Show the missing motion component as unresolved. Never report the pair as fully verified.

Every scenario must record zero destructive requests.

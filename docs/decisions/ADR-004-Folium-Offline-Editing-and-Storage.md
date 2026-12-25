# ADR 004 · Offline editing and local storage

**Accepted 24 December 2026** · Folium desktop  
**Resolves** · Offline editing question in ADR 003  
**Builds on** · ADR 001, desktop architecture · ADR 002, identity and matching

## Decision

Folium v1 supports browsing, organising and editing photographs during long periods away from the removable archive. The Mac retains the catalog and durable edit history. People can prepare an album for travel and see exactly what will work before unplugging the drive. The full library never needs to fit on the Mac.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

Apply `AGENTS.md` throughout. A pin changes local availability preferences. Unpinning, changing the storage budget or disconnecting a source never authorises media deletion. The removable archive remains the single consolidation destination. It may be incomplete. A Smart Preview never counts as a verified copy.

## Four levels of availability

| Representation | What it enables | Local policy |
| --- | --- | --- |
| Thumbnail | Browse the grid and identify search results | Keep locally once generated. An unavailable thumbnail leaves a discoverable catalog entry. |
| Preview | View a photograph full screen and compare compositions | Cache locally as space permits. Indicate when only a thumbnail is available. |
| Smart Preview | Adjust a photo offline using a smaller editing representation linked to the exact source asset | Prepare for explicitly pinned albums and automatically for current work, Lightbox selections, favourites and recent imports within budget. |
| Original | Develop from the source at full resolution, check fine detail and produce a full-resolution export | Resolve an accessible copy of the exact input, including a verified equivalent from another source. Keep availability separate from archive verification. |

These are capabilities. A single representation may satisfy several needs. A camera JPEG can be browsed while its corresponding RAF remains unavailable for RAW editing. Track availability per input and version, then summarise it per capture and album.

## Make Available Offline

Show the estimated additional space required before preparation. Count shared inputs once across albums. Report progress as the engine prepares the selected interpretations. Distinguish ready, preparing, waiting for source, insufficient space and failed. A pin expresses intent. Claim readiness only after the local data can be opened without the network or drive.

For example, an album of 80 photographs might show **76 ready to edit · 3 view only · 1 unavailable**. Identify the affected photographs and the reason for each gap. Keep the rest usable immediately. Track video playback separately. A poster frame cannot establish offline playback, and a still image cannot stand in for a Live Photo’s motion component.

## Storage budget

Keep the catalog, edit instructions, masks, named versions, pending jobs and preservation records outside the preview budget. Never treat source media, archive copies, imported edits, exports or approved shared renditions as cache data.

Recommended scheduling defaults for v1 follow.

1. Account for existing data and available disk space. Reserve space for durable catalog writes. Give explicit offline requests priority over speculative preparation.
2. Reuse an existing compatible representation for the same input. Keep pinned work available across restarts. When a Smart Album gains members, show the new items as pending until prepared.
3. If a request exceeds capacity, show the shortfall and pause work that cannot fit. Keep existing media and saved work intact. Lowering the budget never triggers a destructive cleanup. Do not mark a save successful if its durable write failed.

## From an offline edit to a full-resolution export

1. Bind the Smart Preview to a specific asset and source revision. Store edits in the catalog. Express crop and mask geometry in image coordinates so adjustments carry across resolutions.
2. Allow composition, colour and local adjustments on a suitable Smart Preview. Label the preview in Edit. Require the full-resolution input for critical focus, sharpening and noise checks. Explain unavailable controls.
3. When the user requests a full-resolution export without the original, persist the selected edit revision, required input, output settings and destination. Show **Waiting for original**. Further edits leave the queued revision unchanged.
4. While Folium is running, or at next launch, reconcile waiting work. Verify the input before rendering. A matching filename or a related JPEG is insufficient. If the original changed, keep the work and surface the conflict. A wrong drive at the same path must receive zero writes.
5. Resume an already requested export when the correct input and destination are available. Create the output exclusively, preserve partial files and reconcile completed jobs before retrying. Never overwrite an existing file. Only the archive writer may create files on the designated archive. Reconnecting never publishes an edit or changes guest access.

## Acceptance checks

Use synthetic fixtures and a recording storage adapter before connecting real media. Assert zero destructive requests in every case.

- Pin two overlapping albums. Check the space estimate and shared preview reuse. Simulate a full disk mid-preparation. Show accurate counts and retain all previously prepared items.
- Quit, unplug the drive, disconnect the network and reopen six months later. Browse and search the catalog, open a pinned photo, edit a mask and save a named version. Verify that reopening preserves the work.
- Queue a full-resolution export, then revise the working version. Present a different file under the same name. Expect the job to wait. Restore a verified copy of the correct original and expect one export of the requested revision, even after another restart.
- Remove access to a cloud source in the simulator. Preserve the catalog, edits and existing archive evidence. Show source availability, offline readiness and archive verification as separate facts.
- Provide only a camera JPEG, a video poster and the still component of a Live Photo. The interface must not promise RAW editing, offline video playback or a fully available Live Photo.

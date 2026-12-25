# ADR 008 · Shared albums and guest participation

**24 December 2026** · Folium desktop and hosted guest experience  
**Accepted release scope** · V1 supports viewing, favourites and comments. The publisher can enable each social feature independently per album. Guest photo and video contributions come later.

## Publishing model

The photographer curates an album on the Mac. A separate hosted service serves the approved edition while the Mac is offline. As described in ADR 001, the desktop engine remains on one host. The guest service receives only approved renditions and publication data. It has no access to the catalog, source credentials, removable archive or original files.

The unit of approval is the exact edition a guest will see. Changing the private album never changes an existing publication by itself.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

Apply `AGENTS.md` on the Mac and the host. Revoking an invitation, expiring access, unpublishing an edition or withdrawing an item changes visibility only. Retain every rendition and all original media. Never give a storage lifecycle rule permission to expire media.

## From the photographer’s desk

1. **Prepare.** Start from a regular or Smart Album. Choose a cover, title, description, sequence and presentation. Select the version of each photo or video. Include only the captions, dates and places the photographer intends to share.
2. **Preview as guest.** Show the actual renditions and the effective guest permissions at phone and desktop sizes. Flag location disclosures, including map pins, place names and captions. Strip embedded geographic metadata by default. Never infer permission to publish an exact coordinate from its presence in Explore.
3. **Publish.** Freeze the reviewed selection, settings and rendition identifiers. Upload into a private staging area. Activate the complete edition only after all approved assets are ready. An interrupted first publication stays private. An interrupted update leaves the last published edition available.
4. **Review changes.** Show additions, withdrawals, replacement edits, revised captions and permission changes separately. The photographer can publish a subset and leave other changes pending. An existing invitation follows the latest approved edition of that album while valid. Make that audience visible before approval.

**Example.** A private Smart Album grows from 36 to 40 photos. The photographer also makes a new monochrome edit of a published photo. Shared shows **36 live · 4 new · 1 revised**. Approving two additions brings the guest count to 38. The colour rendition remains live until its replacement is explicitly approved.

## Presentation

| Format | Guest experience |
| --- | --- |
| Gallery | Browse a responsive photo grid, open a full-screen viewer and play approved video renditions. |
| Story | Read an ordered sequence of chapters, photographs, video and text. Optional maps show only approved places. |
| Timeline | Follow a collection across occasions using the date precision chosen for publication. Keep exact capture times private unless included. |

Design for a guest opening the invitation on a phone. No app installation or account is required. Let the photography lead. Keep administrative controls in the desktop Shared module.

## Recommended v1 defaults

These defaults are proposals within the agreed scope.

| Control | Behaviour |
| --- | --- |
| Invitation | Require a valid album-specific code. Support separate revocable invitations to the same album and optional expiry. Clearly state that anyone with a valid code can use it. |
| Favourites | Off initially. When enabled, let a guest mark and unmark favourites in that album. Keep guest feedback separate from the photographer’s ratings and selects. Treat a browser session as an anonymous visitor, with no promise of cross-device identity. |
| Comments | Off initially. When enabled, offer plain-text comments with an optional display name. Label names as guest-supplied. Start with photographer review before a comment becomes visible to other guests. |
| Downloads | Off initially. When enabled, offer only an approved rendition at the chosen resolution. The setting governs the download control. It cannot prevent a viewer from taking a screenshot. |
| Feedback | Keep comments and favourites tied to the item and rendition the guest saw. Retain feedback privately when that item is withdrawn. Review before carrying a conversation onto a replacement rendition. |

## Access and later contributions

Check the active invitation, album, live edition and permitted operation on every request, including thumbnails, video segments, downloads and comments. Keep media storage private. Reject out-of-scope requests, limit repeated code attempts and keep invitation codes out of logs. Revocation must block further requests using existing guest sessions. Explain that bytes already delivered to a guest cannot be recalled.

Keep guest feedback separate from permission to submit media. V1 grants no guest upload capability. A future contribution feature should require a distinct invitation permission and a private review area. The photographer must decide what enters the catalog and what gets published. The preservation rule applies from the moment Folium accepts contributed media.

Implementation references include the OWASP [authorisation guidance](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html) and [session management guidance](https://cheatsheetseries.owasp.org/cheatsheets/Session_Management_Cheat_Sheet.html).

## Acceptance checks

Use synthetic media, a test guest service and a recording storage adapter. Require zero destructive media operations.

1. Publish a mixed photo and video album. Disconnect the Mac. Test valid, missing, expired, revoked and wrong-album codes across the viewer, direct media requests and social actions.
2. Reproduce the 36-photo example at maximum assistance. Interrupt the update and retry. Guests see only a complete approved edition. No new Smart Album match, edit or map pin appears through an unreviewed change.
3. Enable favourites and disable comments on one album, then reverse those permissions on another. Verify server enforcement and unchanged personal ratings. Check that guest uploads are unavailable in both.
4. Inspect guest files and page data for hidden coordinates, source paths and private tags. Verify that downloads respect the approved resolution.
5. Revoke one of two invitations during playback. Block its next request while the other remains valid. Unpublish the album. Verify that all copies, versions, renditions and publication history remain intact.

# ADR 005 · Discovery, Smart Albums and local intelligence

**Accepted 24 December 2026** · Folium desktop  
**Builds on** · ADR 002, identity and matching · ADR 003, versions · ADR 004, offline editing

## Decision

A photographer should be able to find a picture by describing what they remember, even if they never organised it. Offer three ways to collect photographs and videos. Analyse the library locally by default. Let people inspect, correct and reverse automated suggestions.

| Collection | How it works | Who controls membership |
| --- | --- | --- |
| Album | A curated selection, with the option to pin a particular version. | The photographer chooses each capture. |
| Smart Album | A saved rule that keeps finding matches as the catalog evolves. | The photographer sets the rule and can always include or exclude individual captures. |
| Discovery | A suggested collection in Explore, such as a favourite beach across several years. | Folium proposes a theme. The photographer can inspect it, dismiss it or save it as a Smart Album in one action. |

Keep suggestions in Explore until the photographer chooses to save them. Saving a Discovery preserves its editable criteria. A user who wants a fixed selection can put the current results in a regular album.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

Follow `AGENTS.md` for every operation. Removing a capture from a collection changes membership only. Analysis, captions, ratings, identity labels and corrections live in the catalog. A quality score cannot reject, hide or dispose of media. Similarity never proves file identity or archive coverage.

## How finding a photo should feel

Someone searches for *the dog on the beach with the ridiculously dramatic sky*. Folium can rank candidate photographs and videos by visual relevance without needing a date, camera or manually entered tags. Show why a result appeared. Recognising a dog and recognising a particular pet are separate claims.

The photographer narrows the results to the coast near Seabrook, chooses the family dog and saves **Seabrook through the years**. A future match joins the private album automatically. If an unusual crop defeats recognition, **Always include** preserves that one photograph. **Always exclude** keeps an unwanted match out of this album alone. Both actions can be undone.

## Search and rule design

Support nested **all**, **any** and **none** groups, including the following criteria.

- People, individual pets, objects, scenes, colours, lighting, composition and free-text visual descriptions.
- Places, map regions, distance from a point, trips, dates, recurring dates, seasons and time of day.
- Cameras, lenses, focal lengths and exposure settings.
- Ratings, flags, keywords, edit status, sources, archive verification and offline availability.

Keep the specific meaning of each filter visible. A photograph taken in Vancouver matches a place filter. A photograph in OneDrive matches a source filter. A capture with a verified JPEG and a pending RAW still has an archive gap.

## Local intelligence

| Capability | Expected behaviour |
| --- | --- |
| People and pets | Suggest groups, allow names and corrections, and support reversible merges and splits. Leave uncertain identities unconfirmed. |
| Objects, scenes and semantic search | Find visual concepts and descriptions. Keep suggestions distinguishable from photographer-entered facts. |
| Events and trips | Use time and place evidence to suggest related captures. Explain the grouping and allow corrections. |
| Quality, similarity and best shots | Suggest standouts within a series. Keep every frame independently accessible. Respect the photographer’s choice. |
| Captions and keywords | Suggest text for review. Preserve existing captions, keywords and their sources. |

These are product capabilities. Model selection, performance, accuracy and release sequencing still need validation. Test individual pet recognition separately from general animal detection.

## Recommended implementation for the handoff

1. **Make the catalog useful immediately.** Index available metadata first. Run visual analysis incrementally and resume it across launches. Let the user pause it. Keep existing search results available offline and identify items awaiting analysis.
2. **Keep evidence and decisions separate.** Record the relevant asset or video segment, model revision and supporting evidence. Preserve user corrections across rescans and model updates. Never silently replace a confirmed name, caption, rating or preference.
3. **Evaluate at capture level.** Return one grid item for a confirmed RAW and JPEG pair. Let the inspector show the matching file, version or video segment. When several conditions must match the same file, evaluate them on that file together.
4. **Handle uncertainty explicitly.** Distinguish a match, a known non-match and an unknown result. Negating an unknown leaves it unknown. A video awaiting analysis cannot qualify for “no people” solely because nobody has been detected yet. Show pending coverage separately.
5. **Separate ranking from membership.** Store the query and its editable matching criteria. Ranking orders the results. A new highly ranked picture must never evict an existing match solely because the visible page is full. Keep manual overrides per capture and per album.
6. **Respect privacy.** Keep analysis inputs, face and pet representations, search indexes and unapproved annotations on the Mac. No silent fallback to remote inference. Publish only reviewed renditions and approved metadata to guests with a valid album-specific invite. A changing Smart Album never expands guest access automatically.

## Acceptance checks

Use synthetic fixtures and a recording storage adapter before connecting real media. Require zero destructive requests.

- Save a Discovery as a Smart Album, inspect its rule, add a qualifying capture and verify that it appears once. Keep a guest’s previously approved selection unchanged.
- Manually include one non-match and exclude one match. Edit the rule, restart, reanalyse and undo each override. Confirm the expected membership at each step.
- Correct a mistaken pet identity, then replay the original model result. Preserve the correction. Keep a dismissed suggestion from immediately resurfacing on the same evidence.
- Run a negative people filter against an analysed photo and an unanalysed video. Report the video as pending. Disconnect the drive and confirm that existing local results remain searchable.
- Exercise a RAW and JPEG pair where only the JPEG is on the archive. A search for unarchived RAW files still returns the capture. No analysis result changes verification status.

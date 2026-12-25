# ADR 007 · Adjustable assistance and shoot review

**24 December 2026** · Folium desktop  
**Agreed direction** · Prepare optional, explainable shoot recommendations. Let the photographer tune both technical and creative help and extend that choice across Folium. The five levels, default and per-feature controls below are proposed interaction details for v1.

## Decision

Put one **Assistance** slider in Settings. Give each feature **Use Folium setting** plus the same five positions. Show the effective level next to the feature so the photographer can change it where the suggestions appear. Start at **Balanced**. A photographer could set Discoveries to All in, leave Review at Light and switch off suggested captions.

The slider controls how much optional work Folium undertakes. Keep consent, resource limits and notification preferences separate. Every feature must describe its actual behaviour at each stop, including which extra work will run locally. Use named steps with keyboard and accessibility support. A percentage would imply precision the model cannot provide.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

Apply `AGENTS.md` and ADR 006 at every setting. Inserting a card always requires an explicit decision before import. Archiving, content verification, integrity warnings and recovery continue for approved work at every level. No level can authorise a new source, modify originals, silently select or reject a photograph, change a rating, commit an edit, publish media or invite a guest.

## What changes in Review

| Setting | Work Folium volunteers to do | Example for the same beach photograph |
| --- | --- | --- |
| Off | Leave review entirely to the photographer. No automatic ranking. | Show the image and its metadata. |
| Light | Compare technical qualities such as focus, highlight detail and motion. Keep aesthetic opinions out. | “The bright clouds still have detail.” |
| Balanced | Add a restrained creative shortlist with a reason for each suggestion. | “The driftwood draws your eye towards the sea stacks.” |
| Keen | Compare alternatives and explain trade-offs, including intentional blur and mood. | “The next frame has a clearer sunburst. This one gives a stronger sense of place.” |
| All in | Propose a varied sequence, explain its pacing and offer a wildcard when useful. | “Open with the wide beach, move in for the sunburst and finish with the empty shoreline.” |

Higher levels can yield a shorter, better differentiated selection. Preserve uncertainty and evidence thresholds. Automate the comparison work, leaving the photographer in charge of taste. A little personality belongs in the setting descriptions. Keep actual feedback specific and kind.

## Applying the setting elsewhere

| Feature | Off | Light | Balanced | Keen | All in |
| --- | --- | --- | --- | --- | --- |
| Discoveries | Browse manually | Clear trips | Trips and recurring places | Cross-year themes | Curated stories with alternatives |
| Captions and tags | Manual entry | Simple subject tags | Tags and a short caption | Compare alternate descriptions | Draft consistent captions across the shoot |
| Editing | Manual tools | Technical hints | Suggested starting look | Compare several looks | Draft a coordinated look for a series |
| Offline preparation | Explicit requests | Current working set | Add favourites and recent imports | Prepare likely next shots | Prepare related shoots within budget |

Local operation remains the default. Respect separate permissions, analysis preferences, available disk space and the offline budget. Explicitly requested operations, pinned albums, existing user-authored Smart Albums and archive duties are independent of optional help. Turning a feature off stops unsolicited work for that feature. Never undo user decisions or silently cancel a requested job. Suppress recommendations when their required analysis is unavailable.

## Review experience

- **All photographs** contains every capture in the shoot, including rejected frames and items awaiting analysis. Open here by default. Keep RAW and JPEG companions together where confirmed.
- **Suggested selects** is Folium’s private, reversible shortlist. Show which judgments are technical and which reflect taste. Reveal related frames and why a suggestion was made. If evidence is insufficient, say so. Never masquerade as a full-resolution focus check using a thumbnail.
- **Your selects** contains only the photographer’s explicit picks. They persist when settings or scoring models change. Picking, unpicking, dismissing a suggestion and reversibly rejecting a frame are distinct actions.
- Provide keyboard navigation, a pick toggle, undo, burst expansion and side-by-side comparison with synchronised zoom. Give the photographer quick access to the original sequence. A high score never grants permission to share.

## Future direction · Learning photographic taste

Over time, Folium could learn two different preferences. Which frame would the photographer choose? How would they develop it? Picking a photograph of a misty beach says little about whether the photographer prefers warm colour or monochrome. Learn editing preferences from edits the photographer deliberately keeps, adjusts or reuses.

**Proposed interaction after v1.** Offer a private set of editable recipes based on recurring choices. Explain the evidence in plain language and let the photographer inspect the settings and examples, rename a recipe, refine it or pause learning. Keep learning local and optional. An ignored suggestion is weak evidence. Never train a preference on Folium’s own unaccepted drafts.

For example, a coastal shoot might open with the X-T5 camera JPEG beside two interpretations of the RAF, *Pacific Mist* and *Silver Tide*. A photographer who opts in could choose **Suggest recipes**, **Prepare one look** or **Prepare several looks** independently of the global assistance level.

- Prepare each look as a separate, private draft from the same chosen input and baseline. Show the camera JPEG as a reference when available. Copying a recipe onto an existing edit or combining several looks requires an explicit choice.
- Keep reusable colour and tone decisions separate from per-frame exposure corrections, crops and masks. Show what the recipe would change and which adjustments depend on the individual image.
- Keep the working version, preferred version, named edits, personal selects and published renditions unchanged. Saving a draft and promoting it are separate decisions. Recipe updates never rewrite a saved version.

**Future acceptance check.** Prepare two looks, refine and save one, then change the learned recipe and pause learning. Confirm that the other draft, the saved edit, the preferred version, the original bytes and the guest gallery are unchanged. A high assistance level alone must never enable taste learning or automatic application of learned recipes.

## Engine contract

Resolve each feature’s explicit override first, then the global preference. Resetting an override restores inheritance. Show persistent overrides beside the global control, including a way to reset them. Mark a higher level’s additional work before activation. Keep task depth independent of permissions, ranking confidence and the number of notifications.

Record the chosen level and settings revision with each optional analysis job. Recheck the effective policy before starting and before showing results. When a level falls, stop unnecessary work at a safe checkpoint and ignore stale suggestions. Increasing it may reuse compatible analysis. Keep accepted captions, named versions, manual picks and dismissals intact.

## Acceptance checks

1. Move from Off through All in on the same shoot. Light never gives creative advice. All in can suggest an order, but it cannot mark a pick. Verify every frame is still reachable.
2. Set Review to Light and Discoveries to All in. Change the global level, confirm that explicit choices hold and restore inheritance for Review. Verify the setting after restart.
3. Lower the level during a running comparison. Deliver a stale result and ensure it does not appear. Toggle settings with an approved archive transfer in progress. Verification continues.
4. At maximum assistance, insert a recognised card and dismiss the prompt. Expect zero reads of card media or new imports. Confirm an explicit selection on a subsequent attempt. Only that batch may enter the pipeline.
5. Pick a technically imperfect frame, dismiss a higher-ranked one and rerun the suggestions. The photographer’s choice survives. Guest access remains unchanged. Run the full matrix on synthetic fixtures with zero destructive requests.

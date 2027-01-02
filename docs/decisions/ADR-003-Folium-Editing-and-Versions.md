# ADR 003 · Enthusiast editing and non-destructive versions

**Accepted 24 December 2026** · Folium desktop  
**Builds on** · ADR 001, desktop architecture · ADR 002, identity and matching

## Release decision

**Folium v1 includes enthusiast-level editing.** Basic adjustments are an intermediate engineering milestone. The release must let a photographer develop a RAW file, make selective adjustments, compare interpretations, and export a finished photograph inside Folium. External editors are available alongside that workflow from v1.

Professional tools follow in later releases. Preserve the ability to add them without rebuilding the catalog or changing what existing edits mean.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

Follow `AGENTS.md` on every path. Store edit instructions, masks, history and preferences in the catalog. Never write them into source files or existing sidecars. Only the archive writer may create files on the designated drive.

## What ships in v1

| Area | What a photographer can do |
| --- | --- |
| RAW development | Develop an original, including a Fujifilm X-T5 RAF, and compare it with its camera JPEG. Clearly identify the active input. |
| Geometry and tone | Crop, rotate, straighten, adjust exposure, contrast, highlights, shadows, whites and blacks, and use tone curves. |
| Colour | Set white balance and tint, adjust individual colour ranges, and grade shadows, midtones and highlights. |
| Optics and detail | Apply lens corrections, sharpen and reduce noise. Inspect the result at 100% when full-resolution input is available. |
| Selective adjustments | Create, refine, disable and revisit masks. Change local adjustments independently of global settings. |
| Presets and Fuji recipes | Save and reuse adjustment recipes. Show recorded film simulation information when available. Preserve the camera JPEG as the reference for the in-camera look. |
| Finish and compare | Compare before and after, create named versions, choose a preferred version, export a specific interpretation, and bring an external edit back into the same capture. |

A Folium preset is an editable set of instructions. Distinguish recorded camera settings, the camera’s actual JPEG and Folium’s own rendering. Exact reproduction of proprietary film simulations remains unproven. Missing settings stay unknown.

## Which image appears

The **originals** are immutable assets. A **working version** autosaves adjustments. A **named version** preserves a chosen state for later comparison or further work. Editing a saved state starts a working version based on it. Keep the saved state intact.

| Context | Default |
| --- | --- |
| Catalog and Explore | Use the preferred version. Until one is chosen, show the camera JPEG for a confirmed pair, otherwise the available original’s preview. |
| Edit | Resume the working version for the selected interpretation. For a new development from a capture, start with the RAW when available. Honour an explicitly selected JPEG or named version. |
| Private album | Follow the capture preference unless this album pins a particular version. |
| Shared album | Show only the approved rendition. A preference change, new edit or smart-album match never changes what guests see automatically. |
| Export | Render the selected version at the chosen settings. Never silently substitute a lower-resolution preview or a different input. |

Autosave never promotes an experiment to preferred. Choosing a preferred version from a work in progress pins that state. Later adjustments remain private until deliberately selected.

## Recommended implementation for the handoff

- **Rendering.** The Rust engine owns version identities, source references, parameters and history. The macOS renderer processes the requested inputs. Keep operations and their parameters versioned. Preserve unknown operations and report incompatibility instead of silently producing a different edit.
- **Masks.** Start with brush, linear gradient and radial gradient masks. Keep the mask definition independent of the adjustments it controls. Store geometry relative to the image, so a mask drawn on a preview can be mapped to the full-resolution input. Later subject selection can supply a mask to the same controls.
- **Multiple inputs.** A v1 edit generally uses one asset. Allow a derived work to reference several source captures and exact input versions, with an explicit role for each. An HDR merge or panorama can then have its own identity while each input remains independently browsable. A stack alone never implies a merge.
- **External editors** (dropped by Dave on 2 January 2027: "No, leave it out"). Give the editor a separate rendered input with read-only access and require a new output. Never hand it a writable source path. Import the returned file as a distinct asset when its bytes differ and record the originating version. Where safe round trips cannot be enforced, support separate export and import.
- **Future scope.** AI subject masks, advanced healing, object removal, HDR merging, panorama stitching and tethered capture are candidates after v1. Defer their implementation. Tethered capture belongs with acquisition and preservation.

## Release checks

1. Open a confirmed X-T5 RAF and JPEG pair. Verify that the grid starts with the camera look and a fresh RAW edit uses the RAF. Compare them without altering either file.
2. Develop the RAW using curves, grading, lens corrections, sharpening, noise reduction and a local mask. Save two interpretations. Reopen the app, revise one mask and confirm that the other interpretation remains unchanged.
3. Prefer the monochrome version, pin colour in a private album and approve one rendition for guests. Change the preference and continue editing. Only views that follow the preference change.
4. Export a selected version, then reimport an independently edited file. Preserve provenance and every existing file. Exercise filename collisions and an interrupted export. Require zero destructive requests.
5. Test a missing original. Keep the capture and saved work discoverable. Explain which operations need the original. Never claim that a preview is a verified archive copy.

Start with synthetic fixtures and a recording storage adapter. Validate the safe write paths before connecting real media. Include representative X-T5 files in subsequent development and export checks.

## Open product decision

How much editing should be available when the original is offline? Browsing cached previews is already part of v1. The policy for higher-quality editing previews, disk budget and deferred full-resolution work remains open.

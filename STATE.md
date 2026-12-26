# Folium · development state

**Engine through M4, interface rebuilt after the mockup** · 25 December 2026

Keep the full preservation rule in AGENTS.md loaded throughout every session.

- **Done.** M0, the engineering environment and guard. M1, one safe import on a
  synthetic card: engine, catalog, headless driver and a minimal SwiftUI app.
  M2: an offline library window with grid, date strip, search and inspector, on top
  of browsing, coverage, drive inventory and recovery points.
  M3, synthetic half: Apple Photos, Google Photos and OneDrive feed the same queue as
  a card, and a Sources screen shows what each left out.
  M4, without map or models: albums, Smart Albums with nested rules, Explore, and the
  reasons why a photo belongs. Summaries in `docs/reviews/`.
  An exact RAW and JPEG match counts as one photo (ADR 013, item 1).
- **The interface**, on `claude/match-mockup` (draft PR 7). `docs/acceptance/`
  holds its finish line: positions, colours and behaviours, judged by `tools/look.py` in
  the running app. `docs/acceptance/README.md` lists every line of PRODUCT.md as checked,
  built or missing. **The Catalog matches**: all 95 checks passed in one run on Dave's Mac
  (MacBook Air M5, macOS) and it was compared with the mockup side by side. **Explore
  matches too**, written and checked on the Mac page by page: 115 checks and 78 tests in
  one run. On this day works. **Archive status and album details** are dialogs like the
  mockup's. **The rule editor and Import** follow its dialogs, because it shows neither.
  With the large previews, 83 tests and 167 of 176 checks pass on the Mac and none fails.
  The other 9 need an unlocked screen. **GitHub's Mac passes all 177 checks in one run**
  (commit 0e48744), after it found that Folium stopped when a search took away the photos
  under the pointer on the timeline. Places, People & pets, Events & trips, Colours and Recently
  rediscovered are not built and say why, like Edit and Shared. The engine gained ratings, flags, keywords, the Lightbox and pinned views
  (ADR 016).
- **Repairs of the window**, on `claude/review-fixes` (PR 9). A second Claude used the
  finished window and found faults that 177 passing checks had missed. `docs/reviews/Window.md`
  lists each with the check that holds it now. Rating keeps its place, an only copy is never
  shown as safe, every card gets its question, search finds cameras, lenses, dates and kinds,
  photos can be dragged into albums, and the headings of the list sort. A third Claude then
  found ten faults of haste and size, such as a rating that lands on a photo of the last
<<<<<<< HEAD
  place. They are repaired, and 112 Swift tests pass. GitHub's Mac ran all 226 checks
  (commit 1851704): 223 passed, with every check of these ten among them. Three failed because
  of how the check itself dragged a photo or opened its menu. That is repaired, and the run
  on the pull request shows the result. **NOT VERIFIED**: that a real right click opens the
=======
  place. They are repaired, and 112 Swift tests pass. GitHub's Mac ran all 226
  checks (commit d18ff89) and all pass. **NOT VERIFIED**: that a real right click opens the
>>>>>>> claude/sorting-tools
  menu of a photo. The checks use Control and a click.
- **Tools for sorting**, on `claude/sorting-tools`, stacked on `claude/review-fixes`. Dave put
  them before new screens. A reject mark that hides nothing and touches no file, going on after
  a rating, a hundred steps back with an Undo button, Compare that picks winners, and zoom to
<<<<<<< HEAD
  the pixels of the original (ADR 017). GitHub's Mac has passed its 18 window
  checks. Two separate Claudes then reviewed the code and the choices. Their findings that could mark
  the wrong photo, lose a mark or claim too much are repaired, and 133 Swift tests pass on Linux.
  **UI NOT VERIFIED** for these repairs until the run on GitHub's Mac. ADR 017 lists the rest.
=======
  the pixels of the original (ADR 017). GitHub's Mac has passed its window checks
  in parts. Two separate Claudes then reviewed the code and the choices. Their findings that could mark
  the wrong photo, lose a mark or claim too much are repaired, and 138 Swift tests pass on Linux.
  One look at the repairs found 11 smaller faults, which are repaired and, as agreed, not reviewed again.
  **UI NOT VERIFIED** for these repairs until the full run on the pull request. ADR 017 lists the rest.
>>>>>>> claude/sorting-tools
- **Reviewed.** An independent review of M0 to M3 found 18 defects. All are fixed, each
  with a regression test except the scroll position. None could remove a file. M0's
  guard became stricter: `guard/trusted.py`, `guard/isolation.py`, `guard/verify.py`.
- **Evidence.** `evidence/M0` and `evidence/M1`. The contract passes 8 of 8 cases,
  and 21 scenarios pass. `evidence/M2` has speed at one million photos,
  `evidence/M3` maps ADR 006's first tests to scenarios, and `evidence/M4` maps
  ADR 005's checks and lists 34 planted faults.
- **Skipped.** Input by a person: clicks, keys, right clicks, scrolling and VoiceOver on a real Mac. The
  checks create their events inside the app, which cannot show that macOS delivers them.
- **Owner decisions.** Dave adopted the rules for finished work in ADR 011 on 25 December 2026. Dave allowed pushing branches. Merging and deploying are not
  allowed. Exact RAW and JPEG pairs join without asking. The app must match the
  mockups. `design/` stays out of Git while the repository is public.
- **Waiting for Dave.** Review of M0, including one macOS sandbox rule corrected
  after its first version. ADR 012 items 1 and 2: where interrupted files live, and
  the folder layout.
  ADR 014 and ADR 015 list defaults for sources and albums, none of them blocking.
- **Remaining risk.** Large Smart Albums take about two seconds to open at one million
  photos, against a target of 200 ms (ADR 015). The Import menu may not refresh when a
  card arrives. The guard is enforced only by convention until a protected branch
  requires it. No adapter for real media exists, and none is authorised.
  Large previews stop at 20 GB, about 25,000 photos. Photos beyond that show the small
  picture and say so. In the rule editor a time of year inside five groups is
  about 18 points too wide.
- **Faults against our own rules**, found on 26 December 2026 by an inventory of choices nobody
  asked for, and confirmed in the code. They come after the sorting tools and before any real
  drive or account. Archive and stored data, so the full review of ADR 011: a challenge to the
  design first, then two reviewers.
  1. Folium trusts its last scan of the drive. `has_verified_copy` asks the catalog alone, so a
     file that was moved or removed since still counts as archived, and a drive that was never
     scanned gets second copies. AGENTS.md asks to reconcile with the current contents, ADR 002
     for an inventory before a backfill.
  2. A verified copy that disappears is marked missing and never queued again, although a source
     still has it. AGENTS.md asks to queue missing files automatically.
  3. A photo is not in the catalog until its bytes are read for the copy, so nothing can be seen
     or sorted while the drive is away. ADR 006 asks for a browsable catalog as soon as metadata
     arrives.
- **Waits for Dave's answer, do not build.** What counts as a second place, which date chooses
  the folder on the drive, and what happens to files of unknown types.
- **Next.** The run of the sorting tools on GitHub's Mac. Then the design against the three
  faults above, and the other refinements that Dave chose: card items as pictures by day, and quieter Share and Edit
  buttons. A first real source for M3 still needs Dave's choice.

Open validation items from the handoff still stand: RAW fidelity on macOS, source
permissions and fidelity, individual pet recognition, OneDrive app-folder backup,
and measured performance. The library count remains unknown.

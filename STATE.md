# Folium · development state

**After M3's synthetic half** · 25 December 2026

Keep the full preservation rule in AGENTS.md loaded throughout every session.

- **Done.** M0, the engineering environment and guard. M1, one safe import on a
  synthetic card: engine, catalog, headless driver and a minimal SwiftUI app.
  M2: an offline library window with grid, date strip, search and inspector, on top
  of browsing, coverage, drive inventory and recovery points.
  M3, synthetic half: Apple Photos, Google Photos and OneDrive feed the same queue as
  a card, and a Sources screen shows what each left out. Summaries in `docs/reviews/`.
- **Evidence.** `evidence/M0` and `evidence/M1`. The contract passes 8 of 8 cases,
  and 21 scenarios pass. `evidence/M2` has speed at one million photos,
  and `evidence/M3` maps ADR 006's first tests to scenarios.
- **Skipped.** Real clicks, key presses, scrolling and VoiceOver, because the Mac was
  locked. GitHub's Mac draws the screens.
- **Owner decisions.** Dave allowed pushing branches. Merging and deploying are not
  allowed. `design/` stays out of Git while the repository is public.
- **Waiting for Dave.** Review of M0, including one macOS sandbox rule corrected
  after its first version. ADR 012 items 1 and 2: where interrupted files live, and
  the folder layout. ADR 013 item 1: automatic RAW and JPEG pairs.
  ADR 014 lists defaults for connected sources, none of them blocking.
- **Remaining risk.** The Import menu may not refresh when a card arrives. The guard
  is enforced only by convention until a protected branch requires it. No adapter
  for real media exists, and none is authorised.
- **Next.** Dave chooses a first real source for M3 and permits it. OneDrive with a test
  account and made-up photos is the smallest step.

Open validation items from the handoff still stand: RAW fidelity on macOS, source
permissions and fidelity, individual pet recognition, OneDrive app-folder backup,
and measured performance. The library count remains unknown.

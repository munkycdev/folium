# Folium · development state

**After M1** · 25 December 2026

Keep the full preservation rule in AGENTS.md loaded throughout every session.

- **Done.** M0, the engineering environment and guard. M1, one safe import on a
  synthetic card: engine, catalog, headless driver and a minimal SwiftUI app.
  Summaries in `docs/reviews/`.
- **Evidence.** `evidence/M0` and `evidence/M1`. The contract passes 8 of 8 cases,
  and 21 scenarios pass.
- **Skipped.** Real screenshots, real key presses and VoiceOver, because the Mac was
  locked.
- **Owner decisions.** Dave allowed pushing branches. Merging and deploying are not
  allowed. `design/` stays out of Git while the repository is public.
- **Waiting for Dave.** Review of M0, including one macOS sandbox rule corrected
  after its first version. ADR 012 items 1 and 2: where interrupted files live, and
  the folder layout.
- **Remaining risk.** The Import menu may not refresh when a card arrives. The guard
  is enforced only by convention until a protected branch requires it. No adapter
  for real media exists, and none is authorised.
- **Next.** M2: browse the catalog with the drive disconnected. Its headless part is
  on `claude/m2-browse`.

Open validation items from the handoff still stand: RAW fidelity on macOS, source
permissions and fidelity, individual pet recognition, OneDrive app-folder backup,
and measured performance. The library count remains unknown.

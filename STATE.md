# Folium · development state

**After M0** · 24 December 2026

Keep the full preservation rule in AGENTS.md loaded throughout every session.

- **Done.** M0: Rust workspace, trusted recording host, isolation, static limits and
  a trusted-revision runner. Summary in `docs/reviews/M0.md`.
- **Evidence.** 28 of 28 bad controls rejected on Linux and on Dave's Mac.
- **Skipped.** Nothing in M0. There is no product adapter yet, so product checks are
  pending.
- **Owner decisions.** Dave allowed pushing branches. Merging and deploying are not
  allowed. `design/` stays out of Git while the repository is public.
- **Remaining risk.** The guard is enforced only by convention until a protected
  branch requires it. No real photos, drives or accounts are authorised.
- **Next.** M1: the confirmed import scenario through a headless engine.

Open validation items from the handoff still stand: RAW fidelity on macOS, source
permissions and fidelity, individual pet recognition, OneDrive app-folder backup,
and measured performance. The library count remains unknown.

# Folium · Claude handoff 0.1

A Mac photo catalog for finding, preserving, editing and selectively sharing a collection larger than the computer it runs on.

**NEVER delete photos.** Read [AGENTS.md](AGENTS.md) before starting. It includes the complete preservation rule, the owner-only double-confirmation process and the card import decision. All development here starts with synthetic media.

M0, M1 and M2 are built, and the parts of M3 and M4 that work without real accounts, map keys or models. All of it uses synthetic media only. See the [milestone reviews](docs/reviews) and [project state](STATE.md). Adapters for real cards and drives, provider integrations and a hosted gallery still need implementation.

## Start here

Extract this folder into an empty workspace. Open the folder containing this README and CLAUDE.md in Claude Code. No provider account, map key or media drive is required. Run the in-memory verifier with Python 3.10 or later.

```sh
python3 -B checks/import_contract.py
```

Expect eight valid cases and fourteen rejected mutations. A passing self-test means the reference observer detected the simulated errors. See [how to supply candidate traces](checks/README.md).

### Suggested first prompt

> Read AGENTS.md, CLAUDE.md and STATE.md. Work on M0, then M1 in docs/ROADMAP.md. Use only synthetic media and recording adapters. Establish an independent safety check, demonstrate it rejects a forbidden operation and implement the first confirmed card import through a headless Rust engine and a minimal SwiftUI client. Preserve every original and every copy. Do not change protected expectations. Exercise cancellation, duplicate scans and interrupted transfers. Report evidence and update STATE.md. If a macOS-specific step is blocked, finish the independent headless work and identify what remains untested. Keep subsequent milestones out of scope for this assignment.

### Run every check

```sh
python3 -B tools/dev.py
```

On a Mac, `python3 -B tools/app.py --run` also tests and opens the app. It uses a
synthetic card and drive.

`python3 -B tools/app.py --install` makes the app that opens with a double click and puts it into `~/Applications`.
It reads one folder that you pick, and macOS lets it do nothing else there (ADR 028). Dave allowed it to read real photos on 28 December 2026.

This needs Rust through `rustup`, and Python 3.9 or later. See [the guard](guard/README.md).

## Navigate

- [The site](web), folium.munkyc.dev, is separate from the app.
- [Milestone reviews](docs/reviews) summarise what was built and what is unproven.

- [Product and UX](docs/PRODUCT.md) covers the four modules, custom map and capture timeline.
- [Implementation roadmap](docs/ROADMAP.md) lays out outcomes and acceptance gates from M0 through release.
- [Engineering checks](docs/ENGINEERING.md) describes enforcement and independent review.
- [Project state](STATE.md) gives the next session a starting point.
- [Desktop mockup](design/Folium-Modules.html) starts offline. Select Catalog to drag the date strip. [Review study](design/Folium-Assistance.html) demonstrates assistance and card confirmation. Use a browser to open the extracted files.
- [Timeline preview](design/Catalog-timeline.png) and [live custom map preview](design/Explore-places.png) show the two new interactions. The sample photographs are credited in the references. They are for private design review. Supply appropriately licensed product assets before distribution.

## Decision register

- [ADR 001 · One Mac, one catalog, an embedded Rust engine](docs/decisions/ADR-001-Folium-Desktop-Architecture.md)
- [ADR 002 · How Folium recognises a photograph](docs/decisions/ADR-002-Folium-Identity-and-Matching.md)
- [ADR 003 · Enthusiast editing and non-destructive versions](docs/decisions/ADR-003-Folium-Editing-and-Versions.md)
- [ADR 004 · Offline editing and local storage](docs/decisions/ADR-004-Folium-Offline-Editing-and-Storage.md)
- [ADR 005 · Discovery, Smart Albums and local intelligence](docs/decisions/ADR-005-Folium-Discovery-and-Smart-Albums.md)
- [ADR 006 · Confirmed card imports and automatic archiving](docs/decisions/ADR-006-Folium-Ingestion-and-Archiving.md)
- [ADR 007 · Adjustable assistance and shoot review](docs/decisions/ADR-007-Folium-Assistance-and-Review.md)
- [ADR 008 · Shared albums and guest participation](docs/decisions/ADR-008-Folium-Shared-Albums.md)
- [ADR 009 · Catalog resilience and recovery](docs/decisions/ADR-009-Folium-Catalog-Recovery.md)
- [ADR 010 · Performance and scale](docs/decisions/ADR-010-Folium-Performance-and-Scale.md)
- [ADR 011 · Agent autonomy within functional guardrails](docs/decisions/ADR-011-Folium-Agent-Engineering.md)
- [ADR 012 · Import engine defaults](docs/decisions/ADR-012-Folium-Import-Engine-Defaults.md)
- [ADR 013 · Catalog browsing defaults](docs/decisions/ADR-013-Folium-Catalog-Browsing-Defaults.md)
- [ADR 014 · Connected source defaults](docs/decisions/ADR-014-Folium-Connected-Source-Defaults.md)
- [ADR 015 · Album, rule and discovery defaults](docs/decisions/ADR-015-Folium-Discovery-Defaults.md)
- [ADR 016 · Window, marks and filter defaults](docs/decisions/ADR-016-Folium-Window-Defaults.md)
- [ADR 017 · Tools for sorting a shoot](docs/decisions/ADR-017-Folium-Sorting-Tools.md)
- [ADR 018 · What Folium may believe about the drive, and when a photo appears](docs/decisions/ADR-018-Folium-Trusting-the-Drive.md)
- [ADR 019 · Which files are photos, videos and companions](docs/decisions/ADR-019-Folium-Types-of-Files.md)
- [ADR 020 · Two moves on the archive drive](docs/decisions/ADR-020-Folium-Moves-On-The-Archive.md)
- [ADR 021 · Edit builds on Greycard](docs/decisions/ADR-021-Folium-Edit-on-Greycard.md)
- [ADR 022 · Photos that were deleted at their source](docs/decisions/ADR-022-Folium-Deleted-At-Their-Source.md)
- [ADR 023 · The first edit](docs/decisions/ADR-023-Folium-First-Edit.md)
- [ADR 024 · A first look at real photos](docs/decisions/ADR-024-Folium-First-Look-At-Real-Photos.md)
- [ADR 025 · Places and the map](docs/decisions/ADR-025-Folium-Places-And-The-Map.md)
- [ADR 027 · Playing videos and Live Photos](docs/decisions/ADR-027-Folium-Playing-Videos.md)
- [ADR 028 · The app that reads Dave's photos](docs/decisions/ADR-028-Folium-The-App.md)
- [ADR 029 · The site, and the way to shared albums](docs/decisions/ADR-029-Folium-Site-And-Shared-Albums.md)
- [ADR 031 · Sharp pictures of RAW files](docs/decisions/ADR-031-Folium-Sharp-Pictures-Of-RAW-Files.md)
- [ADR 032 · Trying Entire, Buildkite and Octopus Deploy](docs/decisions/ADR-032-Folium-Another-Home-For-The-Code.md)
- [ADR 033 · The map with relief](docs/decisions/ADR-033-Folium-The-Map-With-Relief.md)

## Data inside the app

Names of places come from [GeoNames](https://www.geonames.org), under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), chosen and packed by `tools/places.py`. Coasts, lakes and borders come from [Natural Earth](https://www.naturalearthdata.com), which is in the public domain.

## Licence

Folium is free software under the [GNU General Public License, version 3](LICENSE). Dave chose it on 26 December 2026, so that editing can build on Greycard (ADR 021). The photographs of the design previews are not covered. They have credits and terms of their own and are not in this repository.

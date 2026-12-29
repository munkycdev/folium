# Implementation roadmap

Each row is a reviewable outcome. Preserve the user-visible result and the acceptance conditions. The agent owns decomposition and implementation. Only M0 and M1 are the initial assignment. A milestone passing its own tests never implies that the full application is ready. A milestone with a window is complete when every line of PRODUCT.md that belongs to it is proven in the running app (`docs/acceptance/README.md`).

| Step | User outcome | Evidence required | Decisions |
| --- | --- | --- | --- |
| M0 · Prove the checks | A broken storage adapter fails before any real media is involved. | Rust workspace and isolated recording adapter. Show that an intentional prohibited request fails the independent checker. Declare product checks pending until a product adapter exists. | 001, 011 |
| M1 · One safe shoot | On a synthetic card, the user chooses Not now, Import new or a specific subset. A verified summary explains the result. | Run the same engine through a headless driver and a minimal SwiftUI screen via UniFFI. Demonstrate 259 created, 12 existing and 271 verified. Interrupt, restart, swap drives, reinsert, revoke, retry, repeat. Show no source writes or silent grant. | 001, 002, 006 |
| M2 · Find it offline | Browse a growing catalog on the Mac with the drive disconnected. | SQLite migrations and read-only inventory, grid and inspector, previews, date strip, video badges, playing videos and Live Photos (027), search, and archive coverage per file. Test unknown dates and partial scans. Prove snapshot restore before using real catalogs. | 002, 004, 009, 010 |
| M3 · Consolidate | Reconcile four active sources without filling the Mac. | Synthetic connectors first. Show provider paging, partial Apple and Google deliveries, missing Live Photo motion, interrupted OneDrive scans, collisions and resumed copies. Follow the real-media gate in AGENTS.md. | 002, 006, 009 |
| M4 · Rediscover | A remembered place, date or subject leads to the right photographs. | Show Explore, custom Folium map, rule editing, saved discoveries, correction persistence, reversible stacks, review levels and a private selection. Separate directly tested capabilities from model experiments. | 005, 007 |
| M5 · Develop and finish | Develop an X-T5 RAW into named interpretations and export the intended one. | Prove all enthusiast editing requirements, local masks, external round trip, offline proxy alignment, read-only originals and a deferred export pinned to a revision. | 003, 004 |
| M6 · Publish intentionally | A phone guest can view a reviewed edition while the Mac is offline. | Gallery, Story, Timeline, album-specific invite, optional favourites and comments, separate downloads, location review, revocation and interrupted updates. Run privately against a synthetic host first. Begun with the site and a sample album, steps in 029. | 008, 029 |
| M7 · Recover and release | Restore on a replacement Mac and keep the catalog responsive at scale. | Clean-profile restore from each destination, export parser, interrupted recovery, provider limitations, accessibility, energy and scale measurements. Report gaps for a release decision. | 009, 010, 011 |

## Investigate early

During M0–M2, use isolated experiments to expose platform risk. Verify Swift and Rust interchange, RAW support and preview fidelity, protected source reads, cloud permissions, MapTiler attribution and the cost of a large catalog. An unavailable provider must leave a functional local path with visible limitations. Keep test accounts and real-media checks separate from local builds.

## Later

Separate headless hosting, multi-client transport, professional editing, learned recipe drafts and guest contributions have design room. They do not block v1. Essential editing alone is an intermediate milestone. Treat source integration gaps and unvalidated model capabilities as explicit release decisions.

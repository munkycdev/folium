# ADR 001 · One Mac, one catalog, an embedded Rust engine

**Accepted 24 December 2026** · Folium desktop

Ship one macOS application. Link the Rust engine into the app and call it through UniFFI. One engine instance owns the local SQLite catalog and the durable work queue. The first release needs no daemon, listening port, second installation or catalog synchronisation.

The engine must be able to run without a window. Prove that in tests now. Decide how to host it separately when there is a second client or a need for unattended processing.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

The repository’s `AGENTS.md` governs every implementation, including any future headless host. Import it from `CLAUDE.md` with `@AGENTS.md`.

## Who owns what

| Component | Responsibility |
| --- | --- |
| SwiftUI and AppKit | Windows, navigation, selection, keyboard commands, drag and drop, and displaying progress |
| Rust engine | Asset identities, locations, metadata, search, smart albums, edit recipes, version history, archive verification and resumable jobs |
| macOS adapters | File permissions and volume identity, Apple Photos access where permitted, Core Image and Metal rendering, video playback, Vision and Core ML |
| Archive writer | The sole component permitted to create new media files on the designated drive. Verify the drive, create exclusively, stream the original and read back the result for checksum verification. |

Keep platform integrations behind interfaces the engine can use without a view or window. The engine owns the decisions. An adapter reports what it can access and requests user interaction through the client when necessary.

## How the app calls the engine

Use a small Swift interface backed by generated UniFFI bindings. Keep Rust domain logic independent of binding generation. The UI asks for pages of results, submits commands by stable ID and observes job progress. It never opens the catalog database or writes archive files directly.

For example, an archive request identifies a file version and returns a job ID. The client can query the current state after relaunch. The engine resolves source locations and the designated destination. Keep full-resolution pixel buffers in the rendering pipeline and use bounded streams for media transfers.

## First-release behaviour

- Store the catalog, work queue and size-limited derived previews on the Mac. Search and browse available previews with the drive unplugged. Clearly identify operations that need an unavailable original.
- Inventory the drive and all accessible sources, including Apple Photos. Show scan coverage separately from verified copies. Never assume the drive is complete.
- Workers run while the app runs. Quitting pauses processing. On relaunch or reconnection, reconcile persisted jobs against the verified drive. Preserve partial files and resume safely.
- Keep hosted sharing separate from catalog access. A later ASP.NET Core service on Azure receives only approved renditions and publication metadata. New smart-album matches stay private until reviewed.

## First implementation test

Run the same Rust engine from a windowless test harness and from a minimal Swift screen. Use synthetic files and a storage adapter that records every requested operation before connecting real media.

1. Index a RAW and JPEG pair plus a video. Close the app, disconnect the simulated drive and reopen it. All three files remain discoverable.
2. Interrupt an archive copy, restart and attach a different drive at the same path. Expect zero writes to the substitute.
3. Reconnect the designated drive. Reconcile the interrupted job, verify the completed copy and repeat the scan. Expect no duplicate verified copy and no destructive operation.

## If the engine moves later

Move the engine, authoritative catalog, queue and archive writer together. Replace the client’s in-process adapter with an authenticated remote adapter. Keep the database private to the engine host. Decide then how to transfer previews, authorise access to Mac-only sources and support disconnected clients. A future host may need different media adapters.

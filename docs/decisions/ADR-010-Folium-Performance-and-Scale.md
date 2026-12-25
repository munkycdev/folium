# ADR 010 · Performance and scale

**24 December 2026** · Folium desktop

Plan for approximately **4.5 TB** of existing storage across an unknown number of photos, videos and overlapping copies. Start development without a precise count. Use **one million captures** as a proposed synthetic stress test, with multiple assets and copies per capture. Measure actual counts and bytes during normal authorised inventory. Report partial source coverage separately from verified copies.

## Design for a MacBook Air

Keep startup, browsing and search independent of the network and archive. Page results, load visible previews first and stream originals with bounded memory. Make the catalog usable during initial ingestion. Checkpoint work across launches. Give interactive edits priority over optional analysis. Reduce background load under battery, thermal or memory pressure. Respect the offline storage budget in ADR 004.

## Provisional benchmarks

On a representative MacBook Air, target a usable existing catalog in under two seconds, 60 fps scrolling, indexed metadata results under 200 ms, indexed semantic results under one second, cached previews under 150 ms and interactive editing at 30–60 fps. These are engineering targets pending measurements. Record hardware, cache state and active work. Test with the archive disconnected and during an import. Report first-run indexing separately.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

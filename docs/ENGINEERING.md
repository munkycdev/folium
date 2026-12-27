# Engineering checks and handoff

## Responsibility boundaries

| Component | Owns | Constraint to test |
| --- | --- | --- |
| SwiftUI and AppKit | Window, commands, inspector and interaction state | No direct SQLite or archive writes. Invoke the typed engine interface from every action, including shortcuts. |
| Rust engine | Catalog policy, durable jobs, query and identity rules, versions | Exercise the same decisions headlessly. Return stable IDs, pages and progress through UniFFI. Never require a network service to start. |
| Source adapters | Read-only enumeration and bounded content reads | Synthetic providers must detect attempted modification, overbroad access and unapproved card reads. |
| Archive writer | Exclusive creation and verified copies on a known volume | Reject the wrong volume, traversal, name collisions, stale input and retries that would replace a file. Preserve partial writes. |
| macOS adapters | System permissions, rendering, media playback and local analysis | Keep platform-specific types outside core rules. Give rendering read-only inputs and separate outputs. |
| Backup and publishing | Separately authorised snapshot storage and reviewed editions | Never reuse source write permissions, guest credentials or a previous invitation to expand access. |

## Development loop

1. Identify the outcome, invariant, fixture, failure path and visible evidence for this change. Load the referenced decisions. Keep each increment small enough to inspect.
2. Define a failing observable check. For the window it goes into `docs/acceptance`, with positions and colours taken from the design by a script. Prove the relevant negative control fails. Implement independently and verify with recording adapters. Include interrupted operations and restarts.
3. Run focused tests, formatting, static analysis, dependency-boundary checks and relevant regression suites. For native UI changes run `tools/app.py --look`, which uses the running app. Without that run the change is `UI NOT VERIFIED` and its milestone is not complete. Record platform and missing coverage.
4. Have a trusted runner evaluate protected expectations from a separately controlled revision. A candidate's own tests are useful additional evidence. A changed safety policy, removed scenario or relaxed threshold requires owner review. No agent may initiate weakening the media-preservation rule. On GitHub the job `build` stands for all others, because the rule on `main` asks for it. Only a change of `guard/` or `checks/` may differ from the trusted revision there.
5. Have an agent that did not build the change compare the checks with PRODUCT.md and the pictures with the design. Its findings are repaired before anything is shown.
6. Record what passed and what remains in STATE.md. Human decisions focus on changed behaviour, genuine trade-offs and release risk. Merging follows CLAUDE.md. No deployment authority.

## Build the gates in M0

The only supplied executable is a Python reference verifier. Wire native workspace build, dependency constraints, isolated test adapters and independent validation in M0. Suggested Rust checks are formatting, linting with warnings treated as errors, workspace tests, and a check that the domain layer cannot import platform or storage implementations. Run Swift compilation, binding checks and UI smoke tests on macOS. Keep test jobs away from personal accounts, real storage and release secrets. Test failure of a deliberately invalid candidate without modifying protected checks.

Use structured local diagnostics with an operation ID, phase, duration, counts and error class. Keep raw paths, people, private coordinates, captions, keys, share codes, credentials and media out of routine logs. Make the support bundle inspectable before any export. Track progress per source, pending copies, verification failures, cache demand, queue stalls and blocked jobs. Avoid external telemetry by default.

## Evidence record

For each increment capture the revision, outcome, decisions invoked, exact commands, fixture version, test environment, observed effects, negative control, skipped checks and residual risks. A blocked live test remains unverified. Before enabling real integrations, demonstrate protection at the adapter, persistence and UI boundaries. Repeat after upgrades.

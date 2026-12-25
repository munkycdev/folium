# Folium · development state

**Baseline** · Handoff 0.1 · 24 December 2026

- Product planning and design references are present. Native implementation has not started.
- Eleven design decisions are included. ADR 011 is accepted in direction. Specific tools, defaults and benchmark budgets remain proposals unless explicitly agreed. The roadmap is a recommended build order.
- Initial validation covers the synthetic Python contract harness only. There is no compiled engine, Mac build, hosted service, trusted external CI gate or live provider test in this starter.
- First task is M0. Start with synthetic storage events in the Rust workspace. Produce the first independent candidate trace as described in checks/README.md. Verify a forbidden request fails, then implement the confirmed import scenario in M1.
- Open validation items include RAW fidelity on macOS, source permissions and fidelity, individual pet recognition, OneDrive app-folder backup support, and measured performance. The library count remains unknown.
- Default to original Folium code. No Greycard source or assets are included. Any future code reuse or distribution decision requires its own licence review.
- No real photos, mounted sources, connected providers or private accounts are authorised for development tests.

Keep the full preservation rule in AGENTS.md loaded throughout every session.

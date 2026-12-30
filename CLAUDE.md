@AGENTS.md

# Starting or resuming a session

Read AGENTS.md first, including the preservation rule. Then read STATE.md, the relevant step in docs/ROADMAP.md and its linked decisions. Keep the rule verbatim in every handoff and summary. When a plan conflicts with a protected condition, stop that operation and continue safe independent work.

Work from outcomes. Choose the implementation, write focused tests, run independent checks and investigate failures. Use synthetic inputs and a recording storage adapter. Do not request real provider permissions, scan mounted media, publish anything, send invitations or deploy from this starter. Pushing branches is allowed (Dave, 24 December 2026). Merging a finished pull request into `main` is allowed once its checks pass and its reviews are settled (Dave, 26 December 2026). It merges on Entire, and on GitHub only if it changes a file in `.github/workflows`: follow the steps in ADR 032, *Where changes merge* (Dave, 29 December 2026: "switch now"). A change to what the guard allows, or to the preservation rule, goes to Dave first as one plain question. Never ask Dave to read a pull request or a diff. Do not weaken the checks or modify their expected results to obtain a pass.

Start with the command in README.md. The Python examples exercise only the test equipment. A genuine pass requires the same cases against a separate product adapter. Keep production logic in Rust and native UI code. The HTML illustrates interactions only. Do not ship the mockups, photographs or credentials.

A screen or flow is finished when its checks in `docs/acceptance` were written first, were seen to fail, and pass in the running app, and when an agent that did not build it has compared it with the design. How many separate reviewers it needs depends on the risk: see ADR 011, *Who reviews what*. Log every behaviour that Dave did not specify, in the terms of a user, and bring those that shape stored data to Dave before building them. One screen at a time. If the app was not used, say `UI NOT VERIFIED` first. See ADR 011, *When it is finished*. Do not ask Dave to test, supervise or look for mistakes.

At the end of each change, update STATE.md with completed work, evidence, skipped checks, remaining risk and one next action. Keep decisions in docs/decisions. Distinguish proposed defaults from owner decisions. If the task changes a protected guarantee, present the concrete decision to Dave. Make ordinary reversible implementation choices independently.

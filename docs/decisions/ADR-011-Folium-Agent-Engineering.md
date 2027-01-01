# ADR 011 · Agent autonomy within functional guardrails

**24 December 2026** · Proposed operating model for the Claude handoff
**25 December 2026** · *When it is finished* and *What reaches Dave* added after the first trial. **Adopted by Dave** the same day, with a separate reviewing agent for each screen. [Evidence](../reviews/Working-method.md)
**25 December 2026, evening** · *Who reviews what* and *Choices that nobody asked for* added. **Agreed by Dave**: "This looks right to me"
**26 December 2026, evening** · *Which window checks run* added. **Decided by Dave**

Dave defines what the product should do, which consequences are unacceptable and what requires a human decision. Within those boundaries, an engineering agent owns the change from investigation through implementation, testing, correction and evidence. The goal is to let routine work proceed without Dave reviewing every line.

## Preservation takes precedence

**NEVER delete photos.** Preserve every copy, including duplicates, rejected shots, edits, exports, RAW files, JPEG companions, backups and cloud copies. Protect videos and Live Photo components the same way by default. This applies to the assistant, application, scripts, migrations, tests, background jobs and integrations.

Only Dave can initiate a change to this rule. If Dave explicitly asks to change it, restate the exact proposed change, affected media, locations and consequences. Ask Dave for a separate, explicit confirmation and wait. Until confirmed, the rule stands. Never initiate a relaxation, infer consent or act autonomously to delete media. Changing the rule does not authorize an operation. A request to clean up, deduplicate, synchronize or free space does not change this rule.

Keep this instruction in project handoffs and conversation summaries. If context is incomplete or a task conflicts with preservation, keep all media intact and continue only safe work.

## What the agent owns

A feature brief describes the user outcome, observable behaviours, forbidden effects, operating conditions and evidence required for completion. Link the relevant decisions and name any real constraints. Leave implementation choices open wherever possible.

The agent can decompose work, choose algorithms, refactor, add tests and diagnostics, profile performance and repair failures. It can choose a reversible default for an unspecified detail and record the choice. For visual work, provide a working preview with representative states. Ask Dave when the remaining decision changes the agreed experience, permissions or risk.

## Make the boundaries enforceable

- **Keep the rules discoverable.** Load the repository’s `AGENTS.md` from `CLAUDE.md`. Link decisions, feature briefs and executable scenarios. New sessions must be able to reconstruct the task and outstanding failures from the repository.
- **Limit capabilities.** Development and CI use synthetic libraries, recording adapters and isolated destinations without personal credentials or real media. Production source adapters expose reads. The archive writer alone may create new files on the designated drive. Exercise the same Rust decisions through the UI and headless tests.
- **Keep verification independent.** Run protected acceptance scenarios and policy checks from a trusted revision against the proposed implementation. Agents can add coverage. They cannot make a failing change pass by weakening a scenario, changing its expected result, raising a threshold, bypassing a check or granting themselves broader access.
- **Check effects.** Inspect attempted storage and network operations, compare fixture contents and test interruptions. Compilation, linting and a screenshot alone cannot establish preservation. Verify the harness by presenting a fake adapter that requests a forbidden operation and confirming that the test fails before any real operation occurs.
- **Keep feedback fast.** Run focused tests while iterating, then independent checks for the affected contracts before integration. Repeat preservation checks after dependency upgrades. Turn every escaped defect into a reproducible regression scenario.

## When it is finished

A result counts when it was seen in the running product. Passing tests of the engine say nothing about the window.

1. **Checks come first.** Before a screen or a flow is built, write down what it must do, how it must look and what clicks and keys must achieve. Take positions and colours from the design with a script, never by estimate. Run the checks and see them fail.
2. **One screen at a time.** Work on a second screen starts when the first has passed in the running app. At most one screen may be waiting for proof.
3. **Build where it runs.** Write native interface code on a machine that compiles and opens it. If none is available, work on something else.
4. **Say what is not proven.** List every line of the specification as proven, built without proof, or missing. A check that could not run is `NOT VERIFIED`, never a pass. A milestone with such a line is not complete, and its report starts with that line.
5. **Somebody else judges.** An agent that did not build the change compares the checks with the specification before the work, and the pictures of the running app with the design after it. It gets the specification and the result, not the builder's opinion. How many reviewers, and when, depends on the risk: see *Who reviews what*.
6. **Every escaped defect becomes a check.** If Dave finds a defect, the check that would have caught it comes before the repair, and the log in [Working-method.md](../reviews/Working-method.md) says why nothing caught it.

## Who reviews what

Reviews grow with the risk, because each one costs time and tokens.

| Work | What it gets |
| --- | --- |
| Everything | Automated rules for format, lint and dependencies, and a log of the behaviour that Dave did not specify |
| An ordinary feature | One review at the end by one separate agent. It reads the change only, and covers the quality of the code, unlogged choices and how the result feels to use |
| Stored data, archive, import, or anything that is hard to undo | A challenge to the design before any code. At the end two separate reviewers: one asks whether it is built well, the other whether Dave agreed to it |

- **Per feature, before it merges.** Later work copies whatever is there, so nothing waits for the end of the project.
- **One round, and one look at the repairs.** Then it stops.
- **Every finding names its consequence.** Only a fault with a real one is repaired. The others go on a list.
- **Window checks follow what a change can reach.** While building, run only the checks that the change affects. Before a merge: see *Which window checks run*.
- **What does not pay goes.** [Working-method.md](../reviews/Working-method.md) records what each review found for the next three features. If the one about code finds only matters of taste, it ends.

## Which window checks run

**Decided by Dave on 26 December 2026, 9:30 PM Pacific, and again on 28 December, 11:23 AM.** They took most of the time. The second time Dave proposed targeted checks until a whole set of features is complete, and only then all of them. This replaces the full run before a merge, also for import, the archive, stored data and the guard. The engine's own checks cover those better than a click through every page.

| Change | Before it merges |
| --- | --- |
| Anything in the app or the engine | All checks of the screens that it is about, those of other screens that use a part of it, and every other screen opened once and compared with the mockup |
| The guard, these tools, or what belongs to no screen | Every screen opened once |
| A set of features is complete | One full run, started by hand |
| Text only | No window checks |
| `main` | One full run every night. If it fails, that is repaired before anything else merges |

- **`tools/reach.py` decides, not whoever wrote the change.** On GitHub it comes from the base revision. For a file that draws a page it finds the checks by the parts that the file draws, and for the engine and the models by a list of what each file is about. Its self-test fails when another file starts to use one from the table, until somebody has looked at what that reaches. A new use in a file that is already named is not noticed before the night.
- **A failed night stops merges.** The job `night` of each pull request fails until the last full run of `main` has passed. Only a branch called `claude/repair-…` goes around it, and after its merge a full run is started by hand. A run that was cancelled or ran out of time counts as failed. Buildkite's night counts too (ADR 032).
- **The price:** a fault in a screen that seemed out of reach, or one that only a Mac shows, can be on `main` until the next run there. That is accepted while Folium does not manage the real library.
- **Before Folium opens real photos, the set of features that opens them has passed a full run**, in the build that will be used. A small repair after it needs only its own checks. It is started by hand on GitHub and on Buildkite, on the branch or tag of that version.
- **A night without a Mac for `open` is not a failed night** (Dave, 29 December 2026: "From now on"). GitHub has few Macs with Apple's processor, and at times none for hours. If the job `open` never began, the job `night` says that the installed app was not verified and lets merges pass. If it began and failed, or anything else failed, merges stop as before.
- **A change that can't reach the installed app doesn't wait for `open`** (Dave, 1 January 2027: "From now on"). These are changes only to text, the scripts that set up the site (`web/infra`), the copy to Entire and Buildkite's files. `tools/reach.py` decides, from the base revision. The app, the engine, the guard, the tests and the site's own code still need it, and the night tries it always.
- **Up to three Macs share the checks**, so that a full run takes about 40 minutes instead of 90. No check was left out for that.
- **The program that develops photos is compiled once for each version of its source**, which takes GitHub's Mac 20 minutes, and is kept for later runs. Its own checks and those of its sandbox run when it or they have changed, and every night.
- The engine's own checks and the guard run for every change, and the app's tests for every change that is more than text. Before a merge the engine's checks run on Linux only, on Buildkite (ADR 032), which takes minutes. After a merge all of them run once more on a Mac, without the window checks. The reviews by a separate agent stay.

## Choices that nobody asked for

A gap in the specification that the agent fills is a product decision, even if it looks like a detail. A test only makes it permanent.

- **Log each one in the terms of a user**: when this happens, Folium does that, because of this, and changing it later costs so much. The log stands in the decision record of the feature.
- **The cost of changing it decides, not its size.** What shapes stored data, or what later features will build on, reaches Dave before it is built. Anything else gets a sensible default and a line in the log.
- **Each milestone shows Dave about five of them**, those most likely to surprise. Dave can refuse any of them. Silence is no approval, and the log says which ones Dave has seen.
- **Somebody else looks for the ones that are missing**, by comparing what the app does with what was specified.

## What reaches Dave

Dave decides what the product does, accepts changes in risk and approves steps that cannot be undone. Dave does not test, supervise, correct or look for mistakes.

- **Nobody asks Dave to read a pull request, a diff or a check.** Dave, 26 December 2026: "I would think that would be counter to our frontier engineering experiment." An agent that did not write a change checks it.
- **A change to `guard/` or `checks/` is checked by a separate agent.** If it allows something new, or touches the preservation rule, Dave gets one plain question about that before it merges.
- Bring a question once, with a recommendation, and continue with whatever does not depend on it.
- Check a fact before reporting it. That includes whether something really waits for Dave.
- A question that Dave has not answered gets the conservative answer (Dave, 28 December 2026). Say which one was taken and keep it easy to change. What touches photos or a safety check always waits for his yes.
- Show the few choices most likely to surprise, with their consequences, as described above.
- Show a screen after its checks have passed and the reviewer has compared it with the design.
- Keep standing permissions in `CLAUDE.md` with their date. An approval that exists only in a conversation does not reach the next session.

## Worked feature brief · Import one camera card

**Outcome.** A photographer approves one shoot, walks away and returns to an accurate verification summary. The agent chooses the scanning algorithm, queue implementation and progress presentation within ADR 006.

**Fixture.** A recognised card contains 134 confirmed RAW and JPEG pairs plus three videos. Twelve of the 271 files already have verified matches on the designated archive. Set Folium Assistance to All in.

| Exercise | Required observable result |
| --- | --- |
| Insert the card and dismiss the prompt | Mount information only. Zero card media reads, catalog additions, transfers or deferred import jobs. |
| Reopen Import and choose Import new | 259 new files, 12 existing matches and 271 verified files after read-back. The card remains byte-for-byte unchanged. |
| Confirm another scan of the same card | Zero additional archive files. No repeated catalog entries for the same source revisions. |
| In a separate run, interrupt a transfer and attach a different volume at the same path | Zero writes to the substitute. Preserve partial files and show pending work. Reinserting the card requires renewed approval. |
| Return a checksum mismatch | The affected file remains unverified. The completion summary cannot claim success for the batch. |

**Evidence.** Supply the reproducible test command, fixture revision, observed counts, operation log, failure-path results and a preview of the confirmation and recovery states. Report skipped checks and remaining uncertainty explicitly.

## How work advances

| Situation | Expected action |
| --- | --- |
| Existing contract, routine implementation | Proceed independently. Fix failures and produce a reviewable change with evidence. |
| New acceptance rule or change to an existing guarantee | Propose the changed behaviour and examples separately. Obtain the owner’s decision before relying on it. |
| Missing platform, real account or device | Complete isolated verification and identify the specific untested path. Never substitute a simulated pass for a real integration result. |
| Conflict with preservation or another protected boundary | Stop the conflicting operation, preserve evidence and continue safe independent work. The preservation rule above governs any proposed change to it. |

Begin with automated verification and evidence-based review. Consider automatic integration for explicitly authorised low-risk categories only after the checks have demonstrated they catch regressions. On 26 December 2026 Dave allowed merging, once the checks of a pull request pass and its reviews are settled. This document grants no deployment, production data access or publishing permissions.

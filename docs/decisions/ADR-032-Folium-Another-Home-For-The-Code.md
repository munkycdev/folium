# ADR 032 · Trying Entire, Buildkite and Octopus Deploy

**29 December 2026** · Under ADR 011 and 029
**Status** · Dave asked for "a new repo/build/deployment setup with Folium as a test", and approved the first phase on 29 December 2026, 8:15 PM Pacific: "Let's go with A, but can we have GitHub ONLY do the Mac tests?" Phase 4 needs a yes of its own. Everything else below is a default.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. This is about code, checks and the site. No photo, catalog or drive is involved, and what the guard allows does not change.

## Where it goes

| Job | Today | At the end |
| --- | --- | --- |
| Code, reviews and merges | GitHub | Entire |
| Linux checks, checks of the site, its image | GitHub | Buildkite |
| Putting the site live, and back | GitHub | Octopus Deploy |
| Checks on a Mac | GitHub | GitHub, and nothing else there |

GitHub's repository stays public. Its Macs are free only then, and Folium used about 13,400 minutes of them from 25 to 30 December. The site also links to the source there.

## Phases

1. **Copy.** GitHub copies `main` and the branches of open pull requests to Entire. GitHub still decides and deploys.
2. **Buildkite beside GitHub.** Both check the same changes until their verdicts have agreed for 20 changes and 7 nights.
3. **Octopus Deploy.** First to a staging site, then to the live one.
4. **Entire decides.** Dave says yes to this one separately. Then the copy turns around, and GitHub loses everything but the Macs.
5. **Dave chooses** what stays.

A job of GitHub stops when its replacement is proven, not before. No check gets weaker on the way.

## The copy

`.github/workflows/entire.yml` runs after each merge and every three hours, with `tools/copy_out.py`.

- **It only adds.** The tool never forces and never deletes. Only the tool holds to that. Entire's rule "Block force pushes" would do it there too, and Dave chose "Not now" (card, 29 December 2026, 8:31 PM Pacific). A branch that was rewritten on GitHub stays on Entire as it was, and the run says so. If `main` differs afterwards, the run fails.
- **No secret is stored.** GitHub vouches for the job, and Entire answers with a token that ends after 45 minutes. The service account `github-copy` may write to `folium` alone, and only this file on `main` can sign in as it. Its binding names `repository=munkycdev/folium` and `workflow_ref=munkycdev/folium/.github/workflows/entire.yml@refs/heads/main`, read back from Entire on 29 December.
- **The program that speaks to Entire is pinned** by version and checksum. Entire's own action would do the same, but it would run other people's code in a job that can sign in.
- **Branches are up to three hours behind**, because their own runs can't sign in. A pull request that opens and merges between two copies reaches Entire only through `main`: about 7 of the first 43 would have. That is enough for this phase. Phase 2 needs every change, so it has to be settled before Buildkite reads from Entire.
- Entire can also keep transcripts of Claude's work in the repository. That stays off while the code goes to a public copy.

## Buildkite beside GitHub

`.buildkite/` holds the two Linux jobs of `.github/workflows`, step by step the same: `checks.sh` with the guard from the base revision, and `site.sh` with Azurite, the image and a browser. The pipeline is `munkyc/folium`.

- **It decides nothing yet.** It writes no verdict to GitHub, holds no secret, keeps no image and does not build forks.
- **The guard's sandbox needs a container of its own.** Buildkite runs each job in a container that refuses `pivot_root`, so every case of the guard failed there, as it should when it can't shut the engine in. `checks.sh` starts another container on the same machine without that filter (`seccomp=unconfined`). It gets no other right, and the checks run in it as an ordinary user. The guard is unchanged. The machine is new for each job.
- **A branch is judged together with `main`**, like a pull request on GitHub. If the two conflict, it fails and says so. The scripts and the list of steps come from the merge too.
- **Before it decides anything**, `guard/README.md` has to name `.buildkite/` beside `checks.yml` as what starts the guard, for whoever reviews a change.
- **It reads the code from GitHub for now.** The copy on Entire is up to three hours behind and misses short-lived branches.
- What it downloads is pinned: images by digest, the installer of Rust by checksum.

## Not proven

- Whether Claude's cloud sessions can push to Entire. Entire has no sign-in without a secret for them, so they would need a stored one, for at most a year. Their machines reach Entire's server. Nobody needs this before phase 4.
- Buildkite's link to Entire, which is a preview.
- That both say the same for 20 changes and 7 nights, and that a fault made on purpose fails on both.

**The way back** from phase 1 is to remove the workflow and the service account. Nothing depends on the copy.

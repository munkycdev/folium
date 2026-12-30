# ADR 032 · Trying Entire, Buildkite and Octopus Deploy

**29 December 2026** · Under ADR 011 and 029
**Status** · Dave asked for "a new repo/build/deployment setup with Folium as a test", and approved the first phase on 29 December 2026, 8:15 PM Pacific: "Let's go with A, but can we have GitHub ONLY do the Mac tests?" Phase 4 needed a yes of its own, and Dave gave it early: "switch now" (29 December, 10:36 PM Pacific), after reading that changes merge on GitHub until Entire takes over. Everything else below is a default.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. This is about code, checks and the site. No photo, catalog or drive is involved, and what the guard allows does not change.

## Where it goes

| Job | Today | At the end |
| --- | --- | --- |
| Code, reviews and merges | Entire, by way of GitHub's pull requests | Entire |
| Linux checks, checks of the site, its image | GitHub | Buildkite |
| Putting the site live, and back | GitHub | Octopus Deploy |
| Checks on a Mac | GitHub | GitHub, and nothing else there |

GitHub's repository stays public. Its Macs are free only then, and Folium used about 13,400 minutes of them from 25 to 30 December. The site also links to the source there.

## Phases

1. **Copy.** GitHub copies `main` and the branches of open pull requests to Entire. GitHub still decides and deploys.
2. **Buildkite beside GitHub.** Both check the same changes until their verdicts have agreed for 20 changes and 7 nights.
3. **Octopus Deploy.** First to a staging site, then to the live one.
4. **Entire decides.** Moved forward by Dave to 29 December. Changes merge there and the copy turns around. GitHub loses everything but the Macs when phases 2 and 3 have proven the rest.
5. **Dave chooses** what stays.

A job of GitHub stops when its replacement is proven, not before. No check gets weaker on the way.

## Where changes merge

On Entire, since the switch. No check was dropped for it: until phase 2 is proven, a change needs what it needed before, GitHub's checks, and Buildkite runs beside them.

1. Push the branch to GitHub and open a pull request there. It starts GitHub's checks and Buildkite. The branch reaches Entire within half an hour or so, or at once if you start `entire.yml` as in step 5. Claude's cloud sessions can't push to Entire themselves. Never rewrite a pushed branch: Entire would keep the old commits. Take a new name instead.
2. If `main` has moved since, merge it into the branch and push that. Then wait until the checks of the last commit have passed and its reviews are settled. So `main` on Entire moves forward to exactly the commit that was checked, and Entire writes no commit of its own.
3. **Does it change a file in `.github/workflows`? Then merge it on GitHub**, as before, and start `entire.yml`. GitHub gives the job no right to such files, so a merge on Entire could get stuck there. Look before you merge anywhere: `git diff --name-only origin/main...BRANCH -- .github/workflows`.
4. Everything else merges on Entire. Open the branch as a change (`trail_create` with `repo` and `branch`), and merge it with the number of that last commit (`change_merge` with `head_sha`, and `delete_branch` false). **Open it onto `main` only, never onto the branch of another open change.** Entire takes such a pair for a stack and merges both into `main`. That happened in a trial on 29 December: it was meant for a throwaway branch, and `main` on Entire held the change of the switch about 25 minutes before its last checks had passed. They passed, and GitHub's `main` had not moved.
5. Start `entire.yml` on `main` by hand and wait for it: `gh api -X POST repos/munkycdev/folium/actions/workflows/entire.yml/dispatches -f ref=main`. It brings `main` to GitHub and starts the checks after a merge, and the rollout if the site changed. Read their results, because GitHub tells nobody when they fail. Without that start it happens within half an hour or so.

Never merge on both sides at the same time. If `main` has moved on both, nothing is copied and the run fails until somebody has merged the two.

## The copy

`.github/workflows/entire.yml` runs after each push to `main`, each half hour and when somebody asks, with `tools/copy_out.py`. It should have run for each pull request too, with `pull_request_target`. GitHub blocks that event in public repositories since 2 December 2026, so those runs fail at the start and it goes away with the next change of the workflow. Allowing it again would be a weaker setting for a minute's gain.

- **It only adds,** on both sides. The tool never forces and never deletes. Only the tool holds to that. Entire's rule "Block force pushes" would do it there too, and Dave chose "Not now" (card, 29 December 2026, 8:31 PM Pacific). A branch that was rewritten on GitHub stays on Entire as it was, and the run says so.
- **No secret is stored.** GitHub vouches for the job, and Entire answers with a token that ends after 45 minutes. The service account `github-copy` may write to `folium` alone, and only this file on `main` can sign in as it. Its binding names `repository=munkycdev/folium` and `workflow_ref=munkycdev/folium/.github/workflows/entire.yml@refs/heads/main`, read back from Entire on 29 December.
- **The program that speaks to Entire is pinned** by version and checksum. Entire's own action would do the same, but it would run other people's code in a job that can sign in.
- **It may write to `main` on GitHub**, with the token that GitHub gives this one job. The event for pull requests runs the file on `main` and nothing of the branch, and branches of other people's copies are left out.
- Entire can also keep transcripts of Claude's work in the repository. That stays off while the code goes to a public copy.

## Buildkite beside GitHub

`.buildkite/` holds the two Linux jobs of `.github/workflows`, step by step the same: `checks.sh` with the guard from the base revision, and `site.sh` with Azurite, the image and a browser. The pipeline is `munkyc/folium`.

- **It decides nothing yet.** It writes no verdict to GitHub, holds no secret, keeps no image and does not build forks.
- **The guard's sandbox needs a container of its own.** Buildkite runs each job in a container that refuses `pivot_root`, so every case of the guard failed there, as it should when it can't shut the engine in. `checks.sh` starts another container on the same machine without that filter (`seccomp=unconfined`). It gets no other right, and the checks run in it as an ordinary user. The guard is unchanged. The machine is new for each job.
- **A branch is judged together with `main`**, like a pull request on GitHub. If the two conflict, it fails and says so. The scripts and the list of steps come from the merge too.
- **Before it decides anything**, `guard/README.md` has to name `.buildkite/` beside `checks.yml` as what starts the guard, for whoever reviews a change.
- **It still reads the code from GitHub**, whose pull requests start it. Its link to Entire comes next. Then Entire can refuse a merge whose checks have not passed. Until then whoever merges looks, as before.
- What it downloads is pinned: images by digest, the installer of Rust by checksum.

## Not proven

- Whether Claude's cloud sessions can push to Entire. Entire has no sign-in without a secret for them, so they would need a stored one, for at most a year. Their machines reach Entire's server. The way over GitHub works without it.
- What Entire writes when `main` can't simply move forward: which kind of commit, and under which address. Step 2 avoids it.
- Buildkite's link to Entire, which is a preview.
- That both say the same for 20 changes and 7 nights, and that a fault made on purpose fails on both.

**The way back** is to merge on GitHub again. Both sides have the same `main`, and the copy follows whichever is ahead. To end the trial, remove the workflow and the service account too.

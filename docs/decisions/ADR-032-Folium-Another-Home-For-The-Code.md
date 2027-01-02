# ADR 032 · Trying Entire, Buildkite and Octopus Deploy

**29 December 2026** · Under ADR 011 and 029
**Status** · Dave asked for "a new repo/build/deployment setup with Folium as a test", and approved the first phase on 29 December 2026, 8:15 PM Pacific: "Let's go with A, but can we have GitHub ONLY do the Mac tests?" Phase 4 needed a yes of its own, and Dave gave it early: "switch now" (29 December, 10:36 PM Pacific), after reading that changes merge on GitHub until Entire takes over. On 30 December, 8:07 PM Pacific, Dave asked for the part with Octopus and shortened the comparison: "we're not productionized with Folium, so let's not wait a whole week, okay?" Everything else below is a default.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. This is about code, checks and the site. No photo, catalog or drive is involved, and what the guard allows does not change.

## Where it goes

| Job | Today | At the end |
| --- | --- | --- |
| Code, reviews and merges | Entire, by way of GitHub's pull requests | Entire |
| Linux checks | Buildkite | Buildkite |
| Checks of the site, its image | Buildkite | Buildkite |
| Putting the site live, and back | Octopus Deploy | Octopus Deploy |
| Checks on a Mac | GitHub, and the copy between the two | GitHub, and nothing else there |

GitHub's repository stays public. Its Macs are free only then, and Folium used about 13,400 minutes of them from 25 to 30 December. The site also links to the source there.

## Phases

1. **Copy.** GitHub copies `main` and the branches of open pull requests to Entire. GitHub still decides and deploys.
2. **Buildkite beside GitHub.** Both check the same changes. Buildkite takes over once every difference between their verdicts is explained and a fault made on purpose has failed on both.
3. **Octopus Deploy.** First to a staging site, then to the live one.
4. **Entire decides.** Moved forward by Dave to 29 December. Changes merge there and the copy turns around. GitHub loses everything but the Macs when phases 2 and 3 have proven the rest.
5. **Dave chooses** what stays.

A job of GitHub stops when its replacement is proven, not before. No check gets weaker on the way.

## Where changes merge

On Entire, since the switch. No check was dropped for it: a change needs the verdicts of both, GitHub's Macs and Buildkite.

1. Push the branch to GitHub and open a pull request there. It starts GitHub's checks and Buildkite. The branch reaches Entire once you start `entire.yml` as in step 5. Claude's cloud sessions can't push to Entire themselves. Never rewrite a pushed branch: Entire would keep the old commits. Take a new name instead.
2. If `main` has moved since, merge it into the branch and push that. Then wait until the checks of the last commit have passed, on GitHub and on Buildkite, and its reviews are settled. Buildkite's verdict stands beside GitHub's own as `buildkite`: `gh api repos/munkycdev/folium/commits/COMMIT/status`. **If it is missing, Buildkite has not passed.** A change to `guard/` or `checks/` ends red there with exit status 3 even if everything passed, as it did on GitHub. Then the log has to say `RESULT: PASS` and name only the files that a separate Claude has checked. A change to a file that `guard/boundaries.json` keeps by its checksum ends with status 1 instead, because the guard from the base revision still expects the old one. Then that finding has to be the only one. So `main` on Entire moves forward to exactly the commit that was checked, and Entire writes no commit of its own.
3. **Does it change a file in `.github/workflows`? Then merge it on GitHub**, as before, and start `entire.yml`. GitHub gives the job no right to such files, so a merge on Entire could get stuck there. Look before you merge anywhere: `git diff --name-only origin/main...BRANCH -- .github/workflows`.
4. Everything else merges on Entire. Open the branch as a change (`trail_create` with `repo` and `branch`), and merge it with the number of that last commit (`change_merge` with `head_sha`, and `delete_branch` false). **Open it onto `main` only, never onto the branch of another open change.** Entire takes such a pair for a stack and merges both into `main`, as a trial on 29 December showed.
5. Start `entire.yml` on `main` by hand and wait for it: `gh api -X POST repos/munkycdev/folium/actions/workflows/entire.yml/dispatches -f ref=main`. It brings `main` to GitHub and starts the checks after a merge. Buildkite starts by itself, and its step *To Octopus* waits until the site is live. Read their results, because GitHub tells nobody when they fail. Don't leave it to the schedule: GitHub ran none of the half-hourly copies in their first six hours, and starts the nightly run 7 to 11 hours late.

Never merge on both sides at the same time. If `main` has moved on both, nothing is copied and the run fails until somebody has merged the two.

## The copy

`.github/workflows/entire.yml` runs after each push to `main`, when somebody asks, and on a schedule that GitHub keeps badly, with `tools/copy_out.py`. Not for each pull request: only `pull_request_target` could do that with these rights, and GitHub blocks it in public repositories since 2 December 2026. Allowing it again would be a weaker setting for a few minutes' gain.

- **It only adds,** on both sides. The tool never forces and never deletes. Only the tool holds to that. Entire's rule "Block force pushes" does it for `main` there too, since Dave turned it on (30 December 2026, 7:58 PM Pacific). "Block direct pushes" has to stay off, because it would stop the copy. A branch that was rewritten on GitHub stays on Entire as it was, and the run says so.
- **No secret is stored.** GitHub vouches for the job, and Entire answers with a token that ends after 45 minutes. The service account `github-copy` may write to `folium` alone, and only this file on `main` can sign in as it. Its binding names `repository=munkycdev/folium` and `workflow_ref=munkycdev/folium/.github/workflows/entire.yml@refs/heads/main`, read back from Entire on 29 December.
- **The program that speaks to Entire is pinned** by version and checksum. Entire's own action would do the same, but it would run other people's code in a job that can sign in.
- **It may write to `main` on GitHub**, with the token that GitHub gives this one job. Only the file on `main` runs, nothing of a branch, and branches of other people's copies are left out.
- Entire can also keep transcripts of Claude's work in the repository. That stays off while the code goes to a public copy.

## Buildkite, and what is left on GitHub

`.buildkite/` holds what runs on Linux: `checks.sh` with the guard from the base revision, the same with the word `helper` for the program that develops photos, and `site.sh` with Azurite, the image and a browser. The pipeline is `munkyc/folium`.

- **It decides since 30 December** about the app's Linux checks. Dave did not want to wait for a week of nights. GitHub no longer runs them. Buildkite holds no secret and does not build forks.
- **Two verdicts reach the commit on GitHub:** `buildkite` for each build, and `buildkite/night` for each night and each full run of `main` that somebody starts. GitHub's job `night` reads the second one and stops merges while it is red. A rollout that failed shows in the first one only.
- **A build that somebody starts by hand checks everything,** whatever has changed.
- **GitHub runs the Macs,** two short jobs that choose those and stop merges after a bad night (`plan` and `night`), and the copy. A Mac there also draws the pictures of Folium's windows for the site, when somebody asks (`web.yml`).
- **The site is checked here alone** since Octopus puts it live. GitHub's check and its rollout ended on 1 January 2027.
- **Each run also uses the ordinary disk,** which only the nights did on GitHub.
- **They agreed, but for one gap.** On 30 December every run of both was compared, job by job: 25 commits. The Linux jobs agreed on each. The jobs for the site differed on three (08b848f, 921f819, 0df100f): GitHub failed and Buildkite passed, because a new question to the site had been added to `web.yml` and not to `site.sh`. That came from having two copies of one check, and now there is one.
- **A fault made on purpose failed on both** (ff8f0d0, 30 December): a code that was taken back still opened its album, and an invite code was read wrongly. Both Linux jobs and both jobs for the site refused it.
- **The guard's sandbox needs a container of its own.** Buildkite runs each job in a container that refuses `pivot_root`, so every case of the guard failed there, as it should when it can't shut the engine in. `checks.sh` starts another container on the same machine without that filter (`seccomp=unconfined`). It gets no other right, and the checks run in it as an ordinary user. The guard is unchanged.
- **A branch is judged together with `main`**, like a pull request on GitHub. If the two conflict, it fails and says so. The scripts and the list of steps come from the merge too, and the first step tells the jobs which commit of `main` to take, so that all judge the same.
- **`.buildkite/` starts the guard,** so whoever reviews a change to it looks at it like at the guard (`guard/README.md`). The settings of the pipeline on Buildkite hold its first step, which merges with `main` and chooses the steps, and what sends the verdicts. So no change can leave those out for itself. A build named `main` stops there if its commit is not on `main`.
- **It still reads the code from GitHub**, whose pull requests start it. With its link to Entire, Entire could refuse a merge whose checks have not passed. Until then whoever merges looks, as before.
- What it downloads is pinned: images by digest, the installer of Rust by checksum.

## The checks on Dave's Mac

Dave wants to spend about $5 a month, and Buildkite's own machines would cost $65 to $105 once its trial ends, around 28 January 2027. Dave chose this way of three on 2 January 2027: the Linux checks run on Dave's Mac, for nothing. Merges wait while it sleeps.

`.buildkite/mac/setup.ps1` makes a virtual machine with Lima (`linux.yaml`) and starts Buildkite's agent in it. The agent takes jobs of the queue `mac` only. The site's checks and the handover to Octopus stay on Buildkite's small machine, whose free 2,000 processor minutes a month they have to fit into.

- **The machine sees nothing of the Mac.** No folder, no port and no key is shared with it. `setup.ps1` looks for the home folder from inside, and stops the machine if it finds it. So no check can reach a photo.
- **It can't reach programs on the Mac or the home network.** Lima's network leads to both, so a firewall in the machine lets only questions for names through.
- **The repository is public, so three locks keep others out.** Buildkite doesn't build copies of the repository. The machine's own hooks refuse a job from another repository, from a copy, or with a command other than the two checks. And the commit has to be on a branch of the repository, which only somebody who may push can make. The last two hold even if somebody changes Buildkite's settings.
- **A change decides nothing outside its container.** What starts the container, `checks.sh` and `merge.sh`, comes from `main`. So a change to these two takes effect once it is merged, like one to the guard. What runs inside, `inside.sh` and the checks, comes from the change. A job that brings a variable of another name, asks for another place for its checkout, leaves a part out or wants to take files along is refused.
- **The machine is not new for each job,** as Buildkite's own are. In its place each job gets a new container and a new checkout, a checkout is never used twice, and a container that a stopped job left is ended first. A change that breaks out of the container could stay. Then `setup.ps1 -Renew` makes the machine anew.
- **The container goes without AppArmor too,** because Docker's profile refuses `mount`, which the guard needs. Buildkite's machines have no AppArmor at all.
- **macOS runs the machine,** from the moment Dave signs in, and not the terminal that made it. It would end with that window.
- **The site is only checked and handed over when it changed,** also on `main`, so that it fits into the free minutes. The first step compares `main` with the state before the merge, if that had passed, and with the very first commit otherwise. So nothing that failed is left out of the next release. Every night checks everything.
- **A Mac that goes to sleep during a job** loses it. Buildkite notices after some minutes and gives it out again, up to twice.
- **The tools are in an image that stays,** made by `checks.sh` from nothing but itself and the version of Rust. Without it each job fetched them again, and the first one on the Mac needed 9 minutes for Ubuntu's list of packages alone. The helper's image also has the sources of Greycard and of what it needs, about 150 MB, made from `develop/Cargo.toml` and `Cargo.lock` alone. No job can write into an image. What follows a changed line is made anew, so Ubuntu's updates come with a new base image. `inside.sh` comes from the change, so a new tool has to be on `main` before a change can use it.
- **The one secret is the agent's token.** Dave types it into the script, it is kept in the machine only, and it can do no more than sign in to the queue `mac`.

## Octopus Deploy, first on a staging site and then live

`web/infra/octopus.ps1` makes everything once: a second small site in Azure and the project in Octopus. With `-Live` it adds the live site as a second stop.

After each merge the step *To Octopus* hands over what the step *The site* has just tried: the image, with the scripts that put it live. If `web/` is the same as in the last release there is no new one. Octopus puts a release on the staging site by itself, asks the site for what nobody may see, and goes back if an answer is wrong. Only if all was right does it do the same with the live site. The step waits for that, so a rollout that failed shows on Buildkite.

- **The scripts are ours,** `rollout.sh` and `probe.sh`, and not Octopus's own step for Container Apps, which would also write the settings. One of them shuts guests out in an emergency.
- **One image, never built twice.** Its checksum is taken where it was tried. The rollout stops if the registry has another one.
- **Nobody signs in with a stored secret,** except to GitHub's registry. Buildkite vouches for the job, and Octopus believes only the step `release` of a build that is named `main` and that a push started. A build that somebody starts by hand can carry the name with any commit, so it makes no release, and neither does a night. Azure can't tell branches of Buildkite apart, only pipelines, so Buildkite gets no access to Azure at all. Octopus vouches for its deployment to Azure, which believes only this project and this environment, and lets it change the staging site.
- **The images are on GitHub's registry,** `ghcr.io/munkycdev/folium-web`, since it costs nothing and anybody may fetch them. They were in a registry of Azure for two days, which costs about $5 a month (Dave, 2 January 2027: "I don't want to spend more than like $5 a month"). Octopus adds them with a token of Dave's account, which Octopus keeps and shows to nobody. GitHub has no smaller right than one for all packages of an account, so whoever had the token could also replace the images of Dave's other apps. The other way was that GitHub builds the image and needs no token. Dave chose the token, so that GitHub does nothing but what needs a Mac. The registry in Azure stays until no site runs an image from it or could go back to one. Then it goes together with the staging site, once Dave says yes.
- **The staging site sleeps** while nobody asks for it, has storage of its own and one drawn album, whose codes are no secret. It costs cents.
- **A bad version can be asked for.** With `bad` in the variable `Project.AddsImage` of Staging, the rollout makes a copy of the tested image that starts and then answers nobody. It has to go back by itself. The live site never makes images, so it can't get one this way.
- **The live site has a sign-in of its own,** which may change that site only and add no image. It gets the image that staging has just run. Before the switch, two good versions and a bad one had been on staging, and the bad one went back by itself. GitHub's rollout ended in the same step in which Octopus got the live site, so never two put versions there.

`web/infra/try_release.py` tries the release and the way back with stand-ins. `octopus.ps1` was tried twice in a row against stand-ins for Azure and Octopus: the second run made nothing new. The larger `setup.ps1` asks Azure for the same as before for the live site, compared command by command.

## Not proven

- Everything about Octopus with the real Azure and the real Octopus: the sign-ins, the rights of the roles, and whether a sleeping site counts as ready for `rollout.sh`.
- Whether Claude's cloud sessions can push to Entire. Entire has no sign-in without a secret for them, so they would need a stored one, for at most a year. Their machines reach Entire's server. The way over GitHub works without it.
- What Entire writes when `main` can't simply move forward: which kind of commit, and under which address. Step 2 avoids it.
- Buildkite's link to Entire, which is a preview.

**The way back** is to merge on GitHub again. Both sides have the same `main`, and the copy follows whichever is ahead. To end the trial, remove the workflow and the service account too.

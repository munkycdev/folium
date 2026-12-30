"""Copies branches between two Git servers, and only ever adds to them (ADR 032).

  python3 -B tools/copy_out.py --to URL BRANCH ...          copies what `origin` has of these branches
  python3 -B tools/copy_out.py --to URL --meet BRANCH ...   first brings `main` to the same commit on both, whichever is ahead
  python3 -B tools/copy_out.py --self-test                  whether it adds and never takes away

Nothing is forced and nothing is deleted there. A branch that was rewritten here stays there as it was,
and this says so. If that is `main`, or `main` differs afterwards for any other reason, it fails.
If `main` has moved on both sides, neither is touched and it fails: somebody has to merge them.
"""
import argparse
import os
import subprocess
import sys
import tempfile


def git(*arguments, cwd=None):
    done = subprocess.run(["git", *arguments], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding="utf-8", errors="replace")
    return done.returncode, done.stdout, done.stderr.strip()


def heads(where, cwd=None):
    """The branches of a server and their commits, or None if it doesn't answer."""
    code, out, error = git("ls-remote", "--heads", where, cwd=cwd)
    if code:
        print("No answer: " + error, flush=True)
        return None
    return {name[len("refs/heads/"):]: commit for commit, name in (line.split("\t") for line in out.splitlines())}


def copy(to, branches, cwd=None):
    """What went wrong, as sentences. A branch that isn't `main` never makes it fail when it was rewritten."""
    wrong, before = [], heads(to, cwd)
    if before is None:
        return ["The other server doesn't answer."]
    wanted = {}
    for name in dict.fromkeys(branches):
        source = "refs/remotes/origin/" + name
        code, commit, _ = git("rev-parse", "--verify", "--quiet", "--end-of-options", source + "^{commit}", cwd=cwd)
        if code:
            (wrong.append if name == "main" else print)("%s: not in this checkout." % name)
            continue
        wanted[name] = commit.strip()
        if before.get(name) == wanted[name]:
            print("%s: the same already, %s" % (name, wanted[name][:12]), flush=True)
            continue
        # No plus sign and no --force: the server takes it only if nothing gets lost.
        code, out, error = git("push", "--porcelain", "--no-follow-tags", "--end-of-options", to, "%s:refs/heads/%s" % (source, name), cwd=cwd)
        if code == 0:
            print("%s: copied, %s" % (name, wanted[name][:12]), flush=True)
        elif any(line.startswith("!") and line.endswith(("\t[rejected] (non-fast-forward)", "\t[rejected] (fetch first)")) for line in out.splitlines()):
            print("%s: was rewritten here. The other server keeps what it had." % name, flush=True)
            if name != "main":
                del wanted[name]
        else:
            wrong.append("%s: not copied. %s" % (name, (out + error).strip()))
    after = heads(to, cwd)
    if after is None:
        return wrong + ["The other server doesn't answer any more."]
    wrong += ["%s: %s there and %s here." % (name, after.get(name), commit) for name, commit in wanted.items() if after.get(name) != commit]
    wrong += ["%s: was there before and is gone." % name for name in before if name not in after]
    return wrong


def meet(there, cwd=None):
    """Brings `main` of `origin` and of the other server to the newer of the two. What went wrong, as sentences."""
    here, tips = git("remote", "get-url", "origin", cwd=cwd)[1].strip(), {}
    for side, where in (("here", here), ("there", there)):
        code, _, error = git("fetch", "--no-tags", "--end-of-options", where, "+refs/heads/main:refs/meet/" + side, cwd=cwd)
        if code:
            return ["main: can't be read %s. %s" % (side, error)]
        tips[side] = git("rev-parse", "refs/meet/" + side, cwd=cwd)[1].strip()
    if tips["here"] == tips["there"]:
        print("main: the same on both sides, %s" % tips["here"][:12], flush=True)
        return []
    for old, new, to in (("here", "there", here), ("there", "here", there)):
        if git("merge-base", "--is-ancestor", tips[old], tips[new], cwd=cwd)[0] == 0:
            code, out, error = git("push", "--porcelain", "--no-follow-tags", "--end-of-options", to, tips[new] + ":refs/heads/main", cwd=cwd)
            if code:
                return ["main: not copied from %s. %s" % (new, (out + error).strip())]
            if (heads(to, cwd) or {}).get("main") != tips[new]:
                return ["main: differs after the copy."]
            print("main: %s moved to %s" % (old, tips[new][:12]), flush=True)
            return []
    return ["main: has moved on both sides, %s here and %s there. Nothing was copied." % (tips["here"][:12], tips["there"][:12])]


def self_test():
    wrong = []

    def expect(what, value, wanted):
        if value != wanted:
            wrong.append("%s: %r, not %r" % (what, value, wanted))

    for name in [name for name in os.environ if name.startswith("GIT_")]:
        del os.environ[name]
    os.environ.update({"GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "Nobody", "GIT_AUTHOR_EMAIL": "nobody@example.invalid",
                       "GIT_COMMITTER_NAME": "Nobody", "GIT_COMMITTER_EMAIL": "nobody@example.invalid"})
    with tempfile.TemporaryDirectory(prefix="folium-copy-out-") as work:
        here, there, desk = (os.path.join(work, name) for name in ("here.git", "there.git", "desk"))

        def do(*arguments, cwd=desk):
            code, out, error = git(*arguments, cwd=cwd)
            if code:
                raise RuntimeError("git %s: %s" % (" ".join(arguments), error))
            return out.strip()

        def commit(branch, text, parent=None):
            made = do("commit-tree", do("write-tree"), "-m", text, *(["-p", parent] if parent else []))
            do("push", "--force", "origin", made + ":refs/heads/" + branch)
            do("fetch", "--prune", "origin", "+refs/heads/*:refs/remotes/origin/*")
            return made

        for path in (here, there):
            do("init", "--quiet", "--bare", path, cwd=work)
        do("init", "--quiet", desk, cwd=work)
        do("remote", "add", "origin", here)
        first = commit("main", "one")
        feature = commit("claude/feature", "a feature", first)
        expect("a first copy", copy(there, ["main", "claude/feature", "main"], desk), [])
        expect("what is there", heads(there), {"main": first, "claude/feature": feature})
        second = commit("main", "two", first)
        do("push", there, first + ":refs/heads/only-there")
        expect("a merge", copy(there, ["main", "gone", "only-there"], desk), [])
        expect("a branch that is only there stays", heads(there), {"main": second, "claude/feature": feature, "only-there": first})
        commit("claude/feature", "written anew", second)
        expect("a rewritten branch", copy(there, ["main", "claude/feature"], desk), [])
        expect("keeps what it had", heads(there)["claude/feature"], feature)
        commit("main", "another beginning")
        expect("a rewritten main fails", [line.split(":")[0] for line in copy(there, ["main"], desk)], ["main"])
        expect("and is kept", heads(there)["main"], second)
        code = subprocess.run([sys.executable, "-B", os.path.abspath(__file__), "--to", there, "main"], cwd=desk, stdout=subprocess.DEVNULL).returncode
        expect("and the program says so", code, 1)
        # Both sides may move main, but not at the same time.
        far = os.path.join(work, "far.git")
        do("init", "--quiet", "--bare", far, cwd=work)
        old = commit("main", "old")
        do("push", far, old + ":refs/heads/main")
        new = do("commit-tree", do("write-tree"), "-m", "merged there", "-p", old)
        do("push", far, new + ":refs/heads/main")
        expect("a merge there comes here", (meet(far, desk), heads(here)["main"], heads(far)["main"]), ([], new, new))
        newer = commit("main", "merged here", new)
        expect("a merge here goes there", (meet(far, desk), heads(here)["main"], heads(far)["main"]), ([], newer, newer))
        expect("the same on both sides", meet(far, desk), [])
        mine, theirs = commit("main", "mine", newer), do("commit-tree", do("write-tree"), "-m", "theirs", "-p", newer)
        do("push", far, theirs + ":refs/heads/main")
        expect("a merge on both sides fails", [line.split(":")[0] for line in meet(far, desk)], ["main"])
        expect("and touches neither", (heads(here)["main"], heads(far)["main"]), (mine, theirs))
        # Somebody merges here in the moment between the look and the copy.
        do("push", "--force", far, do("commit-tree", do("write-tree"), "-m", "merged there", "-p", mine) + ":refs/heads/main")
        whole, late = globals()["git"], []

        def interrupted(*arguments, cwd=None):
            if arguments[0] == "push" and not late:
                late.append(None)
                late[0] = commit("main", "in between", mine)
            return whole(*arguments, cwd=cwd)

        globals()["git"] = interrupted
        try:
            expect("a merge in between fails", [line.split(":")[0] for line in meet(far, desk)], ["main"])
        finally:
            globals()["git"] = whole
        expect("and stays", heads(here)["main"], late[0])
        mine = late[0]
        expect("nobody there", len(meet(os.path.join(work, "nowhere.git"), desk)), 1)
        program = [sys.executable, "-B", os.path.abspath(__file__), "--to", far, "--meet"]
        expect("and the program says so", subprocess.run(program, cwd=desk, stdout=subprocess.DEVNULL).returncode, 1)
        do("push", "--force", far, do("commit-tree", do("write-tree"), "-m", "merged there", "-p", mine) + ":refs/heads/main")
        expect("the program brings a merge here", (subprocess.run(program, cwd=desk, stdout=subprocess.DEVNULL).returncode, heads(here)["main"]), (0, heads(far)["main"]))
        mine = heads(here)["main"]
        do("config", "receive.hideRefs", "refs/heads/main", cwd=here)
        do("push", "--force", far, do("commit-tree", do("write-tree"), "-m", "refused here", "-p", mine) + ":refs/heads/main")
        expect("a refusal here fails", ([line.split(":")[0] for line in meet(far, desk)], heads(here)["main"]), (["main"], mine))
        do("config", "--unset", "receive.hideRefs", cwd=here)
        # A server that refuses for a reason of its own, and a name that sounds like another reason.
        odd = "claude/repair-non-fast-forward"
        commit(odd, "odd", second)
        do("config", "receive.hideRefs", "refs/heads/" + odd, cwd=there)  # a hook would need a disk that runs programs
        expect("a refusal", [line.split(":")[0] for line in copy(there, [odd], desk)], [odd, odd])
        expect("no main", copy(there, ["main"], work) != [], True)
        expect("no server", copy(os.path.join(work, "nowhere.git"), ["main"], desk), ["The other server doesn't answer."])
    print("\n".join(wrong) or "Copying out adds and never takes away.")
    return 1 if wrong else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--to", help="the address of the other server")
    parser.add_argument("--meet", action="store_true", help="bring main to the same commit on both servers first")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("branches", nargs="*")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if not args.to or not (args.branches or args.meet):
        parser.error("--to with branches or --meet, or --self-test")
    wrong = (meet(args.to) if args.meet else []) + (copy(args.to, args.branches) if args.branches else [])
    print("\n".join(wrong) or "Both sides have the same commits.")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())

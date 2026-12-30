"""Copies branches of this checkout to another Git server, and only ever adds to it (ADR 032).

  python3 -B tools/copy_out.py --to URL main BRANCH ...   copies what `origin` has of these branches
  python3 -B tools/copy_out.py --self-test                whether it adds and never takes away

Nothing is forced and nothing is deleted there. A branch that was rewritten here stays there as it was,
and this says so. If that is `main`, or `main` differs afterwards for any other reason, it fails.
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
        # A server that refuses for a reason of its own, and a name that sounds like another reason.
        odd = "claude/repair-non-fast-forward"
        commit(odd, "odd", second)
        hook = os.path.join(there, "hooks", "pre-receive")
        os.makedirs(os.path.dirname(hook), exist_ok=True)
        with open(hook, "w") as f:
            f.write("#!/bin/sh\nexit 1\n")
        os.chmod(hook, 0o755)
        expect("a refusal", [line.split(":")[0] for line in copy(there, [odd], desk)], [odd, odd])
        expect("no main", copy(there, ["main"], work) != [], True)
        expect("no server", copy(os.path.join(work, "nowhere.git"), ["main"], desk), ["The other server doesn't answer."])
    print("\n".join(wrong) or "Copying out adds and never takes away.")
    return 1 if wrong else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--to", help="the address of the other server")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("branches", nargs="*")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if not args.to or not args.branches:
        parser.error("--to with branches, or --self-test")
    wrong = copy(args.to, args.branches)
    print("\n".join(wrong) or "Both sides have the same commits.")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())

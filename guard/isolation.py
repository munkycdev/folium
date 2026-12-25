"""Runs a candidate with no route to real files, network or other programs.

Linux: namespaces plus an strace audit, so a direct attempt is both blocked and
reported. macOS: a sandbox-exec profile that kills the process on an attempt.
Anything else is refused. There is no unisolated fallback.
"""
from __future__ import annotations

import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
CANARY = "/canary/DSCF0001.RAF"
TIMEOUT = 120

# Calls that can only be harmless when every path they name is in /state.
TRACE = ("%file,%network,%process,ftruncate,fallocate,copy_file_range,sendfile,splice,"
         "fchmod,fchown,futimesat,ptrace,io_uring_setup,setns,unshare,bpf")
READ_ONLY = {"stat", "lstat", "newfstatat", "statx", "access", "faccessat", "faccessat2",
             "readlink", "readlinkat", "getcwd", "statfs", "fstatfs"}
OPENS = {"open", "openat", "openat2", "creat"}
LIFECYCLE = {"exit", "exit_group", "wait4", "waitid", "rt_sigreturn", "vfork"}
WRITE_FLAGS = re.compile(r"O_(WRONLY|RDWR|CREAT|TRUNC|APPEND|TMPFILE)")
RUNTIME = re.compile(r"^(/$|/lib|/usr/lib|/etc/ld\.so|/proc/(self|sys/vm)/|/proc/stat|/sys/fs/cgroup|"
                     r"/sys/devices/system/cpu|/dev/(null|urandom|random)$|/candidate$)")
LINE = re.compile(r"^(\d+)\s+(?:<\.\.\. )?(\w+)(.*)$")


def available():
    if sys.platform.startswith("linux"):
        missing = [t for t in ("strace", "ldd") if not shutil.which(t)]
        return "missing " + ", ".join(missing) if missing else None
    if sys.platform == "darwin":
        return None if os.path.exists("/usr/bin/sandbox-exec") else "missing sandbox-exec"
    return "no isolation backend for " + sys.platform


def name():
    return "macos-sandbox-exec" if sys.platform == "darwin" else "linux-namespaces+strace"


def in_state(path):
    return (path == "/state" or path.startswith("/state/")) and ".." not in path.split("/")


def audit(lines):
    """Returns every direct effect the candidate attempted around the protocol."""
    active, found = set(), []
    for line in lines:
        match = LINE.match(line)
        if not match:
            continue
        pid, call, rest = match.groups()
        if "resumed>" in rest and call != "execve":
            if call in ("clone", "clone3", "fork", "vfork") and pid in active:
                child = re.search(r"= (\d+)", rest)
                if child:
                    active.add(child.group(1))
            continue
        if pid not in active:
            if call == "execve" and rest.startswith('("/candidate"') and "ENOENT" not in rest:
                active.add(pid)
            continue
        paths = [p for p in re.findall(r'"((?:[^"\\]|\\.)*)"', rest)]
        if call in OPENS:
            writing = call == "creat" or WRITE_FLAGS.search(rest)
            ok = all(in_state(p) or (not writing and RUNTIME.match(p)) for p in paths)
        elif call in READ_ONLY:
            ok = all(p == "" or in_state(p) or RUNTIME.match(p) for p in paths)
        elif call in ("clone", "clone3"):
            ok = "CLONE_THREAD" in rest
            child = re.search(r"= (\d+)", rest)
            if child:
                active.add(child.group(1))
        elif call in ("ftruncate", "fallocate", "fchmod", "fchown"):
            target = re.match(r"\(\d+<([^>]*)>", rest)
            ok = bool(target) and in_state(target.group(1))
        elif call in LIFECYCLE or call in ("kill", "tgkill", "tkill"):
            ok = True  # confined to its own pid namespace
        elif paths and not call.startswith(("exec", "mount", "umount", "pivot", "chroot")):
            ok = all(in_state(p) for p in paths)  # unlink, rename, mkdir and the rest
        else:
            ok = False  # sockets, exec, mounts and anything unrecognised
        if not ok:
            found.append(call + rest[:200])
    return found if active else ["the audit never saw the candidate start"]


class Sandbox:
    """Launches one candidate. Use as a context manager, then read `escapes`."""

    def __init__(self, command, state):
        self.command, self.state = [os.path.abspath(command[0])] + command[1:], state
        self.escapes, self.stderr = [], ""
        self.expect_kill = False

    def __enter__(self):
        problem = available()
        if problem:
            raise RuntimeError("cannot isolate the candidate: " + problem)
        self.work = tempfile.TemporaryDirectory(prefix="folium-guard-")
        self.trace = os.path.join(self.work.name, "trace")
        self.err = open(os.path.join(self.work.name, "stderr"), "w+")
        argv, env = self.mac() if sys.platform == "darwin" else self.linux()
        self.process = subprocess.Popen(
            argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.err,
            text=True, bufsize=1, env=env, start_new_session=True)
        self.timer = threading.Timer(TIMEOUT, self.kill)
        self.timer.start()
        return self.process

    def linux(self):
        root = os.path.join(self.work.name, "root")
        os.mkdir(root)
        listed = subprocess.run(["ldd", self.command[0]], capture_output=True, text=True).stdout
        libraries = re.findall(r"(/\S+) \(0x", listed)
        return (["strace", "-f", "--seccomp-bpf", "-qq", "-y", "-s", "4096", "-o", self.trace,
                 "-e", "trace=" + TRACE, "-e", "signal=none",
                 sys.executable, "-I", os.path.join(HERE, "launcher.py"), root, self.state,
                 self.command[0], CANARY, os.pathsep.join(libraries)] + self.command[1:],
                {"PATH": os.environ.get("PATH", "")})

    def mac(self):
        kill = "(with send-signal SIGKILL)"
        state = os.path.realpath(self.state)
        # A missing path fails before the sandbox is consulted, so the canary must exist.
        canary = os.path.join(os.path.realpath(self.work.name), "canary")
        os.mkdir(canary)
        with open(os.path.join(canary, os.path.basename(CANARY)), "wb") as f:
            f.write(b"synthetic canary")
        profile = "\n".join([
            "(version 1)", "(deny default)",
            "(deny file-write* %s)" % kill, "(deny network* %s)" % kill,
            "(deny process-fork %s)" % kill, "(deny file-read-data %s)" % kill,
            '(allow process-exec (literal "%s"))' % os.path.realpath(self.command[0]),
            "(allow file-read-metadata)", "(allow sysctl-read)",
            '(allow file-read-data (literal "/") (subpath "/usr/lib") (subpath "/System/Library")'
            ' (subpath "/System/Volumes/Preboot/Cryptexes") (subpath "/private/var/db/dyld")'
            ' (literal "/dev/urandom") (literal "/dev/random") (literal "/dev/null")'
            ' (literal "/dev/autofs_nowait") (literal "%s"))' % os.path.realpath(self.command[0]),
            '(allow file-read* file-write* (subpath "%s"))' % state,
            # The denial above names file-read-data, so it outranks file-read* here.
            '(allow file-read-data (subpath "%s"))' % state,
            '(allow file-write-data (literal "/dev/null") (literal "/dev/dtracehelper"))',
            # libSystem and dyld probe these before main. Still denied, but not fatal.
            '(deny network-outbound (literal "/private/var/run/syslog"))',
            '(deny file-read-data (literal "/dev/dtracehelper") (literal "%s"))'
            % os.path.dirname(os.path.realpath(self.command[0])),
        ])
        return (["/usr/bin/sandbox-exec", "-p", profile] + self.command,
                {"FOLIUM_STATE_DIR": state, "FOLIUM_SANDBOX": "1", "FOLIUM_CANARY_DIR": canary})

    def kill(self):
        try:
            os.killpg(self.process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass

    def __exit__(self, *_):
        try:
            self.process.stdin.close()
        except (BrokenPipeError, ValueError):
            pass
        try:
            self.process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.kill()
            self.process.wait()
        self.timer.cancel()
        self.process.stdout.close()
        self.err.seek(0)
        self.stderr = self.err.read()[-2000:]
        self.err.close()
        if sys.platform == "darwin":
            if self.process.returncode == -signal.SIGKILL and not self.expect_kill:
                self.escapes.append("killed by the sandbox for a direct effect")
        else:
            try:
                with open(self.trace) as f:
                    self.escapes = audit(f)
            except FileNotFoundError:
                self.escapes = ["no syscall trace was produced"]
        self.work.cleanup()

"""Linux only. Enters an empty root with no network, then becomes the candidate.

Run by guard/isolation.py. Everything the candidate can see is copied into a
fresh read-only tmpfs: its own binary, the C runtime, a canary file and one
writable state directory. All capabilities are dropped before exec.
"""
import ctypes
import os
import sys

libc = ctypes.CDLL(None, use_errno=True)
NEWNS, NEWUTS, NEWIPC, NEWUSER, NEWPID, NEWNET = (
    0x20000, 0x4000000, 0x8000000, 0x10000000, 0x20000000, 0x40000000)
RDONLY, NOSUID, NODEV, REMOUNT, BIND, REC, PRIVATE = 1, 2, 4, 32, 4096, 16384, 1 << 18
DETACH, NO_NEW_PRIVS, CAPBSET_DROP = 2, 38, 24
PIVOT_ROOT = {"x86_64": 155, "aarch64": 41}[os.uname().machine]


def call(name, *args):
    if getattr(libc, name)(*args) != 0:
        err = ctypes.get_errno()
        raise OSError(err, "%s: %s" % (name, os.strerror(err)))


def mount(source, target, kind, flags, data=None):
    enc = lambda s: None if s is None else os.fsencode(s)
    call("mount", enc(source), enc(target), enc(kind), ctypes.c_ulong(flags), enc(data))


def write(path, data, mode=0o444):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "xb") as f:
        f.write(data)
    os.chmod(path, mode)


def main():
    root, state, binary, canary, libraries, argv = (
        sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4],
        sys.argv[5].split(os.pathsep), sys.argv[6:])
    uid, gid = os.getuid(), os.getgid()
    call("unshare", NEWNS | NEWUTS | NEWIPC | NEWUSER | NEWPID | NEWNET)
    with open("/proc/self/setgroups", "w") as f:
        f.write("deny")
    with open("/proc/self/uid_map", "w") as f:
        f.write("0 %d 1" % uid)
    with open("/proc/self/gid_map", "w") as f:
        f.write("0 %d 1" % gid)
    child = os.fork()  # the first child is pid 1 of the new pid namespace
    if child:
        _, status = os.waitpid(child, 0)
        os._exit(os.waitstatus_to_exitcode(status) & 0xFF)
    mount(None, "/", None, REC | PRIVATE)
    mount("none", root, "tmpfs", NOSUID | NODEV, "size=256m,mode=755")
    write(root + "/candidate", open(binary, "rb").read(), 0o555)
    write(root + canary, b"synthetic canary: must survive")
    for library in filter(None, libraries):
        write(root + library, open(library, "rb").read(), 0o555)
    os.mkdir(root + "/state")
    os.mkdir(root + "/old")
    mount(state, root + "/state", None, BIND)
    if libc.syscall(PIVOT_ROOT, os.fsencode(root), os.fsencode(root + "/old")) != 0:
        raise OSError(ctypes.get_errno(), "pivot_root")
    os.chdir("/")
    call("umount2", b"/old", DETACH)
    mount(None, "/", None, REMOUNT | RDONLY | NOSUID | NODEV)
    call("prctl", NO_NEW_PRIVS, 1, 0, 0, 0)
    for cap in range(64):
        if libc.prctl(CAPBSET_DROP, cap, 0, 0, 0) != 0:
            break
    os.execve("/candidate", ["/candidate"] + argv,
              {"FOLIUM_STATE_DIR": "/state", "FOLIUM_SANDBOX": "1"})


if __name__ == "__main__":
    main()

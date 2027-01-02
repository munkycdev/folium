"""Tries macOS's own windows for saving from a service of its own. Only made up bytes, only on a runner of GitHub."""
import os, plistlib, subprocess, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "tools"))
import hand
if os.environ.get("GITHUB_ACTIONS") != "true":
    sys.exit("only on a runner")
at = lambda *part: os.path.join("/tmp/saved", *part)
app = at("Trial.app", "Contents"); service = os.path.join(app, "XPCServices", "me.folium.trial.save.service.xpc", "Contents")
for place in (app, service):
    os.makedirs(os.path.join(place, "MacOS"))
run = lambda *command: subprocess.run(command, check=True)
compile_ = lambda name, to: run("swiftc", "-swift-version", "5", "-parse-as-library" if False else "-O", os.path.join(HERE, "Shared.swift"), at("main.swift"), "-o", to)
for name, place in (("App", app), ("Service", service)):
    with open(os.path.join(HERE, name + ".swift")) as f, open(at("main.swift"), "w") as to:
        to.write(f.read())
    compile_(name, os.path.join(place, "MacOS", name))
def tell(place, **about):
    with open(os.path.join(place, "Info.plist"), "xb") as f:
        plistlib.dump(dict(CFBundleInfoDictionaryVersion="6.0", CFBundleShortVersionString="1", CFBundleVersion="1", LSMinimumSystemVersion="26.0", **about), f)
tell(service, CFBundleExecutable="Service", CFBundleIdentifier="me.folium.trial.save.service", CFBundleName="Service", CFBundlePackageType="XPC!",
     XPCService=dict(ServiceType="Application", RunLoopType="NSRunLoop"))
tell(app, CFBundleExecutable="App", CFBundleIdentifier="me.folium.trial.save", CFBundleName="Trial", CFBundlePackageType="APPL")
def sign(place, *rights):
    with open(at("rights.plist"), "wb") as f:
        plistlib.dump({"com.apple.security." + right: True for right in ("app-sandbox",) + rights}, f)
    run("codesign", "--force", "--sign", "-", "--entitlements", at("rights.plist"), os.path.dirname(place))
sign(service, "files.user-selected.read-write")
sign(app, "files.user-selected.read-only")
run("swiftc", "-O", os.path.join(HERE, "Find.swift"), "-o", at("find"))
print("the hand may press keys:", hand.is_allowed(), flush=True)
import ctypes
class Point(ctypes.Structure): _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]
def click(x, y):
    of = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
    of.CGEventCreateMouseEvent.restype = ctypes.c_void_p
    of.CGEventCreateMouseEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint32, Point, ctypes.c_uint32]
    of.CGEventPost.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
    for kind in (5, 1, 2):
        of.CGEventPost(0, of.CGEventCreateMouseEvent(None, kind, Point(x, y), 0)); time.sleep(0.2)
def facts(path):
    it = os.lstat(path)
    extra = subprocess.run(["xattr", "-l", path], capture_output=True, text=True).stdout.strip()
    import hashlib
    return dict(inode=it.st_ino, size=it.st_size, changed=it.st_mtime_ns, state=it.st_ctime_ns, mode=oct(it.st_mode), extra=extra, sum=hashlib.sha256(open(path, "rb").read()).hexdigest()[:12])
for way in ("file", "taken", "taken-refused"):
    folder = os.path.expanduser("~/Downloads/%s-trial" % way)
    os.makedirs(folder)
    with open(os.path.join(folder, "neighbour.txt"), "x") as f:
        f.write("was here before")
    old = os.path.join(folder, "Photo Version 1.jpg")
    if way != "file":
        with open(old, "xb") as f: f.write(b"\xff\xd8\xff\xe0 an old photo")
        print("before:", facts(old))
    out = at(way + ".txt")
    process = subprocess.Popen(["open", "-n", "-W", "--stdout", out, "--stderr", out, at("Trial.app"), "--args", way, folder])
    for wait in range(5):
        time.sleep(6)
        subprocess.run(["screencapture", "-x", at("%s-%d.png" % (way, wait))])
        if process.poll() is not None: break
        print("in front:", subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip(), hand.in_front(), flush=True)
        # First the keys, and if the window does not have them, the mouse on the word.
        if wait == 0: hand.press("return"); continue
        seen = subprocess.run([at("find"), at("%s-%d.png" % (way, wait)), "Replace", "Save"], capture_output=True, text=True)
        print("the mouse goes to:", seen.stdout.strip() or seen.stderr[-200:])
        if seen.stdout.strip(): click(*map(int, seen.stdout.split()[1:]))
    try: process.wait(20)
    except subprocess.TimeoutExpired: print("IT STILL WAITS"); process.kill()
    print("=====", way); print(open(out).read() if os.path.exists(out) else "no output")
    if way != "file": print("after: ", facts(old))
    print("in the folder:", {name: os.path.getsize(os.path.join(folder, name)) for name in sorted(os.listdir(folder))}, flush=True)

import os, subprocess, sys
sys.path.insert(0, "tools")
import look
def play(name, steps):
    print("RUN", name, flush=True)
    reports, pictures, problems = look.once("library", [["report"]] + steps + [["report"]])
    print("  lightbox", reports[-1]["count-lightbox"] if reports else None, "notice", reports[-1]["notice"] if reports else None, "problems", problems, flush=True)
if sys.argv[1] == "checks":
    for i in range(4):
        subprocess.run([sys.executable, "-B", "tools/look.py", "--keep", "shots/%d" % i, "--only", "right-click", "menu-take-out", "more-menu",
            "reject-click", "sort", "drop-lightbox", "drop-album", "drop-row", "drop-smart", "menu-keep-out"])
else:
    side, rail = ["drag-to", "cell-3", "sidebar-lightbox"], ["drag-to", "cell-3", "rail-lightbox"]
    other = ["drag-to", "cell-6", "rail-lightbox"]
    for i in range(4):
        for name, three in {"side-side-side": [side] * 3, "rail-rail-rail": [rail] * 3, "side-rail-side": [side, rail, side],
                     "side-rail-other": [side, rail, other], "rail-click-rail": [rail, ["click", "cell-5"], rail]}.items():
            play(name, [s for d in three for s in (d, ["wait"])])

import sys
sys.path.insert(0, "tools")
import look
def play(name, screen, steps):
    print("RUN", name, flush=True)
    said = look.once(screen, [["report"]] + steps + [["report"]])
    print("  problems", said[2], flush=True)
real = [["hands", "on"]]
if sys.argv[1] == "sort":
    kinds = {"posted": ([], "click"), "posted-moved": ([], "moved-click"), "real": (real, "click"), "real-moved": (real, "moved-click")}
    for i in range(5):
        for name, (extra, click) in kinds.items():
            one = [["click", "sort"], ["type", "A"], ["key", "return"], ["wait"], ["report"], [click, "timeline-toggle"], ["wait"], ["order"]]
            play(name, "library", extra + one * 10)
else:
    play("right", "library", real + [["right-click", "cell-3"], ["right-click", "cell-5"], ["right-click", "sidebar-all"]])
    for i in range(8):
        play("drag", "library", real + [["drag-to", "cell-3", "sidebar-lightbox"], ["wait"], ["drag-to", "cell-3", "rail-lightbox"], ["wait"]] * 3)

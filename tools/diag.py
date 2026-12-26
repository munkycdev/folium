import sys
sys.path.insert(0, "tools")
import look
def play(name, screen, steps):
    print("RUN", name, flush=True)
    said = look.once(screen, [["report"]] + steps + [["report"]])
    print("  problems", said[2], flush=True)
if sys.argv[1] == "sort":
    kinds = {"as-is": ([], "click"), "slow": ([], "slow-click"), "late": ([["pause"]], "click")}
    for i in range(4):
        for name, (extra, click) in kinds.items():
            one = [["click", "sort"], ["type", "A"], ["key", "return"], ["wait"], ["report"]] + extra + [
                [click, "timeline-toggle"], ["wait"], ["order"], ["click", "timeline-toggle"], ["wait"], ["order"]]
            play(name, "library", one * 7)
else:
    for i in range(9):
        play("drag", "library", [["drag-to", "cell-3", "sidebar-lightbox"], ["wait"], ["drag-to", "cell-3", "rail-lightbox"], ["wait"]] * 2)

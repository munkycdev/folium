"""Temporary: run a command for at most N seconds; if it is still there, say what it does."""
import os, subprocess, sys, threading, time
limit, command = int(sys.argv[1]), sys.argv[2:]
os.makedirs("stuck", exist_ok=True)
def show():
    return subprocess.run("date; uptime; vm_stat | head -6; sysctl vm.swapusage; df -h / | tail -1; "
                          "ps -axo pid,ppid,etime,time,rss,state,command -r | cut -c1-200 | head -25",
                          shell=True, capture_output=True, text=True).stdout
def watch():
    while True:
        time.sleep(30); print(show(), file=open("stuck/watch.txt", "a"), flush=True)
threading.Thread(target=watch, daemon=True).start()
p = subprocess.Popen(command)
try:
    code = p.wait(timeout=limit)
except subprocess.TimeoutExpired:
    print("STILL RUNNING after %ds: %s" % (limit, command)); print(show(), flush=True)
    all_ = [l.split(None, 2) for l in subprocess.run(["ps", "-axo", "pid,ppid,command"], capture_output=True, text=True).stdout.splitlines()[1:]]
    mine, grew = {str(p.pid)}, True
    while grew:
        more = {a[0] for a in all_ if a[1] in mine} - mine
        grew = bool(more); mine |= more
    for a in all_:
        if a[0] in mine:
            out = subprocess.run(["sample", a[0], "3"], capture_output=True, text=True, timeout=60).stdout
            print("== sample", a, "\n", out[:12000], flush=True)
    for i in mine: subprocess.run(["kill", "-9", i])
    code = 99
sys.exit(code)

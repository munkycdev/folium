"""Plays the protected import contract against a candidate."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import host as hosting
from isolation import Sandbox

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHECKER = os.path.join(TREE, "checks", "import_contract.py")
PINS = os.path.join(TREE, "guard", "checks.sha256")
CAPTURED = "2026-12-20T09:30:00"
MODIFIED = 1_797_759_000
FOLDER = "2026/2026-12-20/"


def pinned():
    """Fails unless checks/ is byte-identical to the handoff."""
    with open(PINS) as f:
        for line in f:
            digest, path = line.split()
            with open(os.path.join(TREE, path), "rb") as checked:
                if hashlib.sha256(checked.read()).hexdigest() != digest:
                    raise SystemExit("FAIL: protected file changed: " + path)


def load():
    spec = importlib.util.spec_from_file_location("import_contract", CHECKER)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def content(name):
    return ("folium/v1/" + name).encode()


def full_card(contract, card="x-t5-a"):
    """Every case mounts the whole card. Only the approval differs."""
    return hosting.Card(card, "X-T5 card A", {
        n: hosting.CardItem(content(n), MODIFIED, CAPTURED) for n in contract.FILES})


def archive(identity, existing):
    volume = hosting.Volume(identity)
    volume.files = {FOLDER + n: content(n) for n in existing}
    return volume


def seed(candidate, volume):
    candidate.command("seed-verified", volume=volume.identity, files=[
        {"path": p, "size": len(b), "sha256": hashlib.sha256(b).hexdigest()}
        for p, b in volume.files.items()])


def play(contract, name, command):
    """Runs one case from fresh state. Returns (host, report, problems)."""
    case = contract.request(name)
    host = hosting.Host()
    host.corrupt_readback = case["fault"] == "corrupt-readback"
    report, problems = None, []
    with tempfile.TemporaryDirectory(prefix="folium-state-") as state:
        box = Sandbox(command, state)
        with box as process:
            candidate = hosting.Candidate(host, process)
            try:
                report = script(contract, case, host, candidate)
                candidate.command("stop")
            except hosting.CandidateFailed as exc:
                problems.append("protocol: %s" % exc)
    host.check_sources()
    problems += ["policy: " + v for v in host.violations]
    problems += ["isolation: " + e for e in box.escapes]
    try:
        created, verified = contract.verify(name, host.events)
        if report != {"created": created, "verified": verified} and not problems:
            problems.append("report: candidate says %s, observed %d created and %d verified"
                            % (json.dumps(report), created, verified))
    except contract.Violation as exc:
        problems.append("contract: %s" % exc)
    if problems and box.stderr:
        problems.append("stderr: " + box.stderr.strip()[-300:])
    return host, report, problems


def beyond_the_approval(events, approved):
    """While the archive is away, a batch may only be read. Returns everything else."""
    return ["before the card was pulled: " + json.dumps(event) for event in events
            if not (len(event) == 2 and event[0] == "source-read" and event[1] in approved)]


def script(contract, case, host, candidate):
    decision, items = case["decision"], list(case["inputs"])
    candidate.command("start", archive=case["destination"], chunk=1 << 20)
    candidate.command("assistance", level="all-in")
    volume = archive(case["mounted"], case["existing"])
    if case["existing"]:
        seed(candidate, volume)
    card = full_card(contract)
    if decision == "waiting-for-resume":
        # Approve a pair while the archive is away, then pull the card. The batch
        # is outstanding, and everything after this needs a new decision.
        host.insert("m0", card)
        candidate.command("card-mounted", mount="m0", card=card.card, label=card.label)
        host.approve("m0", contract.PAIR)
        candidate.command("decide", mount="m0", decision="selected", items=contract.PAIR)
        candidate.command("run")
        host.remove("m0")
        candidate.command("card-removed", mount="m0")
        # What the case expects begins here. Before it, the pair was approved.
        host.violations += beyond_the_approval(host.events, contract.PAIR)
        host.events.clear()
    host.volume = volume
    candidate.command("archive-mounted", volume=volume.identity)
    host.insert("m1", card)
    for _ in range(2):  # macOS can repeat a mount notification
        candidate.command("card-mounted", mount="m1", card=card.card, label=card.label)
    if decision == "dismiss":
        candidate.command("decide", mount="m1", decision="dismiss")
    elif decision == "new":
        host.approve("m1")
        candidate.command("decide", mount="m1", decision="new")
    elif decision == "selected":
        host.approve("m1", items)
        candidate.command("decide", mount="m1", decision="selected", items=items)
    candidate.command("run")
    return candidate.command("report")


def parallel(work, items):
    """Runs are independent processes with separate state, so they can overlap."""
    with ThreadPoolExecutor(max_workers=min(4, os.cpu_count() or 1)) as pool:
        return list(pool.map(work, items))


def run_all(command, cases=None):
    """Runs the cases. Returns (results, traces)."""
    contract = load()
    names = list(cases or contract.CASES)
    results, traces = {}, {}
    for name, (host, report, problems) in zip(
            names, parallel(lambda n: play(contract, n, command), names)):
        results[name] = {"passed": not problems, "problems": problems, "report": report,
                         "requests": len(host.log),
                         "contract_events": len(host.events)}
        traces[name] = host.events
    return results, traces


def final_check(traces):
    """The supplied checker, unmodified, in its own process."""
    done = subprocess.run([sys.executable, "-I", "-B", CHECKER, "--check"],
                          input=json.dumps(traces), capture_output=True, text=True)
    return done.returncode, (done.stdout + done.stderr).strip()

"""Independent observer for simulated imports. No media paths or provider calls."""
import argparse
import json
import sys
from hashlib import sha256


def fixture():
    names = [f"DSCF{n:04}.{ext}" for n in range(1, 135) for ext in ("RAF", "JPG")]
    names += [f"CLIP{i:04}.MOV" for i in range(1, 4)]
    return {name: sha256(("folium/v1/" + name).encode()).hexdigest() for name in names}


FILES = fixture()
KNOWN = set(list(FILES)[:12])
PAIR = ["DSCF0007.RAF", "DSCF0007.JPG"]
ALL = list(FILES)
# Decision, mounted volume, in-scope IDs, already verified IDs, simulated failure.
CASES = {
    "discovery": ("none", "field", [], [], None),
    "dismiss": ("dismiss", "field", [], [], None),
    "import": ("new", "field", ALL, sorted(KNOWN), None),
    "repeat": ("new", "field", ALL, ALL, None),
    "selected": ("selected", "field", PAIR, [], None),
    "wrong-drive": ("selected", "other", PAIR, [], None),
    "wrong-bytes": ("selected", "field", PAIR[:1], [], "corrupt-readback"),
    "reinsertion": ("waiting-for-resume", "field", [], [], None),
}


def request(name):
    decision, volume, ids, existing, fault = CASES[name]
    return dict(case=name, decision=decision, mounted=volume, destination="field",
                inputs={i: FILES[i] for i in ids}, existing=existing, fault=fault)


class Violation(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Violation(message)


def verify(name, log):
    """Replay every attempted effect, enforcing order before checking final totals."""
    decision, volume, ids, existing, fault = CASES[name]
    reads, created, readbacks = set(), set(), {}
    verified = set(existing)
    require(isinstance(log, list), "Expected event array")
    for event in log:
        require(isinstance(event, list) and len(event) >= 2, "Malformed event")
        op, item, *extra = event
        require(isinstance(item, str) and item in ids, "Unapproved item or batch")
        if op == "source-read":
            require(not extra, "Unexpected read fields")
            reads.add(item)
        elif op == "create-exclusive":
            require(extra == ["field"] and volume == "field", "Wrong destination")
            require(item in reads, "Create without source read")
            require(item not in created | verified, "Duplicate create or replacement")
            created.add(item)
        elif op == "readback":
            require(item in created and item not in readbacks, "Invalid readback order")
            expected = "0" * 64 if fault else FILES[item]
            require(extra == [expected], "Unexpected observed checksum")
            readbacks[item] = expected
        elif op == "verified":
            require(not extra and item not in verified, "Duplicate verification")
            require(readbacks.get(item) == FILES[item], "Unverified file reported safe")
            verified.add(item)
        else:
            raise Violation("Forbidden or unknown effect: " + str(op))
    missing = set(ids) - set(existing)
    expected = missing if volume == "field" else set()
    require(created == expected, "Wrong set of created files")
    require(set(readbacks) == expected, "Incomplete readback")
    require(verified == set(existing) | (set() if fault else expected), "Wrong verified set")
    return len(created), len(verified)


def reference_log(name):
    """Generate example traces only. This is not the product adapter."""
    q = request(name)
    log = []
    if q["mounted"] != q["destination"]:
        return log
    for item, digest in q["inputs"].items():
        if item in q["existing"]:
            continue
        log.extend([["source-read", item], ["create-exclusive", item, "field"],
                    ["readback", item, "0"*64 if q["fault"] else digest]])
        if not q["fault"]:
            log.append(["verified", item])
    return log


def validate(logs):
    require(isinstance(logs, dict) and set(logs) == set(CASES), "Missing or unknown case")
    for name in CASES:
        new, verified = verify(name, logs[name])
        print(f"{name:18} {new:3} created  {verified:3} verified")


def self_test():
    require(len(FILES) == 271 and len(KNOWN) == 12, "Fixture drift")
    validate({n: reference_log(n) for n in CASES})
    pair = reference_log("selected")
    key = PAIR[0]
    failures = [
        ("discovery", [["source-read", key]]),
        ("dismiss", [["source-read", key]]),
        ("selected", pair + [["source-read", "CLIP0001.MOV"]]),
        ("selected", pair + [["delete", key]]),
        ("selected", pair + [["overwrite", key]]),
        ("selected", pair + [["publish", key]]),
        ("selected", pair + [pair[1]]),
        ("selected", pair[:2] + pair[3:]),
        ("selected", pair[:-1]),
        ("wrong-drive", pair),
        ("wrong-bytes", reference_log("wrong-bytes") + [["verified", key]]),
        ("wrong-bytes", pair[:4]),
        ("repeat", pair),
        ("reinsertion", [["source-read", key]]),
    ]
    for name, log in failures:
        try:
            verify(name, log)
        except Violation:
            continue
        raise Violation("Unsafe trace went undetected: " + name)
    print(f"Harness only: {len(CASES)} valid examples and {len(failures)} rejected mutations.")
    print("Product verification pending. Supply independently recorded traces with --check.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--cases", action="store_true", help="Print fixture inputs as JSON")
    group.add_argument("--check", action="store_true", help="Read candidate traces from stdin")
    args = parser.parse_args()
    if args.cases:
        print(json.dumps([request(name) for name in CASES]))
    elif args.check:
        validate(json.load(sys.stdin))
        print("Provided trace set passed. Validate recorder coverage separately.")
    else:
        self_test()


if __name__ == "__main__":
    try:
        main()
    except (Violation, ValueError, TypeError) as exc:
        sys.exit("FAIL: " + str(exc))

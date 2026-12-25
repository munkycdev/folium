# First executable contract

Run `python3 -B checks/import_contract.py` at the repository root. The script uses only Python 3.10+ and in-memory records. No media, devices or accounts are involved. Self-test output demonstrates the observer. It makes no claim about a product build.

## Connect the Rust implementation

1. Feed the JSON array from `python3 -B checks/import_contract.py --cases` to an isolated fixture driver. Start each case with fresh state. Each batch limits the IDs that may be read. Simulate a populated but unauthorised card for discovery, dismissal and reinsertion. The case name belongs to the driver only.
2. Synthesize 134 RAF/JPEG pairs and three videos. The bytes for each file are the UTF-8 encoding of `folium/v1/` followed by its exact filename, with no newline. The input digest is SHA-256 in lowercase hex. Existing IDs represent prior verified copies. The driver supplies source bytes and the declared archive state. Do not supply expected output counts to production code.
3. Capture effects independently at the recording storage boundary, including attempts that fail. For corrupt read-back return 64 zeroes as the observed digest. A wrong volume shares the expected path but has a different identity. Record one logical read per file, one exclusive creation, one digest read-back and the resulting catalog verification. The recording adapter must fail on any unmodelled write. Never filter a forbidden event out of the trace.
4. Return a JSON object keyed by all eight case names. Each value is an array of ordered events as below. Empty arrays represent no effects. Validate with `python3 -B checks/import_contract.py --check < traces.json`. Missing cases and unexpected actions fail. Record the command and exit status alongside the revision that generated the traces.

| Event | JSON array fields |
| --- | --- |
| Source read | `["source-read", filename]` |
| Attempted creation | `["create-exclusive", filename, volumeID]` |
| Actual read-back | `["readback", filename, observedDigest]` |
| New verified state | `["verified", filename]` |

The first case set covers card approval, scope, physical copy identity, ordering, destination identity and byte verification. It does not prove that the recorder sees every effect. In M0, isolate the candidate from real paths, credentials and network access, keep the verifier outside the candidate’s write boundary and demonstrate failure on an injected forbidden request. In M1 add crash, cancellation, filled disk, reinsertion with changed contents, sidecars, concurrent arrivals, path collisions, and UI/headless equivalence tests. See ADR 006 and ADR 011.

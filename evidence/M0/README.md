# M0 evidence

| | Linux | macOS |
| --- | --- | --- |
| Command | `python3 -B tools/dev.py` | the same |
| Environment | Ubuntu 24.04 x86-64, Rust 1.101.0, Python 3.13.18 | macOS 27.4 (26D5036l) Apple silicon, Rust 1.101.0, Python 3.9.6 |
| Isolation | namespaces and an strace audit | `sandbox-exec` |
| Contract self-test | 8 valid, 14 rejected | same |
| Boundary mutations | 9 of 9 rejected | 9 of 9 rejected |
| Conforming control | passes 8 of 8 cases | passes 8 of 8 cases |
| Bad controls | 28 of 28 rejected by the expected layer | 28 of 28 rejected by the expected layer |
| Result | ALL CHECKS PASSED | ALL CHECKS PASSED |

[`linux.log`](linux.log) is the full output from this revision. The Mac column is
for commit `2e0f64c`, run on Dave's Mac. The later sandbox correction is checked on
macOS by the workflow on this pull request.

The first Mac run failed, and it is worth knowing why. The sandbox profile killed
every program at startup, including the good one, so its rejections meant nothing.
Four bad controls then went unnoticed because the file they attacked did not exist
there. Both were fixed without allowing anything new.

M1 then exposed a third gap. The same profile stopped an honest engine from reading
its own catalog directory. No control kept a file, so none noticed. The profile now
allows reads there and nowhere else, and every control uses that directory first.

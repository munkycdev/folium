# M1 evidence

All inputs are synthetic. No real card, drive or photo was used.

| Check | Linux | macOS |
| --- | --- | --- |
| `tools/dev.py` | all passed, commit `d2cc068` | all passed, commit `d2cc068`, in 42 s |
| Contract, 8 cases, isolated product | 8 pass | 8 pass |
| Scenarios | 21 pass | 21 pass |
| `tools/app.py`, view model and contract through Swift | 8 tests and all 8 cases pass | 8 tests and all 8 cases pass |
| SwiftUI app | cannot be built there | builds cleanly |
| Each screen | not applicable | drawn and read, with the limits below |

The Mac is Dave's MacBook Air (Apple M5, macOS 27.4). After that commit only
documents changed. The workflow on pull request 2 also passes on both platforms.

Linux logs: [all checks](linux-dev.log), [Swift](linux-app.log) and
[the first M0 guard](linux-trusted.log).

## Judged by the guard from before M1

`guard/trusted.py d4103a0` ran the product under the guard as it stood before any M1
work. All 8 cases pass. It then exits with an error, as it should, because
`guard/isolation.py` has changed since. That change affects macOS only and is
described in [the M0 review](../../docs/reviews/M0.md).

## Can the scenarios fail?

The engine was broken in 13 ways, one at a time.

| Fault | Contract | Scenarios |
| --- | --- | --- |
| Does not check the drive again after an interruption | missed | caught |
| Accepts a file that changed after approval | missed | caught |
| Ignores a different second read of the card | missed | caught |
| Trusts what it wrote without reading it back | caught | caught |
| Treats any same-named file as the same photo | missed | caught |
| Never recognises an identical file already there | missed | caught |
| Accepts any drive | caught | caught |
| Keeps permission after Cancel | missed | caught |
| Keeps permission after the card is reinserted | missed | caught, by never finishing |
| Loses track of an interrupted write | missed | caught |
| Ignores a full drive | missed | caught |
| Imports files added after approval | caught | caught |
| Keeps reading after an unannounced card swap | missed | caught |

## Screens and keyboard on Dave's Mac

The Mac was locked overnight, so real screenshots and key presses were not possible.
A temporary copy of the app drew its own windows instead. In all eight states the
text was readable, nothing was clipped, and the state matched its name. Four
messages were confusing and have been reworded since.

These still need an unlocked Mac:

- **The Import menu may not refresh.** With the app inactive, its items stayed
  disabled after a card arrived, so Command-I did nothing. The button works. This is
  either a defect or an effect of the lock.
- **Return doing nothing on the card prompt.** It did nothing in the test, but an
  inactive window might ignore it anyway. No button is bound to it in the code.
- Button colours, the picker sheet in place, and VoiceOver.

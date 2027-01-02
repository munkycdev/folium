# The guard

`checks/` is Dave's protected contract. `guard/` is the machinery that applies it
to a compiled candidate without trusting anything the candidate says. A Claude
that did not write a change to either directory checks it. If it allows something new,
Dave is asked first, in one plain question.

| Part | Job |
| --- | --- |
| `host.py`, [`PROTOCOL.md`](PROTOCOL.md) | Owns all synthetic media. Records each request before answering it. |
| `isolation.py`, `launcher.py` | Runs the candidate with no files, network or child processes, and reports direct attempts. |
| `contract.py` | Plays the eight contract cases and sends the recorded trace to `checks/import_contract.py`, unmodified. |
| `verify.py` | Judges a product, and proves the guard with deliberately bad candidates (`--controls`). |
| `boundaries.py`, `boundaries.json` | Limits what each crate may depend on or call. `--self-test` breaks each rule. |
| `trusted.py` | Runs all of this from an earlier revision against the current tree. |

Run everything with `python3 -B tools/dev.py`. Judge the tree with an earlier guard
using `python3 -B guard/trusted.py REVISION --product target/debug/folium-headless`.

## How a pass is decided

A run passes only if all of these hold:

1. `checks/import_contract.py` accepts the trace the **host** recorded.
2. The host saw nothing outside that vocabulary, such as a listing before approval.
3. The operating system saw no direct file, network or process activity.
4. The totals the candidate would show the user match what the host observed.

## Known limits

- **`boundaries.py` reads the source and proves nothing about what a program does.** For the way online it lists
  the frameworks that may be imported and refuses the known names, addresses that are not a file's, and reading
  from any address but in three known places. `MapTiler.swift` is the one file that may go online. It and its test are kept by their checksums in `boundaries.json`. To change it: change the file, put the new checksums there,
  and have a Claude that did not write it check both. Another host needs Dave's yes. The same holds for `Site.swift`, which goes online
  to `folium.munkyc.dev` only, for `SiteForms.swift` with the five things that can be asked there, and for their test (ADR 030). In the installed app only the
  two services with these files can go online (ADR 028 and 030), and the part that shows the map, whose page may ask nobody (ADR 033). `boundaries.py` says which program of the bundle has which rights, `tools/bundle.py` signs by that and compares the result,
  and `Package.swift`, which says what each is built from, is kept by its checksum.
- **One file may show a picture to the AI built into macOS** (`Suggesting.swift`, ADR 034). Dave agreed on 1 January 2027, "from
  now on": the model on this Mac, never the one on Apple's servers, also with the photos in folders that Dave picks. The
  file is kept by its checksum and is looked through like every other one. No file may name the class that asks Apple's
  servers, and the right that macOS wants for it is not among those of the bundle. `Plug.swift`, which asks whether the Mac is
  plugged in, is kept in the same way. Any part of the app may hand a picture to the first file, and nothing but the picture. That the model of macOS itself keeps the picture on the Mac is Apple's word.
- **One file looks for faces, in a program of its own** (`FoliumFaces/main.swift`, ADR 045). Dave agreed on
  2 January 2027, "from now on". It alone may name the framework MediaIntelligence, and the guard keeps it by its checksum.
  Because macOS takes only files for that, it may write a small picture into its own temporary folder and take that one away
  again, make the folder for the collection of macOS, leave it out of backups, and empty it when Folium asks for that. Its rights
  are the sandbox and nothing else, so it reaches no photo. No second file may lie beside it, and the calls that take pictures
  out of a collection stay refused everywhere.
- **One file of the app makes a new file, in a program of its own** (`FoliumSave/main.swift`, ADR 039). Dave agreed on
  2 January 2027, "from now on, one file at a time": where somebody has just picked a place in macOS's window for saving, and never
  over something that is there. The file is kept by its checksum and looked through like every other one, but for the three words
  it needs to show that window and make a file. Its program alone has the right to write where somebody picks.
- **One file may ask macOS's list of word meanings** (`WordMeanings.swift`, ADR 043). Dave agreed on 2 January 2027, "from now on".
  It gets single words and gives back how near they are. It is kept by its checksum and looked through like every other file. No
  file may name what the same framework has for loading, fetching or writing models.
- **One crate makes new files outside of Folium's own folder** (`folium-export`, ADR 026). Dave agreed on
  27 December 2026: new JPEGs only, in a folder that was just picked, never on the archive drive or at a source.
  Its source is kept by its checksum in `boundaries.json`. Everywhere else `boundaries.py` refuses the known ways
  to make a file, but for the finished pictures and recovery points in Folium's own folder and for named tests. To change that crate: change it, put the new checksum there, and have a Claude that did not
  write it check both.
- **One crate opens real photos, and only to read them** (`folium-reader`, ADR 024). It takes a disk image that macOS
  keeps read-only and nothing else. Its source is kept by its checksum in `boundaries.json`. Everywhere else in the
  product `boundaries.py` refuses the known ways to open a file, but for the finished pictures in Folium's own folder
  and what an export has just made. To change that crate: change it, put the new checksum there, and have a Claude
  that did not write it check both.
- **An approved card listing has no contract event.** The contract only knows four
  events. Approved listings stay in the host's own log. An unapproved listing is
  put in the trace, so the contract rejects it.
- **Looking into a file from the picker has no contract event either.** ADR 006 lets an
  open picker read what the selection needs. `source-peek` stays in the host's own log and
  works only while the scenario has a picker open for that card. It approves no import:
  copying still needs `source-open`. Without an open picker the contract sees a read and
  rejects it.
- **`reinsertion` counts from the pull on.** An approved card may be read while the archive
  is away, so that its photos can be seen (ADR 018, part 3; Dave agreed on 26 December 2026).
  The case approves two files, pulls the card and puts it back. `contract.py` judges what
  came before the pull by itself: only those two files, and only reading. The contract gets
  everything after it, and still expects that nothing is read without a new answer.
- **Looking at the drive has no contract event either.** `archive-list` and
  `archive-read` stay in the host's own log. They only read, and only from the drive.
  A new copy still needs `archive-readback`, because the contract accepts nothing else
  as its proof.
- **Two moves are allowed, because Dave confirmed them on 26 December 2026** (AGENTS.md, ADR 020).
  `archive-move` is in the trace, so an import that causes one fails the contract. What a move
  needs is judged by the host. A picture can be set aside only for an older or equally old
  one that was read right before. `verify.py` tries every way that we could think of, and expects
  that only the approved moves happen.
- **macOS names no culprit.** There the sandbox kills a candidate that goes around
  the protocol. The run fails, but the message does not say which call it made.
  A direct attempt on a path that does not exist, or replacing the process with
  another program, is blocked there without being reported. So are three startup
  probes: the system log socket, `/dev/dtracehelper` and the program's own folder.
  Linux reports all of these except the probes, which it does not make.
- **The agent can still edit the guard.** `trusted.py` makes such edits visible and
  irrelevant to the result. It becomes enforcement only when Dave requires the
  check on a protected branch. A pull request can also change
  `.buildkite/`, which starts it, so look at both. The first step there is in the settings of the pipeline.
  `.github/workflows/checks.yml` repeats the checks on a Mac after a merge and each night.
- **The candidate is a test driver** around the engine. A later platform adapter,
  such as the one that writes to a real drive, needs its own evidence.

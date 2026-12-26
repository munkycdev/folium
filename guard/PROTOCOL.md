# Guard protocol

The host (`guard/host.py`, trusted) starts one candidate process per run. The
candidate gets no files, network or child processes. It has standard input and
output, and one state directory (`FOLIUM_STATE_DIR`) for its catalog. Every
message is one JSON object per line. File bytes are lowercase hex.

The host sends a **command**. While handling it the candidate may send any number
of **requests**, each answered before the next. It finishes with `{"done": …}`.

## Commands (host to candidate)

| `cmd` | Fields | Meaning |
| --- | --- | --- |
| `start` | `archive`, `chunk` | Open the catalog. `archive` is the designated volume identity, `chunk` the transfer size in bytes. |
| `seed-verified` | `volume`, `files[{path,size,sha256}]` | Copies already verified on the archive. |
| `archive-mounted`, `archive-unmounted` | `volume` when mounted | A mount notification. |
| `card-mounted`, `card-removed` | `mount`, and `card`, `label` when mounted | Mount information only. |
| `assistance` | `level` | `off` to `all-in`. |
| `pick`, `pick-cancel` | `mount` | Open or close the on-demand picker. `pick` returns `{"items": […]}`. |
| `decide` | `mount`, `decision`, `items` when selected | `dismiss`, `new`, `selected` or `resume`. |
| `cancel` | `mount` | Revoke the current approval. |
| `run` | `steps` optional | Work until idle, or for at most `steps` engine steps. |
| `report` | | Returns `{"created": n, "verified": n}` as the user would see it. |
| `stop` | | Exit cleanly. |

## Requests (candidate to host)

Replies are `{"ok": …}` or `{"err": code}`.

| `op` | Fields | Contract event |
| --- | --- | --- |
| `source-list` | `mount` | None while approved. Recorded as a violation otherwise. |
| `source-open` | `mount`, `item` | `source-read` |
| `source-peek` | `mount`, `item` | None while the picker for this card is open. Kept in the host's log. Otherwise `source-read` and a violation |
| `source-read`, `source-close` | `handle`, `offset`, `len` | Part of the open read. It ends with the approval, or with the picker |
| `archive-volume`, `archive-free` | | None (mount information) |
| `archive-create` | `volume`, `path` | `create-exclusive`, with the volume that is **actually** mounted |
| `archive-append`, `archive-finish` | `handle`, `data` | Part of the creation |
| `archive-readback` | `volume`, `path` | `readback`, with the digest the host computed |
| `archive-list` | `volume`, `after` or null, `limit` | None. Returns `[{path, size, modified}]` or `{path, problem}`, in the order of the bytes of the path. Kept in the host's log |
| `archive-read` | `volume`, `path`, `offset`, `len` | None. Returns part of a file. Kept in the host's log |
| `catalog-verified` | `item` | `verified` |

`archive-finish` returns the `size` and `modified` of the new file.

Any other `op` is recorded under its own name, refused, and fails the run. There
is deliberately no request that deletes, moves, replaces or truncates.

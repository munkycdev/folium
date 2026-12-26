# M2 evidence

All inputs are synthetic. `tools/dev.py` passed on Linux before the window was added
([log](linux-dev.log)). GitHub runs it on Linux and macOS for every push.

The app's tests and drawn screens run on GitHub's Mac. The first drawing showed a grid
that used a third of its space, a sidebar out of line, and missing thumbnails. All three
are fixed.

## One million captures

1.9 million files in a 1.26 GB catalog. Median of five runs.

| Query | MacBook Air M5 | Linux container |
| --- | --- | --- |
| Open the catalog | 0.5 ms | 1.0 ms |
| First page of 200 | 0.3 ms | 0.7 ms |
| Jump to a date | 0.3 ms | 0.8 ms |
| Search one file name | 0.9 ms | 2.6 ms |
| Search a name most files share | 1.0 ms | 3.0 ms |
| Files missing from the archive | 2.9 ms | 5.1 ms |
| Date strip by month | 184 ms | 277 ms |
| Date strip by day | 181 ms | 280 ms |
| Archive coverage | 3.6 ms | 6.6 ms |
| Files with one location | 1.0 s | 2.4 s |
| Save and check a recovery point, one run | 11 s | 21 s |
| Restore and open it, one run | 18 s | 30 s |

```powershell
cargo run --release -p folium-catalog --features synthetic --example scale -- 1000000
```

Conditions on the Mac: macOS 27.4, on battery, nothing else heavy running, commit
`30e2776`. The catalog had just been written, so these are not cold-start times. The
inventory tables were added after this run.

## Faults the tests catch

| Fault | Result |
| --- | --- |
| A failed listing counts as the end of the drive | caught |
| An empty mount folder is believed | caught |
| A folder that cannot be opened makes its files missing | caught |
| A partial copy is taken for a photo | caught |
| Changed content is trusted because the name matches | caught |
| A file that shrinks while read is accepted | missed at first, test added |
| A recovery point's contents are not compared | caught |
| Restore writes into an existing empty file | missed at first, test added |
| No recovery point before a schema change | caught |
| A copy that is no longer verified still counts as safe | caught |
| A rescan overrides an answer about a pair | caught |

# M3 evidence, synthetic part

All inputs are synthetic. The scenarios are in
[`crates/folium-headless/tests/sources.rs`](../../crates/folium-headless/tests/sources.rs).

```powershell
cargo test -p folium-headless --test sources
```

| ADR 006 first test | Scenario |
| --- | --- |
| 1. Two imports of the example card, a restart, and the same files on OneDrive | `a_card_and_onedrive_bring_the_same_shoot_at_once` |
| 2. Both devices removed, wrong drive returned | M1's host scenarios, and the interruption sweep below |
| 3. The union of all sources, with one copy of identical content | `the_archive_becomes_the_union_of_all_sources` |
| 4. A skipped Takeout part, an interrupted OneDrive listing, a partial Apple export | `gaps_stay_visible_until_they_are_filled` |
| 5. Removal, full disk, collision, changed file, failed checksum | `a_removal_only_marks_that_copy_unavailable`, `a_changed_file_is_a_new_file_beside_the_old_one`, `a_collision_a_full_drive_and_a_bad_copy_keep_every_byte` |
| ADR 002, a still without its motion | `a_still_knows_that_its_motion_is_missing` |
| Interruption at every step, in four ways | `any_interruption_recovers_without_loss_or_repetition` |

In test 1, 12 of 271 files are on the drive beforehand. A restart can leave one partial
file, which is kept and not counted. The second pass writes nothing.

## Faults the tests catch

| Fault | Result |
| --- | --- |
| A removal is ignored | caught |
| An unfinished listing makes files disappear | caught |
| An export's silence makes files disappear | missed at first, test added |
| An empty listing is believed | caught |
| A preview is queued as the original | caught |
| A renamed file is fetched again | caught |
| A file that returned stays failed | caught |
| An old version stays in the queue | missed at first, test added |
| The place in the listing is not stored | caught |
| A lost connection fails the file under way | caught |
| Live Photo parts are not joined | caught |
| Missing motion is hidden | caught |
| Matching identifiers do not join a still and its motion | caught |
| A still does not report that its motion is nowhere | caught |
| A disconnected source is still followed | missed at first, test added |
| A card is accepted as a source | caught |
| A source is accepted as a card | caught |
| The backlog goes before an approved card | caught |
| A full drive is ignored | caught |
| Identical content is stored again | caught |
| A file that changed since it was listed is accepted | caught |

One more fault changed nothing that could be observed. The code it touched was
unnecessary, so I removed it.

# M4 evidence, without map or models

All inputs are synthetic.

```powershell
cargo test -p folium-domain rules
cargo test -p folium-catalog collections
```

| ADR 005 acceptance check | Test |
| --- | --- |
| Save a discovery, inspect its rule, and see a new match join once | `a_discovery_is_saved_or_dismissed`, and `aSuggestionIsSavedInOneAction` in the app |
| Include a non-match, exclude a match, edit the rule, restart, undo each | `the_photographers_word_outlives_the_rule` |
| A dismissed suggestion does not resurface on the same evidence | `a_discovery_is_saved_or_dismissed` |
| A RAW and JPEG pair where only the JPEG is archived | `a_pair_with_a_missing_raw_is_still_a_gap` |
| What is not known is reported and not counted as "no" | `not_knowing_is_neither_yes_nor_no`, for camera data. People and pets do not exist yet |
| Places, pet identity, people filters | not built |

`the_catalog_and_the_rules_agree` compares 1,500 random rules on 150 random photos
between plain Rust and SQL, in the two forms that the catalog uses.

## One million photos

Linux container, median of repeated runs. Not measured on a Mac.

| Query | Time |
| --- | --- |
| First page of any rule | 1 to 3 ms |
| Count: one week of every year, 19,000 photos | 0.2 s |
| Count: RAW, high ISO, in one week, 7,000 photos | 0.3 s |
| Count: one camera, 617,000 photos | 2.0 s |
| Count: not one camera, 333,000 photos | 2.0 s |
| Everything in Explore | 4.9 s |

The container varies. The date strip took 0.27 to 0.40 s in this run and 0.28 s in M2's.

```powershell
cargo run --release -p folium-catalog --features synthetic --example scale -- 1000000
```

## Faults the tests catch

| Fault | Result |
| --- | --- |
| A missing camera counts as another camera | caught |
| The same in SQL | caught |
| A sidecar without a camera leaves a photo undecided | caught |
| Conditions side by side are met by different files | caught |
| 'none of these' asks for one file only | caught |
| An unknown file hides behind a known one | caught |
| The one-pass form loses 'not known' | caught |
| December to January finds nothing | caught |
| The last hour is included | caught |
| The first moment that is too late is included | missed at first, test added |
| A photo without a date fails a date rule | caught |
| A removed source copy still counts | missed at first, test added |
| An unverified copy counts as archived | missed at first, test added |
| A copy on another drive counts as archived | missed at first, test added |
| Rounding is not allowed for | missed at first, test added |
| The rule outranks Keep Out | caught |
| The rule outranks Always Include | caught |
| A choice about a joined companion is lost | caught |
| An old choice about a companion comes back | caught |
| Changing a rule forgets the exceptions | caught |
| The first rule of an album stays in force | caught |
| A damaged rule loses a condition silently | missed at first, test added |
| A rule with an empty group is accepted | caught |
| A saved suggestion is suggested again | caught |
| A dismissed suggestion returns with one more photo | caught |
| An undo of a dismissal is ignored | caught |
| A full day loses its last photos | caught |
| A joined file keeps its old photo | missed at first, test added |
| A new file belongs to no photo | caught |
| Files from before this version belong to no photo | missed at first, test added |
| A file moved to another photo stays behind | missed at first, test added |
| History of a rule can be deleted | caught |
| Undo restores nothing | caught |
| The reason names the wrong file | missed at first, test added |

The fourth fault changed nothing in its first form, because the code after it did the
same work. I rewrote it, and the existing test caught it.

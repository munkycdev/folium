# The window, looked at by another Claude

**25 December 2026** · Under ADR 011, *Somebody else judges*

A Claude that had not built the window used it, read the code and compared it with
PRODUCT.md and the mockup. All 177 checks passed at that moment. It found these faults
anyway, because the checks proved what their author had thought of.

| Fault | Why no check saw it | Check now |
| --- | --- | --- |
| In Unrated, → went to the first photo after a rating | Ratings were checked in All photos only, where nothing leaves | `catalog/rate-series`, `theNextPhotoTakesThePlaceOfOneThatLeaves` |
| A photo that only the drive holds looked safe | The label was compared with the mockup, which has the same fault | `catalog/list-only-copy` |
| A memory card counted as a second place forever | The samples had no photo that was only on a card and the drive | `a_memory_card_is_not_a_second_place` |
| The bar of the drive looked full while files waited, and a lost file was called queued | The words were compared, not what they mean | `archive/lost`, `theDriveIsNeverSaidToBeFullerThanItIs`, `files_without_a_verified_copy_are_told_apart` |
| "Not now" showed the success of an earlier import | Each check inserted one card once | `import/card-again` |
| A second card was never asked about | The same | `import/two-cards`, `anOpenPickerStaysWithItsCard` |
| Search missed cameras, lenses, dates and kinds, though the mockup finds them | ADR 016 had written the gap down as a default | `catalog/search-words`, `a_search_finds_cameras_lenses_dates_and_kinds` |
| "Review shoot" showed the whole library | The check expected exactly that | `importing/finished` |
| Command-Z could take back an older change than the last one | Albums and photos were checked apart | `albums/undo-last`, `albums/undo-album` |
| Photos could not be dragged into an album or the Lightbox | Nobody had written it down as missing | `albums/drop-album`, `drop-row`, `drop-lightbox`, `drop-smart` |
| The headings of the list did nothing | The same | `catalog/headings`, `heading-archive` |
| A photo could not be taken out of an album from its menu | The same | `catalog/menu-take-out`, `albums/menu-keep-out` |
| Capture folders stopped at years, and the More menu lacked half of its entries | The same | `catalog/folders`, `more-menu` |
| Trouble with an album was shown on one page only | Nothing in the checks ever failed | `albums/trouble` |
| A photo that was in the album already was "added" again, and that replaced the last undo | The check read the words, not the number. Found while the check was made stricter | `catalog/album-dialog`, `whatIsInTheAlbumAlreadyIsNoChange` |

## A second look

A third Claude looked at the repaired window, with tests of its own at 200,000 photos. The
repairs held. It found ten more faults. Most need haste, or more photos than the 93 samples.

| Fault | Why no check saw it | Check now |
| --- | --- | --- |
| A click while an album opens selected a photo that is not in it, and the next star went there | Every check waits after each step | `aClickOnRowsOfTheLastPlaceSelectsNothingUnseen`, `aRefreshWhileAPlaceOpensLeavesNoOldRows` |
| Select all took 30 seconds for 200,000 photos and undid a later click | 93 samples | `aClickDuringSelectAllCounts`, `scale.rs`: 9 ms for the query |
| Two quick ratings in Unrated both went to the first photo | Every check waits | `catalog/rate-quickly`, `eachOfTwoQuickRatingsGetsItsOwnPhoto` |
| "Nothing is missing" while a whole card waited for the drive | Only sources were tried, no card | `import/archive-waiting`, `nothingIsCalledCompleteWhileACardWaits` |
| Another order let go of selected photos that were not on the first page | The samples fit on one page | `anotherOrderKeepsWhatIsSelectedFarAway` |
| Back in a search jumped to the top after a moment | `history` used no search | `backKeepsThePlaceInASearch` |
| The Camera filter missed a new camera | The scene had opened Explore before | `aNewCameraCanBeChosenAtOnce` |
| The window's buttons slipped into the corner after Focus | They are not part of the mockup's page | `catalog/focus-exit` |
| A mark that failed was hidden behind Quick Look | Nothing in the checks ever failed | `aMarkThatFailsIsSaidLikeAnyTrouble` |
| Stars on a tile dropped the other selected photos | Stars were clicked with one photo selected | `catalog/rate-tile` |

**Lesson.** A check that repeats a default from a decision record proves the default, not the
product. Checks that wait politely and use a small library prove nothing about haste and size.
The reviewer therefore starts from PRODUCT.md and from what a photographer does,
and reads the checks last.

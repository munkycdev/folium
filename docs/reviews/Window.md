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

**Lesson.** A check that repeats a default from a decision record proves the default, not the
product. The reviewer therefore starts from PRODUCT.md and from what a photographer does,
and reads the checks last.

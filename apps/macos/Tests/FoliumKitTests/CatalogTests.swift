import Foundation
import FoliumKit
import Testing

/// What docs/PRODUCT.md asks of the Catalog, without a window.
@MainActor
struct CatalogTests {
    func library(_ more: (Folium) -> Void = { _ in }) async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        more(folium)
        folium.simulateArchive(volume: "field")
        let model = LibraryModel(folium: folium, shrink: { $0 })
        await model.scanAndRead()
        return model
    }

    func captures(_ model: LibraryModel) async -> [Int64] {
        await model.look(at: 0..<model.total)
        return (0..<model.total).compactMap { model.item(at: $0)?.capture }
    }

    // MARK: Selection and marks

    @Test func theNextPhotoTakesThePlaceOfOneThatLeaves() async throws {
        let model = try await library()
        await model.show(.section(.unrated))
        let all = await captures(model)
        try #require(all.count > 12)
        model.select(5)
        await model.rate(4)
        #expect(model.total == all.count - 1)
        #expect(model.selectedIndex == 5 && model.selection == all[6] && model.selected == [all[6]])
        #expect(model.details?.rating == 0, "the inspector follows")
        await model.moveSelection(by: 1)
        #expect(model.selection == all[7])
        // Several leave at once.
        model.select(2)
        model.toggle(4)
        await model.rate(3)
        #expect(model.selectedIndex == 3 && model.selection == all[6])
        // The last one gives its place to the one before it.
        model.select(model.total - 1)
        await model.rate(1)
        #expect(model.selectedIndex == model.total - 1 && model.selected.count == 1)
        await model.selectAll()
        await model.rate(2)
        #expect(model.total == 0 && model.selected.isEmpty && model.selection == nil && model.details == nil)
        await model.moveSelection(by: 1)
        #expect(model.selection == nil)
    }

    @Test func partOfASelectionCanLeave() async throws {
        let model = try await library()
        let all = await captures(model)
        model.select(1)
        await model.rate(4)
        await model.show(.section(.unrated))
        await model.show(.section(.all))
        model.select(1)
        model.toggle(3)
        await model.narrow { $0.filters.stars = 4 }
        #expect(model.selected == [all[1]])
        model.select(0)
        await model.narrow { $0.filters.stars = nil }
        model.toggle(3)
        #expect(model.selected == [all[1], all[3]])
        // Something else changes the library while both are selected.
        _ = try model.folium.markPhotos(captures: [all[3]], mark: .rating(stars: 4))
        await model.refresh()
        #expect(model.selected == [all[1], all[3]] && model.selection == all[3])
    }

    @Test func aSelectionFarAwayIsFoundAgain() async throws {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateArchive(volume: "field")
        let card = ImportModel(folium: folium)
        card.simulateCardInserted()
        card.importNew()
        await card.settle()
        let model = LibraryModel(folium: folium, shrink: { $0 })
        await model.reload()
        let all = await captures(model)
        try #require(all.count > 131)
        let other = LibraryModel(folium: model.folium, shrink: { $0 })
        await other.reload()
        other.select(capture: all[130])
        #expect(other.selectedIndex == nil, "its page was not read yet")
        await other.moveSelection(by: 1)
        #expect(other.selectedIndex == 131 && other.selection == all[131])
        other.select(capture: all[130])
        await other.toggleFlag()
        #expect(other.selectedIndex == 130 && other.selection == all[130])
    }

    @Test func aSelectionIsNotCarriedIntoAnotherView() async throws {
        let model = try await library()
        async let everything: Void = model.selectAll()
        async let videos: Void = model.show(.section(.videos))
        _ = await (everything, videos)
        await model.look(at: 0..<model.total)
        let shown = Set((0..<model.total).compactMap { model.item(at: $0)?.capture })
        #expect(model.selected.isSubset(of: shown))
    }

    @Test func aSearchTakesWordsFromEverywhere() async throws {
        let model = try await library()
        let all = model.total
        await model.find("video")
        #expect(model.total > 0 && model.total < all)
        await model.find("raw 2026")
        #expect((0..<min(model.total, 5)).allSatisfy { model.item(at: $0)?.hasRaw == true })
        #expect(try model.folium.ruleCount(rule: #require(model.rule())).photos == UInt32(model.total))
        await model.find("no-such-camera")
        #expect(model.total == 0)
    }

    @Test func clicksWithCommandAndShiftSelectSeveral() async throws {
        let model = try await library()
        let all = await captures(model)
        model.select(1)
        model.toggle(4)
        #expect(model.selected == [all[1], all[4]] && model.selection == all[4])
        model.toggle(4)
        #expect(model.selected == [all[1]] && model.selectedIndex == 1)
        await model.extend(to: 3)
        #expect(model.selected == Set(all[1...3]))
        await model.extend(to: 0)
        #expect(model.selected == Set(all[0...1]), "it starts at the same photo again")
        await model.selectAll()
        #expect(model.selected == Set(all))
        model.select(nil)
        #expect(model.selected.isEmpty && model.details == nil)
    }

    @Test func starsAndFlagsAreKeptAndTakenBack() async throws {
        let model = try await library()
        let all = await captures(model)
        let unrated = try #require(model.tally?.unrated)
        model.select(0)
        model.toggle(1)
        await model.rate(4)
        #expect(model.item(at: 0)?.rating == 4 && model.item(at: 1)?.rating == 4)
        #expect(model.tally?.unrated == unrated - 2)
        #expect(model.selected == [all[0], all[1]], "rating keeps the selection")
        await model.undoLast()
        #expect(model.tally?.unrated == unrated && model.details?.rating == 0)

        model.select(2)
        await model.rate(3)
        await model.rate(3)
        #expect(model.details?.rating == 0, "the same star again takes it off")
        await model.toggleFlag()
        #expect(model.details?.flagged == true && model.tally?.flagged == 1)
        #expect(model.marks.first?.flagged == 1)
        await model.show(.flagged)
        #expect(await captures(model) == [all[2]])
        // Pairs keep what was said about them, and so does another look at the catalog.
        let again = LibraryModel(folium: model.folium, shrink: { $0 })
        await again.show(.flagged)
        #expect(again.total == 1)
    }

    /// ADR 017: a rejected photo stays where it is, and nothing but its mark changes.
    @Test func rejectedPhotosStayAndCanBeTakenBack() async throws {
        let model = try await library()
        let all = await captures(model)
        let archive = model.archive
        model.select(0)
        await model.toggleFlag()
        model.toggle(1)
        await model.toggleRejection()
        #expect(model.tally?.rejected == 2 && model.tally?.flagged == 0, "it takes the place of a flag")
        #expect(model.notice?.text == "Rejected 2 items · 1 flag taken off" && model.undo?.title == "Undo Reject")
        #expect(await captures(model) == all && model.item(at: 1)?.rejected == true)
        #expect(model.archive == archive, "nothing about the copies has changed")
        await settled { model.sum?.rejected == true }
        await model.undoLast()
        #expect(model.tally?.rejected == 0 && model.tally?.flagged == 1, "one step takes both back")

        await model.toggleRejection()
        await model.narrow { $0.filters.leavesRejectedOut = true }
        #expect(await captures(model) == Array(all.dropFirst(2)))
        #expect(model.view.filters.chips.map(\.name) == ["Rejected left out"])
        #expect(model.view.canBeRule, "a Smart Album can ask for it")
        await model.show(.rejected)
        #expect(await captures(model) == Array(all.prefix(2)))
        model.select(0)
        await model.toggleRejection()
        #expect(model.total == 1 && model.notice?.text == "Rejection taken back")
        #expect(model.selection == all[1], "the next one takes its place")
    }

    @Test func severalPhotosAddUpAndOneCanBeKept() async throws {
        let model = try await library()
        let all = await captures(model)
        model.select(4)
        await model.toggleFlag()
        #expect(model.notice?.text == "Flagged 1 item" && model.sum == nil)
        model.toggle(1)
        model.toggle(2)
        await settled { model.sum?.photos == 3 }
        #expect(model.sum?.flagged == false && model.sum.map { $0.files == $0.verified && $0.files >= 3 } == true)
        await model.toggleFlag()
        #expect(model.details?.flagged == true, "a flag for all, because two had none")
        await settled { model.sum?.flagged == true }
        await model.toggleFlag()
        #expect(model.tally?.flagged == 0 && model.notice?.text == "Flag cleared")

        model.include(2)
        #expect(model.selected.count == 3, "a menu on one of several is about all of them")
        #expect(model.firstSelected(2) == [all[1], all[2]])
        model.keepFirst()
        #expect(model.selected == [all[1]] && model.selectedIndex == 1)
        model.include(7)
        #expect(model.selected == [all[7]])
    }

    /// Waits for something that is worked out beside the main thread.
    func settled(_ isDone: () -> Bool) async {
        for _ in 0..<200 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isDone())
    }

    @Test func theLightboxCollectsAcrossPlaces() async throws {
        let model = try await library()
        // The latest photo is a video, and this one is not.
        let first = await captures(model)[1]
        model.select(1)
        await model.toggleLightbox()
        #expect(model.isInLightbox)
        await model.show(.section(.videos))
        let video = await captures(model)[0]
        model.select(0)
        await model.toggleLightbox()
        await model.show(.lightbox)
        #expect(await Set(captures(model)) == [first, video])
        #expect(model.tally?.lightbox == 2)
        await model.selectAll()
        await model.toggleLightbox()
        #expect(model.total == 0)
    }

    @Test func aKeywordIsFoundBySearchAndCanBeTakenOff() async throws {
        let model = try await library()
        model.select(3)
        #expect(LibraryModel.keywords(in: " Seashell, , tide pool,seashell ") == ["Seashell", "tide pool"])
        await model.addKeywords(["Seashell", "tide pool"])
        #expect(model.details?.keywords == ["Seashell", "tide pool"] && model.notice?.text == "Tagged 1 item")
        await model.replaceKeywords(with: ["seashell", "Dusk"])
        #expect(model.details?.keywords == ["Dusk", "Seashell"])
        await model.undoLast()
        #expect(model.details?.keywords == ["Seashell", "tide pool"])
        await model.find("seash")
        #expect(model.total == 1)
        model.select(0)
        await model.takeOffKeyword("seashell")
        #expect(model.total == 0)
        await model.undoLast()
        #expect(model.total == 1)
    }

    // MARK: Filters and orders

    @Test func theSidebarPromisesWhatTheGridShows() async throws {
        let model = try await library()
        model.select(0)
        await model.rate(2)
        model.select(1)
        await model.toggleRejection()
        let tally = try #require(model.tally)
        #expect(LibrarySection.listed(in: tally, at: model.scope).contains(.rejected))
        for section in LibrarySection.listed(in: model.tally, at: model.scope) {
            await model.show(section)
            #expect(section.count(in: tally).map(Int.init) == model.total, "\(section)")
        }
        await model.show(.archive("Field SSD"))
        #expect(model.total == Int(tally.archived))
        await model.show(.folder("2023"))
        #expect(model.total == 4 && model.years.last?.captures == 4)
    }

    @Test func filtersCombineAndClear() async throws {
        let model = try await library()
        let everything = model.total
        await model.narrow { $0.filters.format = .raw }
        let raw = model.total
        await model.narrow { $0.filters.period = "2025-10" }
        #expect(model.total < raw && model.total > 0)
        #expect(await names(model).allSatisfy { $0.hasSuffix(".RAF") })
        #expect(model.view.filters.chips.map(\.name) == ["RAW", "October 2025"])
        await model.narrow { $0.filters.stars = 1 }
        #expect(model.total == 0)
        for chip in model.view.filters.chips { await model.narrow { chip.off(&$0.filters) } }
        #expect(model.total == everything && model.view.filters.isEmpty)
        for (archive, expected) in [(ArchiveFilter.verified, everything), (.unverified, 0), (.onlyOnDrive, everything)] {
            await model.narrow { $0.filters.archive = archive }
            #expect(model.total == expected, "\(archive)")
        }
        await model.narrow { $0.filters.archive = nil }
        var formats = 0
        for format in PhotoFormat.allCases where format != .companion {
            await model.narrow { $0.filters.format = format }
            formats += model.total
        }
        #expect(formats >= everything, "every photo has some format")
    }

    /// ADR 019: a companion is no photo, and there is a way to it.
    @Test func companionsAreFoundAndAreNoPhotos() async throws {
        let model = try await library()
        let everything = model.total
        let photo = try #require(await names(model).first { $0.hasSuffix(".RAF") } )
        let index = try #require((0..<model.total).first { model.item(at: $0)?.name == photo })
        model.select(index)
        let place = try #require(model.details?.files.first?.places.first(where: \.onArchive)?.path)
        #expect(model.details?.companions == [])
        let settings = place.replacing(".RAF", with: ".XMP")
        model.folium.simulateFileOnArchive(path: settings, bytes: Data("settings".utf8))
        model.folium.simulateFileOnArchive(path: "Elsewhere/drawing.webp", bytes: Data("a picture".utf8))
        await model.scanAndRead()
        #expect(model.total == everything + 1)
        model.select((0..<model.total).first { model.item(at: $0)?.name == photo })
        #expect(model.details?.companions == [(settings as NSString).lastPathComponent])
        #expect(model.archive?.companions == 1)
        await model.narrow { $0.filters.format = .image }
        #expect(await names(model).contains { $0.hasSuffix("drawing.webp") })
        await model.narrow { $0.filters.format = .companion }
        #expect(await names(model).map { ($0 as NSString).lastPathComponent } == [(settings as NSString).lastPathComponent])
        #expect(!model.view.canBeRule)
        await model.show(.section(.videos))
        await model.narrow { $0.filters.format = .companion }
        #expect(model.total == 0)
    }

    @Test func filesOfOtherTypesAreInTheLibrary() async throws {
        let model = try await library()
        model.folium.simulateOtherTypes()
        await model.scanAndRead()
        await model.find("Sample")
        #expect(model.total == 24)
        await model.narrow { $0.filters.format = .companion }
        #expect(await names(model) == ["Sample psd.xmp"])
        await model.narrow { $0.filters.format = .image }
        #expect(model.total == 18)
        await model.narrow { $0.filters.format = .video }
        #expect(model.total == 5)
    }

    func names(_ model: LibraryModel) async -> [String] {
        await model.look(at: 0..<model.total)
        return (0..<model.total).compactMap { model.item(at: $0)?.name }
    }

    @Test func aFilterFindsWhatItsSmartAlbumWouldHold() async throws {
        let model = try await library()
        await model.find("dscf6")
        await model.narrow { $0.filters.format = .jpeg }
        let rule = try #require(model.rule())
        #expect(try model.folium.ruleCount(rule: rule).photos == UInt32(model.total))
        await model.show(.lightbox)
        #expect(model.rule() == nil && !model.view.canBeRule, "the Lightbox is not a rule")
    }

    @Test func everyOrderShowsEveryPhotoOnce() async throws {
        let model = try await library()
        let all = Set(await captures(model))
        for order in LibraryOrder.all {
            await model.sort(order)
            #expect(await Set(captures(model)) == all, "\(order)")
            #expect(model.marks.isEmpty == !model.view.followsTime)
        }
        await model.sort(.oldest)
        #expect(model.item(at: 0)?.captured?.hasPrefix("2023-12-19") == true)
        #expect(model.marks.first?.period == "2023-12-19" && model.marks.last?.period == "")
        for mark in model.marks where !mark.period.isEmpty {
            #expect(model.item(at: mark.index)?.captured?.hasPrefix(mark.period) == true)
        }
    }

    // MARK: Timeline

    @Test func everyHeightOfTheTimelineLeadsToThePhotoThere() async throws {
        let model = try await library()
        let timeline = model.timeline(height: 656)
        #expect(timeline.marks.count > 5 && timeline.index(at: -5) == 0)
        #expect(timeline.index(at: 9999) == model.total - 1)
        let found = stride(from: 0, to: 656, by: 0.5).compactMap { timeline.index(at: $0) }
        #expect(Set(found).count == model.total && found == found.sorted())
        for mark in timeline.marks {
            #expect(timeline.mark(at: timeline.middle(of: mark)) == mark)
            #expect(timeline.index(at: timeline.middle(of: mark) - timeline.share / 2 + 0.001) == mark.index)
            #expect((1...mark.captures).contains(timeline.lines(of: mark)))
        }
        #expect(await model.preview(of: timeline.marks[2]).count == 3)
        #expect(model.span?.contains("2023") == true)
    }

    /// The pointer can rest on the timeline while a search takes its photos away.
    @Test func aMarkWithoutPhotosHasNoPreview() async throws {
        let model = try await library()
        let last = try #require(model.marks.last)
        await model.narrow { $0.filters.period = "2026-07-19" }
        #expect(await model.preview(of: last).isEmpty)
        await model.narrow { $0.filters.period = "1999" }
        #expect(model.total == 0)
        #expect(await model.preview(of: last).isEmpty)
    }

    @Test func oneDayIsToldApartByItsHours() async throws {
        let model = try await library()
        await model.narrow { $0.filters.period = "2026-07-19" }
        #expect(model.marks.map(\.period) == ["2026-07-19T10", "2026-07-19T09", "2026-07-19T08", "2026-07-19T07"])
        #expect(model.marks.first?.stamp() == "10:00")
        #expect(model.marks.reduce(0) { $0 + $1.captures } == model.total)
    }

    @Test func manyDaysBecomeMonthsAndThenYears() {
        let days = (0..<900).map { (number: Int) -> LibraryDay in
            let (year, month, day) = (2020 + number / 336, number / 28 % 12 + 1, number % 28 + 1)
            let name = String(format: "%04d-%02d-%02d", year, month, day)
            return LibraryDay(day: name, captures: 2, videos: 1, flagged: 1)
        }
        #expect(Timeline.marks(days, fitting: 1000).count == 900)
        #expect(Timeline.marks(days, fitting: 40).count == 33)
        let years = Timeline.marks(days, fitting: 20)
        #expect(years.map(\.period) == ["2020", "2021", "2022"])
        #expect(years.reduce(0) { $0 + $1.flagged } == 900 && years[1].index == 672)
    }

    // MARK: Pins and history

    @Test func aPinnedViewComesBackWhole() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        await navigator.show(.section(.raw))
        await model.narrow { $0.filters.stars = nil; $0.filters.period = "2025"; $0.order = .oldest }
        let (view, total) = (model.view, model.total)
        await model.pinView(named: "RAW of 2025")
        await navigator.show(.section(.all))
        let pin = try #require(model.pins.first)
        await navigator.open(pin)
        #expect(model.view == view && model.total == total)
        await model.unpin(pin)
        #expect(model.pins.isEmpty)
        await model.undoLast()
        #expect(model.pins.count == 1)

        let rule = SmartRule.anyOf(rules: [.condition(criterion: .timeOfDay(from: 21, to: 5))])
        await navigator.show(.rule(rule, "Night"))
        await model.pinView(named: "Night")
        await navigator.show(.section(.all))
        await navigator.open(try #require(model.pins.last))
        #expect(model.scope == .rule(rule, "Night"))
    }

    @Test func backReturnsToTheSelectionAndThePosition() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        await model.look(at: 40..<60)
        model.select(42)
        let photo = model.selection
        await navigator.show(.section(.videos))
        #expect(model.selection != photo && model.selectedIndex == 0 && model.position == 0)
        navigator.open(.explore)
        navigator.open(ExplorePage.trips)
        navigator.open(.importing)
        #expect(navigator.title { _ in nil } == "Import" && !navigator.hasTimeline)
        await navigator.goBack()
        #expect(navigator.desk == nil && navigator.page == .trips)
        await navigator.goBack()
        #expect(navigator.module == .explore && navigator.page == .home)
        await navigator.goBack()
        #expect(navigator.module == .catalog && model.scope == .section(.videos))
        await navigator.goBack()
        #expect(model.scope == .section(.all) && model.selection == photo && model.selectedIndex == 42)
        #expect(model.destination?.index == 40 && !navigator.canGoBack)
        await navigator.goForward()
        #expect(model.scope == .section(.videos))
        await navigator.show(.section(.raw))
        #expect(!navigator.canGoForward, "a new way replaces the old one")
    }

    @Test func modulesKeepTheSelection() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        model.select(5)
        navigator.open(.explore)
        navigator.open(.catalog)
        #expect(model.selectedIndex == 5 && navigator.title { _ in nil } == "All photos")
    }

    @Test func escapeLeavesOneThingAtATime() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        let all = await captures(model)
        model.select(0)
        model.toggle(1)
        navigator.toggleFocus()
        await navigator.toggleCompare()
        #expect(navigator.overlay == .compare && navigator.compared == Array(all[0...1]))
        #expect(navigator.escape() && navigator.isFocused && navigator.overlay == nil)
        #expect(navigator.escape() && !navigator.isFocused && model.selected.count == 2)
        #expect(navigator.escape() && model.selected == [all[0]] && !navigator.escape())
        await model.sort(.name)
        #expect(!navigator.hasTimeline)
        await navigator.toggleTimeline()
        #expect(navigator.hasTimeline && model.view.order == .newest)
    }

    @Test func theLargeMapEndsWithItsPage() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        navigator.toggleLargeMap()
        #expect(!navigator.isMapLarge, "there is no map in the Catalog")
        navigator.open(ExplorePage.places)
        navigator.toggleLargeMap()
        #expect(navigator.isMapLarge && navigator.isBare && !navigator.isFocused)
        #expect(navigator.escape() && !navigator.isMapLarge && navigator.page == .places)
        navigator.toggleLargeMap()
        navigator.ask(about: "a card")
        #expect(!navigator.isMapLarge && navigator.desk == .importing)
        await navigator.goBack()
        #expect(navigator.page == .places && !navigator.isMapLarge)
        navigator.toggleLargeMap()
        await navigator.goForward()
        #expect(!navigator.isMapLarge && navigator.desk == .importing)
        await navigator.goBack()
        navigator.toggleFocus()
        navigator.toggleLargeMap()
        #expect(!navigator.isMapLarge, "Focus shows no map")
        navigator.toggleFocus()
        await navigator.show(.section(.all))
        await navigator.steer()
        #expect(navigator.steersTimeline)
        navigator.open(ExplorePage.places)
        navigator.toggleLargeMap()
        #expect(navigator.escape() && !navigator.isMapLarge, "the timeline of the Catalog takes no Escape here")
    }

    @Test func compareFindsTwoPhotos() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        let all = await captures(model)
        model.select(3)
        await navigator.toggleCompare()
        #expect(navigator.compared == Array(all[3...4]), "one photo and the next")
        navigator.close()
        model.select(all.count - 1)
        await navigator.toggleCompare()
        #expect(navigator.compared == [all[all.count - 1], all[all.count - 2]], "nothing comes after the last one")
        navigator.close()
        model.select(5)
        model.toggle(2)
        model.toggle(8)
        await navigator.toggleCompare()
        #expect(navigator.compared == [all[2], all[5]], "the first two of several")
        navigator.close()
        await model.find("no such name")
        await navigator.toggleCompare()
        #expect(navigator.overlay == nil && model.notice?.text.contains("two photos") == true)
    }

    @Test func quickLookIsAboutOnePhoto() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        model.select(nil)
        navigator.toggleQuickLook()
        #expect(navigator.overlay == nil)
        model.select(0)
        model.toggle(1)
        navigator.toggleQuickLook()
        #expect(navigator.overlay == .quickLook && model.selected.count == 1 && model.selectedIndex == 1)
        navigator.toggleDark()
        #expect(navigator.isDark && navigator.escape() && navigator.overlay == nil && !navigator.isDark)
        navigator.toggleDark()
        #expect(navigator.isDark && navigator.overlay == .quickLook, "L opens it as well")
        navigator.toggleDark()
        #expect(navigator.overlay == nil)
    }

    @Test func thePlaceIsKeptWhenThePanelsChange() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        let start = model.destination
        navigator.showsInspector.toggle()
        #expect(model.destination == start, "nothing moves at the start, and the page stays at its top")
        await model.look(at: 40..<60)
        let changes: [@MainActor (Navigator) async -> Void] = [
            { $0.showsInspector.toggle() }, { $0.showsFilters.toggle() }, { $0.showsSidebar.toggle() },
            { $0.toggleFocus() }, { await $0.toggleTimeline() }, { $0.layout = .list }, { $0.tileWidth = 200 },
        ]
        for change in changes {
            let before = model.destination
            await change(navigator)
            #expect(model.destination != before && model.destination?.index == 40)
        }
    }

    // MARK: The adaptive grid

    @Test func rowsFollowTheShapesAndFillTheWidth() {
        let shapes = [0: [1.5, 0.66, 1.5, 2, 1.5, 1.5, 1.5, 0.66], 1: [1.5, 1.5, 1.5]]
        let rows = Arrangement(total: 11, page: 8, width: 778, target: 160, shapes: shapes).rows
        #expect(rows.map(\.count).reduce(0, +) == 11)
        for (row, next) in zip(rows, rows.dropFirst()) { #expect(row.first + row.count == next.first) }
        for row in rows.dropLast() {
            let sum = (row.first..<row.first + row.count).reduce(0) { $0 + shapes[$1 / 8]![$1 % 8] }
            #expect(abs(sum * row.height + 4 * Double(row.count - 1) - 778) < 0.01 && row.height < 330)
        }
        #expect(rows.last.map { $0.height <= 180 } == true)

        let many = Arrangement(total: 250, page: 100, width: 778, target: 160, shapes: [1: shapes[0]!])
        #expect(many.rows.reduce(0) { $0 + $1.count } == 250, "a page that does not fit is not used")
        for index in stride(from: 0, to: 250, by: 7) {
            let row = many.rows[many.row(of: index)]
            #expect((row.first..<row.first + row.count).contains(index))
            let below = many.neighbour(of: index, down: true)
            #expect(below >= index && many.neighbour(of: below, down: false) <= below)
        }
        #expect(many.neighbour(of: 0, down: false) == 0 && many.neighbour(of: 249, down: true) == 249)
        #expect(Arrangement(total: 0, page: 100, width: 778, target: 160, shapes: [:]).rows.isEmpty)
    }

    @Test func thePicturesOnTheScreenShapeTheirRows() async throws {
        let model = try await library()
        await model.look(at: 0..<50)
        let shapes = try #require(model.pageShapes[0])
        #expect(shapes.count == min(model.total, LibraryModel.pageSize))
        #expect(shapes.contains { $0 < 1 } && shapes.contains { $0 > 1.9 }, "some are upright and some are wide")
        await model.show(.section(.videos))
        #expect(model.pageShapes[0]?.count == model.total)
    }

    // MARK: Timeline

    @Test func theTimelineStepsThroughDatesAndMarksThem() async throws {
        let model = try await library()
        let marks = model.marks
        try #require(marks.count >= 4)
        model.select(0)
        let selected = model.selected
        await model.look(at: 0..<6)
        model.step(dates: 1)
        #expect(model.destination?.index == marks[1].index && model.landed == marks[1])
        // The last page: the date that was asked for is never at its top.
        let end = marks[marks.count - 2].index - 1..<model.total
        model.step(dates: 1000)
        await model.look(at: end)
        #expect(model.currentMark == marks.last)
        model.step(dates: -1)
        await model.look(at: end)
        #expect(model.currentMark == marks[marks.count - 2], "a step back is not lost at the end")
        #expect(model.selected == selected)
        model.step(dates: -1000)
        #expect(model.destination?.index == 0 && model.landed == marks[0], "it is marked for a moment")
        await settled { model.landed == nil }
    }

    @Test func theTimelineGoesOnFromADateThatBeginsInsideARow() async throws {
        let model = try await library()
        let marks = model.marks
        let columns = 4
        let inside = try #require(marks.dropFirst().dropLast(2).firstIndex { $0.index % columns != 0 })
        model.firstRow = columns
        let row = marks[inside].index / columns * columns
        model.go(to: marks[inside])
        await model.look(at: row..<row + 12)
        #expect(model.currentMark == marks[inside])
        model.step(dates: 1)
        #expect(model.destination?.index == marks[inside + 1].index)
        // Scrolled away from it, the photos at the top decide again.
        await model.look(at: 0..<2 * columns)
        #expect(model.currentMark == marks[0])
    }

    @Test func aMonthKnowsItsDaysWithPhotos() async throws {
        let model = try await library()
        let day = try #require(model.marks.first?.period)
        try #require(day.count == 10)
        let found = model.captures(inMonth: String(day.prefix(7)))
        #expect(found[Int(day.suffix(2)) ?? 0] == model.marks[0].captures)
        #expect(model.captures(inMonth: "1900-01").isEmpty)
    }

    @Test func escapeTakesADragBack() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        let timeline = model.timeline(height: 600)
        await model.look(at: 5..<11)
        model.drag(to: 500, on: timeline)
        #expect(model.destination?.index == timeline.index(at: 500))
        #expect(navigator.escape() && model.destination?.index == 5)
        model.drag(to: 590, on: timeline)
        #expect(model.destination?.index == 5, "the rest of the drag does nothing")
        model.endDrag()
        #expect(model.landed == nil && !navigator.escape())
        model.drag(to: 500, on: timeline)
        model.endDrag()
        #expect(model.landed == timeline.mark(at: 500) && model.destination?.index == timeline.index(at: 500))
    }

    @Test func aDayWithoutPhotosLeadsToTheNearest() async throws {
        let model = try await library()
        await model.sort(.name)
        #expect(await model.go(toDay: "1900-01-01") != nil)
        #expect(model.view.followsTime && (model.destination?.index ?? 0) > 0)
        let last = try #require(model.marks.first { !$0.period.isEmpty })
        #expect(await model.go(toDay: "2100-01-01")?.hasPrefix(last.period) == true)
        #expect(await model.go(toDay: "nonsense") == nil)
    }

    @Test func panelsKeepTheirLimits() {
        #expect(Navigator.width(500, in: Navigator.inspectorWidths, window: 1400) == 380)
        #expect(Navigator.width(10, in: Navigator.inspectorWidths, window: 1400) == 228)
        #expect(Navigator.width(500, in: Navigator.inspectorWidths, window: 1000) == 280)
    }

    @Test func ordersAndFiltersKeepWhatIsSelected() async throws {
        let model = try await library()
        let raw = try #require((0..<model.total).first { model.item(at: $0)?.hasRaw == true })
        let other = try #require((0..<model.total).first { model.item(at: $0)?.hasRaw == false })
        model.select(other)
        model.toggle(raw)
        let photo = model.selection
        await model.sort(.name)
        #expect(model.selected.count == 2 && model.selection == photo)
        await model.narrow { $0.filters.format = .raw }
        #expect(model.selected == [photo], "a photo that is not shown is let go")
        await model.find("no such name")
        #expect(model.selected.isEmpty && model.details == nil)
        await model.show(LibraryView())
        #expect(model.selected == [photo], "a search without matches is not the end of it")
        #expect(model.selection == photo && model.selectedIndex == raw)
        model.select(nil)
        await model.reload()
        #expect(model.selected.isEmpty, "only another view selects by itself")
    }

    // MARK: Explore

    @Test func choicesFromTwoPagesOfExploreAddUp() async throws {
        let model = try await library()
        let albums = AlbumsModel(folium: model.folium)
        let cameras = await albums.facets(of: .gear, in: model.view)
        #expect(cameras.allSatisfy { $0.photos > 0 })
        let camera = try #require(cameras.first)
        await model.narrow {
            $0.filters.choose(Finding(page: .gear, title: camera.title, rule: camera.rule), on: .gear)
        }
        #expect(model.total == Int(camera.photos), "the card says how many photos it leaves")

        let months = await albums.facets(of: .timeline, in: model.view)
        #expect(months.reduce(0) { $0 + Int($1.photos) } <= model.total)
        let others = await albums.facets(of: .timeline, in: LibraryView())
        #expect(months.map(\.title) == others.map(\.title), "a month without a match stays, with a zero")
        let month = try #require(months.first { $0.photos > 0 })
        await model.narrow {
            $0.filters.choose(Finding(page: .timeline, title: month.title, rule: month.rule), on: .timeline)
        }
        #expect(model.total == Int(month.photos))
        #expect(model.view.filters.chips.map(\.name) == [camera.title, month.title])
        #expect(LibraryView(pinned: try #require(model.view.pinned)) == model.view)

        let again = await albums.facets(of: .gear, in: model.view)
        #expect(again.map(\.title) == cameras.map(\.title), "a page does not narrow itself")
        for chip in model.view.filters.chips { await model.narrow { chip.off(&$0.filters) } }
        #expect(model.view == LibraryView())
    }

    @Test func aTripIsTheDaysAwayFromHome() async throws {
        let model = try await library { $0.simulateHomePhotos() }
        let albums = AlbumsModel(folium: model.folium)
        let trips = await albums.facets(of: .trips, in: model.view)
        #expect(trips.map(\.title) == ["Hurricane Ridge", "Hurricane Ridge", "Rialto Beach & Sol Duc Falls"])
        #expect(Set(trips.map(\.id)).count == 3, "two with one name are two cards")
        #expect(trips.last?.name == trips.last.map { $0.title + ", " + $0.detail }, "and two filters")
        #expect(trips.allSatisfy { $0.photos >= 10 && $0.cover != nil && $0.home == "Seattle" })
        let years = YearOfFacets.years(of: trips, latestFirst: true)
        #expect(years.map(\.id) == ["2026", "2025"] && years.flatMap(\.facets).map(\.id) == trips.map(\.id))
        #expect(years.map(\.away) == ["Away from Seattle", "Away from Seattle"])

        for trip in trips {
            await model.narrow {
                $0.filters.choose(Finding(page: .trips, title: trip.name, rule: trip.rule), on: .trips)
            }
            #expect(model.total == Int(trip.photos), "the card says how many photos it leaves")
            let again = await albums.facets(of: .trips, in: model.view)
            #expect(again.map(\.photos) == trips.map(\.photos), "a page does not narrow itself")
        }
        await model.find("DSCF5301")
        let found = await albums.facets(of: .trips, in: model.view)
        #expect(found.map(\.photos) == [0, 1, 0] && found.allSatisfy { $0.cover != nil })
        await model.narrow { $0.filters.choose(nil, on: .trips) }

        // Without a home only what lasts longer is a trip, and nobody says what it is away from.
        let other = try await library()
        let alone = await AlbumsModel(folium: other.folium).facets(of: .trips, in: LibraryView())
        #expect(alone.map(\.photos) == [36])
        #expect(YearOfFacets.years(of: alone).map(\.away) == [""])
    }

    @Test func theDaysOfATripAreWrittenAsShortAsTheyCanBe() {
        let english = Locale(identifier: "en_US")
        func plain(_ first: String, _ last: String) -> String {
            let trip = TripInfo(name: "", first: first, last: last, home: nil, photos: 0, capture: 0)
            return String(trip.days(locale: english).map { $0.isWhitespace ? " " : $0 })
        }
        #expect(plain("2025-10-08", "2025-10-08") == "Oct 8, 2025")
        #expect(plain("2025-10-08", "2025-10-11") == "Oct 8 – 11, 2025")
        #expect(plain("2025-10-30", "2025-11-02") == "Oct 30 – Nov 2, 2025")
        #expect(plain("2025-12-30", "2026-01-02") == "Dec 30, 2025 – Jan 2, 2026")
    }

    @Test func theTimelineOfExploreHasAHeadingForEachYear() async throws {
        let model = try await library()
        let facets = await AlbumsModel(folium: model.folium).facets(of: .timeline, in: LibraryView())
        let years = YearOfFacets.years(of: facets)
        #expect(years.map(\.id) == years.map(\.id).sorted(by: >) && Set(years.map(\.id)).count == years.count)
        #expect(years.flatMap(\.facets).count == facets.count, "no month is lost")
        for year in years {
            let periods = year.facets.compactMap(\.period)
            #expect(periods == periods.sorted() && periods.allSatisfy { $0.hasPrefix(year.id) })
        }
        let one = try #require(years.first { $0.facets.count > 1 })
        let english = Locale(identifier: "en_US")
        #expect(one.span(locale: english).contains(" – "))
        #expect(!one.facets[0].month(locale: english).contains(one.id), "the year stands above")
    }

    @Test func onThisDayLeadsFromDateToDate() async throws {
        let model = try await library()
        let albums = AlbumsModel(folium: model.folium, today: { DayOfYear(month: 12, day: 25) })
        let all = await albums.anniversaries(in: LibraryView())
        #expect(!all.contains { $0.day == albums.thisDay }, "nothing was taken then")
        let days = Set(model.marks.map { String($0.period.dropFirst(5)) }.filter { $0.count == 5 })
        #expect(all.count == days.count)

        // Forward from each date comes every other date once, and back again.
        var day = try #require(all.last).day
        for expected in all {
            let next = try #require(Anniversary.neighbour(of: day, in: all, forward: true))
            #expect(next == expected)
            #expect(Anniversary.neighbour(of: next.day, in: all, forward: false)?.day == day)
            day = next.day
        }
        let first = try #require(Anniversary.neighbour(of: albums.thisDay, in: all, forward: true))
        #expect(first == all[0], "over New Year")
        await model.narrow { $0.filters.choose(first.finding, on: .anniversary) }
        #expect(model.total > 0)
        #expect(Anniversary.day(of: model.view.filters.finding(on: .anniversary)) == first.day)
        #expect(await albums.anniversaries(in: model.view) == all, "the page does not narrow itself")
        #expect(Anniversary.neighbour(of: first.day, in: [first], forward: true) == nil)
        #expect(Anniversary(day: first.day, years: ["2024", "2025"]).detail(locale: Locale(identifier: "en_US"))
            == "Taken in 2024 and 2025")
    }

    @Test func aRuleOpensAsFiltersThatFindTheSame() async throws {
        let model = try await library()
        let raw = SmartRule.condition(criterion: .kind(kind: .raw))
        let camera = try #require(try model.folium.ruleChoices().cameras.first)
        let sharp = SmartRule.condition(criterion: .iso(range: ValueRange(low: 1600, high: nil)))
        let rules: [(SmartRule, chips: Int)] = [
            (raw, 1),
            (.allOf(rules: [raw, .condition(criterion: .camera(name: camera))]), 2),
            // There is no filter for this, so the rule stays whole.
            (.allOf(rules: [raw, sharp]), 1),
            (.anyOf(rules: [raw, sharp]), 1),
            (.noneOf(rules: [raw]), 1),
        ]
        for (rule, chips) in rules {
            await model.show(LibraryView(filtering: rule, try model.folium.ruleChoices()))
            #expect(model.total == Int(try model.folium.ruleCount(rule: rule).photos))
            #expect(model.view.filters.chips.count == chips && model.scope == .section(.all))
            #expect(model.rule() != nil && model.view.canBeRule, "it can be saved again")
        }
        let none = RuleChoices.none
        #expect(rules[2].0.summary(none) == "RAW file · ISO 1600 or more")
    }

    @Test func theArchiveLeadsToItsFiles() async throws {
        let model = try await library()
        let navigator = Navigator(library: model)
        var view = LibraryView()
        view.filters.archive = .onlyOnDrive
        await navigator.showFiles(of: view)
        #expect(navigator.layout == .list && navigator.tab == .files && navigator.showsInspector)
        #expect(model.total == (await model.photosOnlyOnArchive()) && model.selection != nil)
        await navigator.goBack()
        #expect(model.view == LibraryView())
    }

    @Test func anotherOrderLeavesNothingOut() async throws {
        let model = try await library()
        await model.sort(.oldest)
        #expect(model.view.isWhole)
        await model.narrow { $0.filters.stars = 5 }
        #expect(model.view.isNarrowed && !model.view.isWhole)
        #expect(model.view.widened.isWhole && model.view.widened.order == .oldest)
        await model.show(.section(.raw))
        #expect(!model.view.isWhole && !model.view.isNarrowed)
    }

    @Test func pagesThatCannotWorkYetSayWhy() async throws {
        let model = try await library()
        let albums = AlbumsModel(folium: model.folium)
        for page in ExplorePage.allCases where page.missing != nil {
            #expect(await albums.facets(of: page, in: LibraryView()).isEmpty)
        }
        // They stand together at the end of the sidebar, and no page is lost or there twice.
        let sections = ExplorePage.sections
        #expect(sections.last?.pages.allSatisfy { $0.missing != nil } == true)
        #expect(sections.dropLast().flatMap(\.pages).allSatisfy { $0.missing == nil })
        #expect(sections.flatMap(\.pages).count == ExplorePage.allCases.count)
        #expect(Set(sections.flatMap(\.pages)) == Set(ExplorePage.allCases))
    }

    @Test func exploreAndTheCatalogKeepTheirOwnSurroundings() async throws {
        let navigator = Navigator(library: try await library())
        navigator.showsInspector = false
        navigator.open(Module.explore)
        #expect(navigator.layout == .adaptive && !navigator.showsFilters && !navigator.hasTimeline)
        navigator.showsInspector = true
        navigator.showInCatalog()
        #expect(navigator.layout == .uniform && !navigator.showsInspector && navigator.hasTimeline)
        await navigator.goBack()
        #expect(navigator.module == .explore && navigator.showsInspector)
    }
}

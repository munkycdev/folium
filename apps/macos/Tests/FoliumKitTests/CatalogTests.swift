import Foundation
import FoliumKit
import Testing

/// What docs/PRODUCT.md asks of the Catalog, without a window.
@MainActor
struct CatalogTests {
    func library() async throws -> LibraryModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let model = LibraryModel(folium: folium, shrink: { $0 })
        await model.scanArchive()
        return model
    }

    func captures(_ model: LibraryModel) async -> [Int64] {
        await model.look(at: 0..<model.total)
        return (0..<model.total).compactMap { model.item(at: $0)?.capture }
    }

    // MARK: Selection and marks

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

    @Test func theLightboxCollectsAcrossPlaces() async throws {
        let model = try await library()
        // The latest photo is a video, and this one is not.
        let first = await captures(model)[1]
        model.select(1)
        await model.toggleLightbox()
        #expect(model.isInLightbox)
        await model.show(.videos)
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
        await model.setKeyword("Seashell")
        #expect(model.details?.keywords == ["Seashell"])
        await model.find("seash")
        #expect(model.total == 1)
        model.select(0)
        await model.setKeyword("seashell", on: false)
        #expect(model.total == 0)
        await model.undoLast()
        #expect(model.total == 1)
    }

    // MARK: Filters and orders

    @Test func theSidebarPromisesWhatTheGridShows() async throws {
        let model = try await library()
        model.select(0)
        await model.rate(2)
        let tally = try #require(model.tally)
        for section in LibrarySection.listed {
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
        for format in PhotoFormat.allCases {
            await model.narrow { $0.filters.format = format }
            formats += model.total
        }
        #expect(formats >= everything, "every photo has some format")
    }

    func names(_ model: LibraryModel) async -> [String] {
        await model.look(at: 0..<model.total)
        return (0..<model.total).compactMap { model.item(at: $0)?.name }
    }

    @Test func aFilterFindsWhatItsSmartAlbumWouldHold() async throws {
        let model = try await library()
        await model.find("dscf6")
        await model.narrow { $0.filters.format = .jpeg }
        let rule = try #require(model.view.rule)
        #expect(try model.folium.ruleCount(rule: rule).photos == UInt32(model.total))
        await model.show(.lightbox)
        #expect(model.view.rule == nil, "the Lightbox is not a rule")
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
        #expect(model.selection == nil && model.position == 0)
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
        navigator.toggleCompare()
        #expect(navigator.overlay == nil, "there is nothing to compare")
        model.select(0)
        model.toggle(1)
        navigator.toggleFocus()
        navigator.toggleCompare()
        #expect(navigator.overlay == .compare)
        #expect(navigator.escape() && navigator.isFocused && navigator.overlay == nil)
        #expect(navigator.escape() && !navigator.isFocused && !navigator.escape())
        await model.sort(.name)
        #expect(!navigator.hasTimeline)
        await navigator.toggleTimeline()
        #expect(navigator.hasTimeline && model.view.order == .newest)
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

    @Test func pagesThatCannotWorkYetSayWhy() async throws {
        let model = try await library()
        let albums = AlbumsModel(folium: model.folium)
        for page in ExplorePage.allCases where page.missing != nil {
            #expect(await albums.facets(of: page, in: LibraryView()).isEmpty)
        }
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

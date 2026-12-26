import Foundation
import FoliumBindings
import FoliumKit
import Testing

@MainActor
struct AlbumsModelTests {
    /// The scanned sample library with its drive disconnected.
    func albums(month: UInt8 = 12, day: UInt8 = 20) async throws -> AlbumsModel {
        let folium = try Folium.synthetic(catalogPath: nil)
        folium.simulateSampleLibrary()
        folium.simulateArchive(volume: "field")
        let library = LibraryModel(folium: folium, shrink: { $0 })
        await library.scanArchive()
        await library.confirmPairs()
        folium.simulateArchive(volume: nil)
        let model = AlbumsModel(folium: folium, today: { DayOfYear(month: month, day: day) })
        await model.refresh()
        return model
    }

    func photos(_ model: AlbumsModel, _ scope: LibraryScope) async -> [Int64] {
        let library = LibraryModel(folium: model.folium, shrink: { $0 })
        await library.reload()
        await library.show(scope)
        await library.look(at: 0..<library.total)
        return (0..<library.total).compactMap { library.item(at: $0)?.capture }
    }

    @Test func aRefusalIsASentence() async throws {
        #expect(FoliumError.Refused(message: "catalog: an album needs a name").sentence == "An album needs a name.")
        #expect(FoliumError.Refused(message: "The card is gone.").sentence == "The card is gone.")
        #expect(FoliumError.Refused(message: "").sentence.isEmpty)
    }

    /// ADR 005: a suggestion becomes a Smart Album in one action, with its rule.
    @Test func aSuggestionIsSavedInOneAction() async throws {
        let model = try await albums()
        await model.explore()
        let found = try #require(model.discoveries)
        let english = Locale(identifier: "en_US")
        #expect(found.map { $0.title(locale: english) }
            == ["Around December 20", "Jul 19, 2026", "Oct 10, 2025", "With the XF90mmF2 R LM WR", "Long exposures"])
        for discovery in found {
            #expect(await photos(model, .rule(discovery.rule, "x")).count == Int(discovery.photos))
            #expect(!(model.covers[discovery.key] ?? []).isEmpty)
            #expect(!discovery.reason.isEmpty)
        }
        let first = found[0]
        let id = try #require(await model.save(first))
        #expect(model.albums.map(\.name) == [first.title])
        #expect(model.counts[id]?.photos == first.photos)
        #expect(model.discoveries?.contains { $0.key == first.key } == false)
        #expect(try model.folium.albumRule(id: id) == first.rule)
        let kept = await photos(model, .album(id))
        #expect(await photos(model, .rule(first.rule, "x")) == kept)
    }

    /// Working suggestions out takes time, and an answer from before must not win.
    @Test func aSavedSuggestionDoesNotComeBack() async throws {
        let model = try await albums()
        await model.explore()
        let first = try #require(model.discoveries?.first)
        for pause in 0..<20 {
            await model.createAlbum("Any \(pause)")
            async let earlier: Void = model.explore()
            try await Task.sleep(for: .microseconds(300 * pause))
            await model.dismiss(first)
            await earlier
            #expect(model.discoveries?.contains { $0.key == first.key } == false)
            await model.undoLast()
        }
    }

    @Test func aDismissedSuggestionStaysAwayUntilUndone() async throws {
        let model = try await albums()
        await model.explore()
        let first = try #require(model.discoveries?.first)
        await model.dismiss(first)
        #expect(model.discoveries?.contains { $0.key == first.key } == false)
        #expect(model.undo?.title == "Undo Dismiss")
        await model.undoLast()
        await model.explore()
        #expect(model.discoveries?.first == first)
        #expect(model.undo == nil)
    }

    @Test func exceptionsAreExplainedAndUndone() async throws {
        let model = try await albums()
        model.startEditing()
        model.editing?.name = "RAW"
        model.editing?.draft = RuleDraft(editing: .condition(criterion: .kind(kind: .raw)))
        await model.countDraft()
        let expected = try #require(model.editing?.count?.photos)
        let id = try #require(await model.saveDraft())
        #expect(model.editing == nil && model.counts[id]?.photos == expected)
        let album = try #require(model.album(id))
        let members = await photos(model, .album(id))
        let other = try #require(await photos(model, .section(.videos)).first)
        #expect(model.belonging(of: other, in: id)?.headline == "It does not match the rule.")

        await model.choose(.include, for: [other], in: album)
        await model.choose(.exclude, for: [members[0]], in: album)
        #expect(Set(await photos(model, .album(id))) == Set(members.dropFirst()).union([other]))
        #expect(model.belonging(of: other, in: id)?.headline == "You always include this photo.")
        #expect(model.undo?.title == "Undo Take Out of “RAW”")
        await model.undoLast()
        #expect(Set(await photos(model, .album(id))) == Set(members).union([other]))
        let why = try #require(model.belonging(of: members[0], in: id))
        #expect(why.headline == "It matches the rule.")
        #expect(why.reasons.map { $0.account(model.choices) }.first?.hasPrefix("RAW file: yes (DSCF") == true)
        #expect(why.reasons.allSatisfy { $0.helps })
    }

    @Test func whatIsNotKnownIsShownApart() async throws {
        let model = try await albums()
        model.startEditing()
        model.editing?.name = "Not the Fuji"
        let fuji = try #require(model.choices.cameras.first)
        let rule = SmartRule.noneOf(rules: [.condition(criterion: .camera(name: fuji))])
        model.editing?.draft = RuleDraft(editing: rule)
        let id = try #require(await model.saveDraft())
        let count = try #require(model.counts[id])
        let scans = await photos(model, .album(id, undecided: true))
        #expect(count.undecided > 0 && scans.count == Int(count.undecided))
        #expect(model.belonging(of: scans[0], in: id)?.byRule == .unknown)
        #expect(count.account.contains("cannot be decided"))
    }

    @Test func theEditorKeepsWhatCannotBeSaved() async throws {
        let model = try await albums()
        model.startEditing()
        model.editing?.draft = .group(.allOf, [])
        await model.countDraft()
        #expect(model.editing?.count == nil && model.editing?.problem?.contains("no conditions") == true)
        model.editing?.draft = RuleDraft(editing: .condition(criterion: .archived(wanted: true)))
        #expect(await model.saveDraft() == nil, "it has no name")
        #expect(model.editing?.problem?.contains("needs a name") == true)
        model.editing?.name = "Safe"
        let id = try #require(await model.saveDraft())

        // Changing it can be undone, name and rule together.
        model.startEditing(try #require(model.album(id)))
        model.editing?.draft = RuleDraft(editing: .condition(criterion: .archived(wanted: false)))
        model.editing?.name = " "
        #expect(await model.saveDraft() == nil)
        let kept = SmartRule.allOf(rules: [.condition(criterion: .archived(wanted: true))])
        #expect(try model.folium.albumRule(id: id) == kept, "half a change is none")
        model.editing?.name = "Unsafe"
        await model.saveDraft()
        #expect(model.album(id)?.name == "Unsafe" && model.counts[id]?.photos == 0)
        await model.undoLast()
        #expect(model.album(id)?.name == "Safe" && (model.counts[id]?.photos ?? 0) > 0)
    }

    @Test func anAlbumIsPutAwayAndComesBackAsItWas() async throws {
        let model = try await albums()
        let some = Array(await photos(model, .section(.all)).prefix(3))
        let id = try #require(await model.createAlbum("Best", with: some))
        #expect(await photos(model, .album(id)) == some)
        let album = try #require(model.album(id))
        let library = LibraryModel(folium: model.folium, shrink: { $0 })
        await library.show(.album(id))
        library.select(1)
        let captured = library.item(at: 1)?.captured
        await model.choose(.unsaid, for: [some[1]], in: album)
        #expect(model.counts[id]?.photos == 2)
        // The inspector still speaks about the photo that has just left the grid.
        await library.refresh()
        #expect(library.total == 2 && library.selectedIndex == nil && library.selection == some[1])
        #expect(captured != nil && library.details?.captured == captured)
        await model.undoLast()
        await model.putAway(album)
        #expect(model.albums.isEmpty && model.putAway.map(\.id) == [id])
        await model.undoLast()
        #expect(model.albums.map(\.id) == [id] && model.counts[id]?.photos == 3)
        await model.createAlbum("   ")
        #expect(model.message != nil && model.albums.count == 1)
    }

    @Test func aDraftIsTheRuleItCameFrom() throws {
        let day = DayOfYear(month: 12, day: 24)
        let rule = SmartRule.allOf(rules: [
            .condition(criterion: .kind(kind: .raw)),
            .noneOf(rules: [.condition(criterion: .timeOfYear(from: day, to: day))]),
            .anyOf(rules: [.condition(criterion: .name(text: "a")), .condition(criterion: .name(text: "b"))]),
        ])
        var draft = RuleDraft(editing: rule)
        #expect(draft.rule == rule)
        draft.remove(draft.parts[2].parts[0].id)
        draft.remove(draft.parts[1].id)
        #expect(draft.rule == .allOf(rules: [
            .condition(criterion: .kind(kind: .raw)),
            .anyOf(rules: [.condition(criterion: .name(text: "b"))]),
        ]))
        for kind in CriterionKind.allCases {
            let empty = RuleChoices(cameras: [], lenses: [], keywords: [], sources: [])
            #expect(RuleCriterion.starting(kind, with: empty).kind == kind)
        }
    }

    @Test func conditionsInWords() {
        let english = Locale(identifier: "en_US")
        func words(_ criterion: RuleCriterion) -> String { criterion.phrase(locale: english) }
        #expect(words(.iso(range: ValueRange(low: 1600, high: nil))) == "ISO 1600 or more")
        #expect(words(.aperture(range: ValueRange(low: 2, high: 2.8))) == "Aperture ƒ/2 to ƒ/2.8")
        #expect(words(.exposure(range: ValueRange(low: nil, high: 0.004))) == "Exposure 1/250 s or less")
        #expect(words(.taken(from: "2025-07-01", before: "2025-07-02"))
            == "Taken on Jul 1, 2025")
        #expect(words(.taken(from: "2025-07-01", before: "2025-07-03"))
            == "Taken from Jul 1, 2025 until before Jul 3, 2025")
        #expect(words(.taken(from: "2025", before: "")) == "Taken from 2025 on")
        #expect(words(.timeOfYear(from: DayOfYear(month: 12, day: 30), to: DayOfYear(month: 2, day: 29)))
            == "Taken from December 30 to February 29, any year")
        #expect(words(.timeOfDay(from: 22, to: 4)) == "Taken between 22:00 and 04:00")
    }

    /// Numbers are typed the way cameras and people write them.
    @Test func typedNumbers() {
        #expect(TypedNumber.value(" ") == nil)
        #expect(TypedNumber.value("2,8") == 2.8)
        #expect(TypedNumber.value("1/250") == 0.004)
        for wrong in ["1/", "/2", "1/0", "1/2/3", "fast", "-3"] {
            #expect((TypedNumber.value(wrong) ?? 0) < 0, "\(wrong)")
        }
        for shown in ["1/250", "8", "0.5", "2.8", ""] {
            #expect(TypedNumber.text(TypedNumber.value(shown)) == shown)
        }
    }
}

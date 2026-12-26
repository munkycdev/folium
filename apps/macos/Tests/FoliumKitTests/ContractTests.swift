import Foundation
import FoliumKit
import Testing

/// One case from `checks/import_contract.py --cases`.
struct ContractCase: Decodable {
    let name: String
    let decision: String
    let mounted: String
    let inputs: [String: String]
    let existing: [String]
    let fault: String?

    enum CodingKeys: String, CodingKey {
        case name = "case"
        case decision, mounted, inputs, existing, fault
    }
}

func contractCases() throws -> [ContractCase] {
    let path = try #require(ProcessInfo.processInfo.environment["FOLIUM_CASES"],
                            "run through tools/app.py")
    return try JSONDecoder().decode([ContractCase].self, from: Data(contentsOf: URL(filePath: path)))
}

@MainActor
private func trace(of model: ImportModel) throws -> [[String]] {
    try JSONDecoder().decode([[String]].self, from: Data(model.folium.simulatedTrace().utf8))
}

/// Plays the contract through the view model, as button presses would, and
/// leaves the trace for `checks/import_contract.py --check`.
@MainActor
@Test func theContractHoldsThroughTheViewModel() async throws {
    var traces: [String: Any] = [:]
    for one in try contractCases() {
        let model = ImportModel(folium: try Folium.synthetic(catalogPath: nil))
        try model.folium.simulateAlreadyArchived(names: one.existing)
        model.folium.simulateCorruptReadBack(corrupt: one.fault == "corrupt-readback")
        var before = 0
        if one.decision == "waiting-for-resume" {
            model.simulateCardInserted()
            await model.settle()
            model.importNew()
            await model.settle()
            model.simulateCardRemoved()
            await model.settle()
            // What the case expects begins at the pull. Before it the card was approved, and may be read.
            let early = try trace(of: model)
            #expect(early.allSatisfy { $0.first == "source-read" })
            before = early.count
        }
        model.simulateArchive(one.mounted)
        model.simulateCardInserted()
        await model.settle()
        switch one.decision {
        case "dismiss": model.leaveAlone()
        case "new": model.importNew()
        case "selected":
            model.chooseItems()
            model.picker?.selection = Set(one.inputs.keys)
            model.importSelected()
        default: break
        }
        await model.settle()
        traces[one.name] = Array(try trace(of: model).dropFirst(before))
    }
    // Printed, not saved: nothing in this package writes files.
    let json = try JSONSerialization.data(withJSONObject: traces)
    print("FOLIUM-TRACES " + String(decoding: json, as: UTF8.self))
}

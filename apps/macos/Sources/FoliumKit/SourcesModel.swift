import FoliumBindings
import Foundation
import Observation

/// Drives the screen of connected sources.
@MainActor
@Observable
public final class SourcesModel {
    public private(set) var sources: [SourceReport] = []
    public private(set) var isChecking = false
    public private(set) var message: String?

    public let folium: Folium

    public init(folium: Folium) {
        self.folium = folium
        refresh()
    }

    /// Reads what is known. Nothing is asked of any source.
    public func refresh() {
        do {
            let now = try folium.sourceReports()
            if now != sources { sources = now }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Asks every source for news and copies what is new. A drive that is away
    /// holds up the copying, not the asking.
    public func check() async {
        await run { try $0.checkSources() }
    }

    /// Tries the files that stopped again. Copies already on the archive stay.
    public func retry(_ source: SourceReport) async {
        await run { _ = try $0.retrySource(id: source.id) }
    }

    private func run(_ command: @escaping @Sendable (Folium) throws -> Void) async {
        guard !isChecking else { return }
        isChecking = true
        let folium = folium
        let result = await Task.detached {
            Result {
                try command(folium)
                _ = try folium.work(paceMs: 0)
            }
        }.value
        isChecking = false
        message = nil
        if case .failure(let error) = result { message = error.localizedDescription }
        refresh()
    }

    // MARK: Synthetic services

    public func simulateSources() async {
        await run { try $0.simulateSources() }
    }

    public func simulateGapsFilled() async {
        folium.simulateGapsFilled()
        await check()
    }
}

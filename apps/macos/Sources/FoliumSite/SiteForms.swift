import Foundation

/// What the site can be asked. There is no other request.
public enum SiteRequest: Sendable, Equatable {
    /// Which number the journal takes next.
    case look
    case read(UInt64)
    /// The text of an entry. It is signed here.
    case addEntry(UInt64, String)
    /// A picture by its checksum.
    case getPicture(String)
    case addPicture(String, Data)
}

public struct SiteAnswer: Sendable, Equatable {
    public let status: Int
    public let body: Data

    public init(status: Int, body: Data) { (self.status, self.body) = (status, body) }
}

/// The key of the Mac that may publish. Its private half never leaves the place where it is.
public protocol Publisher: Sendable {
    /// As DER, which is what the site knows.
    var publicHalf: Data { get }
    func sign(_ text: Data) throws -> Data
    func hasSigned(_ text: Data, with signature: Data) -> Bool
    /// SHA-256 in small letters.
    func checksum(_ data: Data) -> String
}

/// How a request to the site looks (`PublisherKeys.cs` reads it).
struct SiteForms: Sendable {
    static let journal = "/publish/journal", pictures = "/publish/pictures/"
    private static let entry = "folium-entry-1"

    struct Form: Equatable {
        let method, path: String
        let headers: [String: String]
        var body: Data?
    }

    private let publisher: any Publisher
    /// How the site calls the key.
    private let id: String

    init(_ publisher: any Publisher) {
        (self.publisher, id) = (publisher, String(publisher.checksum(publisher.publicHalf).prefix(16)))
    }

    /// Nil for something that the site would never take, and if the key can't be used now.
    func form(of request: SiteRequest, at time: Date) -> Form? {
        switch request {
        case .look: signed("GET", Self.journal, nil, time)
        case .read(let number): signed("GET", "\(Self.journal)/\(number)", nil, time)
        case .addEntry(let number, let text): seal(text).flatMap { signed("PUT", "\(Self.journal)/\(number)", $0, time) }
        case .getPicture(let name): Self.isChecksum(name) ? signed("GET", Self.pictures + name, nil, time) : nil
        case .addPicture(let name, let picture):
            publisher.checksum(picture) == name ? signed("PUT", Self.pictures + name, picture, time) : nil
        }
    }

    private func signed(_ method: String, _ path: String, _ body: Data?, _ time: Date) -> Form? {
        let sum = body.map(publisher.checksum) ?? "", seconds = String(Int64(time.timeIntervalSince1970))
        let statement = ["folium request 1", method, path, sum, seconds].joined(separator: "\n")
        guard let signature = try? publisher.sign(Data(statement.utf8)) else { return nil }
        var headers = ["Folium-Key": id, "Folium-Time": seconds, "Folium-Signature": Self.encoded(signature)]
        if body != nil { headers.merge(["Folium-Body": sum, "Content-Type": "application/octet-stream"]) { $1 } }
        return Form(method: method, path: path, headers: headers, body: body)
    }

    /// An entry as it lies in the store: its form, the key, the text and the signature.
    private func seal(_ text: String) -> Data? {
        let text = Data(text.utf8)
        guard let signature = try? publisher.sign(Self.statement(text)) else { return nil }
        return Data([Self.entry, id, Self.encoded(text), Self.encoded(signature)].joined(separator: ".").utf8)
    }

    private static func statement(_ entry: Data) -> Data { Data("\(Self.entry)\n".utf8) + entry }

    /// The site hands out an entry as it is stored and does not check its signature. One that this Mac has not signed loses
    /// its text here, so that Folium passes over it as the site does.
    func checked(_ answer: SiteAnswer, to request: SiteRequest) -> SiteAnswer {
        guard case .read = request, answer.status == 200, answer.body.starts(with: Data("folium-entry-".utf8)) else { return answer }
        let parts = String(decoding: answer.body, as: UTF8.self).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 4, parts[0] == Self.entry, parts[1] == id, let text = Self.decoded(parts[2]), let signature = Self.decoded(parts[3]),
           publisher.hasSigned(Self.statement(text), with: signature) { return answer }
        return SiteAnswer(status: 200, body: Data("folium-entry-of-another-key".utf8))
    }

    private static func isChecksum(_ name: String) -> Bool {
        name.utf8.count == 64 && name.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0) }
    }

    static func encoded(_ data: Data) -> String {
        data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }

    static func decoded(_ text: String) -> Data? {
        guard !text.contains(where: { "+/=".contains($0) }) else { return nil }
        let plain = text.replacing("-", with: "+").replacing("_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

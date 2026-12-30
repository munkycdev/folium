@testable import FoliumSite
import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import Synchronization
import Testing

/// What Folium says to its site (ADR 030). Nothing here reaches a network, and the key is made up.
@Suite(.serialized)
struct SiteTests {
    let key = PretendPublisher()
    let time = Date(timeIntervalSince1970: 1_798_000_000.9)

    @Test func eachRequestIsSignedAsTheSiteReadsIt() throws {
        let forms = SiteForms(key)
        let look = try #require(forms.form(of: .look, at: time))
        #expect(look.method == "GET" && look.path == "/publish/journal" && look.body == nil)
        #expect(look.headers == ["Folium-Key": key.id, "Folium-Time": "1798000000",
                                 "Folium-Signature": SiteForms.encoded(key.mark("folium request 1\nGET\n/publish/journal\n\n1798000000"))])
        #expect(forms.form(of: .read(7), at: time)?.path == "/publish/journal/7")

        let picture = Data("a picture".utf8), name = key.checksum(picture)
        let sent = try #require(forms.form(of: .addPicture(name, picture), at: time))
        #expect(sent.method == "PUT" && sent.path == "/publish/pictures/\(name)" && sent.body == picture)
        #expect(sent.headers["Folium-Body"] == name)
        #expect(sent.headers["Folium-Signature"] == SiteForms.encoded(key.mark("folium request 1\nPUT\n/publish/pictures/\(name)\n\(name)\n1798000000")))
        #expect(forms.form(of: .getPicture(name), at: time)?.path == "/publish/pictures/\(name)")
        // Something else than a picture by its own checksum never goes out.
        #expect(forms.form(of: .addPicture(name, Data("another".utf8)), at: time) == nil)
        for bad in ["", "..", String(repeating: "A", count: 64), String(repeating: "a", count: 63), "../journal/" + String(repeating: "a", count: 53)] {
            #expect(forms.form(of: .getPicture(bad), at: time) == nil, "\(bad)")
        }
        #expect(SiteForms(PretendPublisher(isBroken: true)).form(of: .look, at: time) == nil)
    }

    @Test func anEntryIsSealedAndRecognisedAgain() throws {
        let forms = SiteForms(key), text = #"{"form":1,"title":"Küste ÿ?>"}"#
        let sent = try #require(forms.form(of: .addEntry(3, text), at: time)), seal = try #require(sent.body)
        let parts = String(decoding: seal, as: UTF8.self).split(separator: ".").map(String.init)
        #expect(sent.path == "/publish/journal/3" && sent.headers["Folium-Body"] == key.checksum(seal))
        #expect(parts.count == 4 && parts[0] == "folium-entry-1" && parts[1] == key.id)
        #expect(SiteForms.decoded(parts[2]) == Data(text.utf8) && SiteForms.decoded(parts[3]) == key.mark("folium-entry-1\n" + text))
        #expect(!parts[2].contains { "+/=".contains($0) })

        let good = SiteAnswer(status: 200, body: seal)
        #expect(forms.checked(good, to: .read(3)) == good)
        // What another key or nobody has signed keeps its outer form and loses its text.
        let other = try #require(SiteForms(PretendPublisher("another")).form(of: .addEntry(3, text), at: time)?.body)
        let changed = Data((parts[0...1] + [SiteForms.encoded(Data("{}".utf8)), parts[3]]).joined(separator: ".").utf8)
        for bad in [other, changed, Data("folium-entry-2.a.b.c".utf8), seal + Data(".more".utf8)] {
            let answer = forms.checked(SiteAnswer(status: 200, body: bad), to: .read(3))
            #expect(answer.status == 200 && String(decoding: answer.body, as: UTF8.self) == "folium-entry-of-another-key")
        }
        // Everything else is for Folium to judge.
        for answer in [SiteAnswer(status: 404, body: Data("{}".utf8)), SiteAnswer(status: 200, body: Data("<html>".utf8))] {
            #expect(forms.checked(answer, to: .read(3)) == answer)
        }
    }

    private func ask(_ request: SiteRequest, _ answer: Answers.Answer) async -> SiteAnswer? {
        Answers.state.withLock { $0 = (answer, []) }
        return await Site(key, now: { [time] in time }, answering: [Answers.self]).ask(request)
    }

    @Test func itAsksOnlyItsOwnSite() async {
        #expect(await ask(.look, .init(body: Data("{}".utf8))) == SiteAnswer(status: 200, body: Data("{}".utf8)))
        let asked = Answers.state.withLock { $0.asked }
        #expect(asked.map { $0.url?.absoluteString } == ["https://folium.munkyc.dev/publish/journal"])
        let sent = Set((asked[0].allHTTPHeaderFields ?? [:]).keys)
        #expect(sent.isSubset(of: ["User-Agent", "Accept", "Accept-Language", "Accept-Encoding", "Folium-Key", "Folium-Time", "Folium-Signature"]), "\(sent)")
        let picture = Data("a picture".utf8)
        #expect(await ask(.addPicture(key.checksum(picture), picture), .init(status: 201)) == SiteAnswer(status: 201, body: Data()))
        #expect(Answers.state.withLock { $0.asked.map(\.httpMethod) } == ["PUT"])
        #expect(await ask(.look, .init(status: nil)) == nil, "no network")
        #expect(await ask(.look, .init(status: 401)) == SiteAnswer(status: 401, body: Data()))
        #expect(await ask(.look, .init(body: Data(count: Site.largest + 1))) == nil)
        #if canImport(Darwin)
            // Swift for Linux cannot stand in for an answer that leads elsewhere.
            _ = await ask(.look, .init(status: 302, location: "https://example.com/"))
            #expect(Answers.state.withLock { $0.asked.count } == 1, "it follows nobody to another address")
        #endif
        #expect(await ask(.getPicture("no checksum"), .init()) == nil)
        #expect(Answers.state.withLock { $0.asked.isEmpty })
    }

    @Test func nothingOfItStaysOnTheDisk() {
        let settings = Site.settings()
        #expect(settings.urlCache == nil && settings.httpCookieStorage == nil && !settings.httpShouldSetCookies && settings.urlCredentialStorage == nil)
    }
}

/// Signs with a word instead of a key.
struct PretendPublisher: Publisher {
    struct Broken: Error {}
    var word = "word", isBroken = false

    init(_ word: String = "word", isBroken: Bool = false) { (self.word, self.isBroken) = (word, isBroken) }

    var publicHalf: Data { Data(word.utf8) }
    var id: String { String(checksum(publicHalf).prefix(16)) }
    func mark(_ text: String) -> Data { Data("\(word) \(checksum(Data(text.utf8)))".utf8) }

    func sign(_ text: Data) throws -> Data {
        if isBroken { throw Broken() }
        return mark(String(decoding: text, as: UTF8.self))
    }
    func hasSigned(_ text: Data, with signature: Data) -> Bool { mark(String(decoding: text, as: UTF8.self)) == signature }

    /// SHA-256, because CryptoKit is on the Mac only.
    func checksum(_ data: Data) -> String {
        func root(_ n: Int, _ power: Double) -> UInt32 { let r = pow(Double(n), power); return UInt32((r - r.rounded(.down)) * 4_294_967_296) }
        let primes = (2...).lazy.filter { n in !(2..<n).contains { n % $0 == 0 } }.prefix(64)
        let k = primes.map { root($0, 1 / 3) }
        var h = primes.prefix(8).map { root($0, 1 / 2) }
        var bytes = [UInt8](data) + [0x80]
        while bytes.count % 64 != 56 { bytes.append(0) }
        bytes += (0..<8).map { UInt8(truncatingIfNeeded: data.count * 8 >> (56 - $0 * 8)) }
        func turn(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
        for start in stride(from: 0, to: bytes.count, by: 64) {
            var w = (0..<16).map { i in (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(bytes[start + i * 4 + $1]) } }
            for i in 16..<64 {
                let a = turn(w[i - 15], 7) ^ turn(w[i - 15], 18) ^ w[i - 15] >> 3, b = turn(w[i - 2], 17) ^ turn(w[i - 2], 19) ^ w[i - 2] >> 10
                w.append(w[i - 16] &+ a &+ w[i - 7] &+ b)
            }
            var v = h
            for i in 0..<64 {
                let e = turn(v[4], 6) ^ turn(v[4], 11) ^ turn(v[4], 25), choice = v[4] & v[5] ^ ~v[4] & v[6]
                let one = v[7] &+ e &+ choice &+ k[i] &+ w[i]
                let a = turn(v[0], 2) ^ turn(v[0], 13) ^ turn(v[0], 22), most = v[0] & v[1] ^ v[0] & v[2] ^ v[1] & v[2]
                v = [one &+ a &+ most, v[0], v[1], v[2], v[3] &+ one, v[4], v[5], v[6]]
            }
            for i in 0..<8 { h[i] = h[i] &+ v[i] }
        }
        return h.map { String(format: "%08x", $0) }.joined()
    }
}

/// Answers in place of the network and notes what was asked.
final class Answers: URLProtocol {
    struct Answer {
        var status: Int? = 200
        var body = Data()
        var location: String?
    }
    static let state = Mutex<(answer: Answer, asked: [URLRequest])>((Answer(), []))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let answer = Self.state.withLock {
            $0.asked.append(request)
            return $0.answer
        }
        guard let status = answer.status else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: answer.location.map { ["Location": $0] })!
        if let location = answer.location.flatMap({ URL(string: $0) }) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: location), redirectResponse: response)
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

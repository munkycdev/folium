import Foundation
import Security
let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "folium spike", kSecAttrAccount: "x"]
func read() -> String {
    var f: CFTypeRef?
    let s = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &f)
    return "\(s) \((f as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "-")"
}
func add(_ v: String) -> OSStatus { SecItemAdd(item.merging([kSecValueData: Data(v.utf8)]) { $1 } as CFDictionary, nil) }
SecKeychainSetUserInteractionAllowed(false)
print("home", NSHomeDirectory())
for step in CommandLine.arguments.dropFirst() {
    switch step {
    case "add": print("add", add("one"))
    case "read": print("read", read())
    case "update": print("update", SecItemUpdate(item as CFDictionary, [kSecValueData: Data("two".utf8)] as CFDictionary))
    case "delete": print("delete", SecItemDelete(item as CFDictionary))
    default:
        let done = DispatchSemaphore(value: 0)
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.httpCookieStorage = nil
        URLSession(configuration: c).dataTask(with: URL(string: step)!) { d, r, e in
            print("get", (r as? HTTPURLResponse)?.statusCode ?? 0, d.map { String(decoding: $0.prefix(60), as: UTF8.self) } ?? "-", (e as NSError?)?.localizedDescription ?? "", (e as NSError?)?.code ?? 0)
            done.signal()
        }.resume()
        done.wait()
    }
}

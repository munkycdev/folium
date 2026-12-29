import Foundation
import Security
setbuf(stdout, nil)
if ProcessInfo.processInfo.environment["ASK"] == nil { SecKeychainSetUserInteractionAllowed(false) }
let all: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "folium spike 3"]
let words = CommandLine.arguments
func own(_ a: String) -> [CFString: Any] { all.merging([kSecAttrAccount: a]) { $1 } }
var f: CFTypeRef?
let (what, a) = (words[1], words[2])
switch what {
case "add": print(what, a, SecItemAdd(own(a).merging([kSecValueData: Data("value-\(a)".utf8)]) { $1 } as CFDictionary, nil))
case "read":
    let s = SecItemCopyMatching(own(a).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &f)
    print(what, a, s, (f as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "-")
case "list":
    let s = SecItemCopyMatching(all.merging([kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 } as CFDictionary, &f)
    print(what, s, (f as? [[CFString: Any]])?.map { $0[kSecAttrAccount] ?? "?" } ?? [])
case "empty": print(what, a, SecItemUpdate(own(a) as CFDictionary, [kSecValueData: Data()] as CFDictionary))
case "other": print(what, a, SecItemUpdate(own(a) as CFDictionary, [kSecValueData: Data("gone".utf8)] as CFDictionary))
case "rename": print(what, a, SecItemUpdate(own(a) as CFDictionary, [kSecAttrAccount: a + "-removed"] as CFDictionary))
case "label": print(what, a, SecItemUpdate(own(a) as CFDictionary, [kSecAttrLabel: "removed"] as CFDictionary))
case "delete": print(what, a, SecItemDelete(own(a) as CFDictionary))
default: break
}

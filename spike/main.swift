import Foundation
import Security
setbuf(stdout, nil)
if ProcessInfo.processInfo.environment["ASK"] == nil { SecKeychainSetUserInteractionAllowed(false) }
let place = MapKeychain(service: "folium spike 4")
for step in CommandLine.arguments.dropFirst() {
    do {
        switch step {
        case "read": print("read", try place.read() ?? "nothing")
        case "forget": try place.forget(); print("forgotten")
        default: try place.keep(step); print("kept", step)
        }
    } catch { print(step, "FAILED", error) }
}

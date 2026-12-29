import Foundation
import Security
SecKeychainSetUserInteractionAllowed(false)
let place = MapKeychain(service: "folium spike 2")
for step in CommandLine.arguments.dropFirst() {
    do {
        switch step {
        case "read": print("read", try place.read() ?? "nothing")
        case "forget": try place.forget(); print("forgotten")
        default: try place.keep(step); print("kept", step)
        }
    } catch { print(step, "FAILED", error) }
}

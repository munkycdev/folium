import Foundation
import IOKit.ps

/// Asks macOS whether the Mac is plugged in, and nothing else (ADR 034). A Mac without a battery always is. If macOS does
/// not say, it counts as not plugged in. The guard keeps this file by its checksum, because IOKit can do much more.
enum Plug {
    static var isIn: Bool {
        guard let sources = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(sources)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMACPowerKey
    }
}

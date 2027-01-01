// What Tandem leaves for the apps inside it: .tandem-state in the app's home folder. Tandem's docs/apps-inside.md and
// TDAppState.h say what is where. It is only read here.
import Foundation

enum TandemState {
    static let size = 44
    /// Whether Reach is open behind another app. nil: not inside Tandem, or a layout this doesn't know.
    static func hidden(_ b: [UInt8]) -> Bool? {
        func number(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(b[at + $1]) << (8 * UInt32($1)) } }
        guard b.count >= size, number(0) == 0x5444_4131 else { return nil }
        return number(40) == 1
    }
}

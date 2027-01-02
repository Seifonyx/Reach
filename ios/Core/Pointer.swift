// The PC's pointer as the phone draws it. A finger that moves it sees it move at once, whatever the line does: the phone knows
// where it will be. Once the finger rests, and the PC has every move, the PC's word counts.
import Foundation

struct Pointer: Equatable {
    private(set) var x = 0.0, y = 0.0, on = false, shape = 0
    private var width = 1920.0, height = 1080.0, pc = CursorPlace(), number: UInt32 = 0, movedAt = -10.0, mine = false

    mutating func screen(_ w: Int, _ h: Int) { if w > 0, h > 0 { width = Double(w); height = Double(h) } }
    /// In the PC's points.
    mutating func glide(_ dx: Double, _ dy: Double, _ n: UInt32, _ t: Double) { put(x + dx, y + dy, n, t) }
    /// A place on the picture, 0 to 65535 each way.
    mutating func place(_ a: Int, _ b: Int, _ n: UInt32, _ t: Double) { put(Double(a) * (width - 1) / 65535, Double(b) * (height - 1) / 65535, n, t) }
    private mutating func put(_ a: Double, _ b: Double, _ n: UInt32, _ t: Double) {
        x = max(0, min(width - 1, a)); y = max(0, min(height - 1, b)); number = n; movedAt = t; mine = true
    }
    mutating func came(_ c: CursorPlace, _ t: Double) { pc = c; on = c.on; shape = c.shape; settle(t) }
    /// True when it went somewhere else.
    @discardableResult mutating func settle(_ t: Double) -> Bool {
        // A PC that doesn't say which moves it has (1.0) gets a little longer. And never longer than 3 s: the line may be new.
        if mine { let rest = t - movedAt; mine = rest < (pc.number == 0 ? 0.4 : 0.12) || Int32(bitPattern: pc.number &- number) < 0 && pc.number != 0 && rest < 3 }
        if mine { return false }
        let was = (x, y); x = Double(pc.x); y = Double(pc.y)
        return was != (x, y)
    }
}


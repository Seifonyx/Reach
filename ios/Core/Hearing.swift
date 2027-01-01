// The PC's sound between the network and the speaker: in order, gaps closed, and a small store that is as short as the line allows.
import Foundation

/// The packets in order. AAC ones carry the piece before as well, so one that got lost is no gap.
struct SoundPackets {
    enum Piece: Equatable { case samples([UInt8]), aac([UInt8]), gap }
    private var last: UInt32?
    private(set) var lost = 0
    mutating func take(_ p: [UInt8]) -> [Piece] {
        var r = Reader(p, at: 1); let kind = r.u8(), n = r.u32()
        guard !r.bad else { return [] }
        var out: [Piece] = [], missing = 0
        if let l = last { let d = Int32(bitPattern: n &- l); if d <= 0, d > -2000 { return [] }; missing = d > 0 && d <= 20 ? Int(d) - 1 : 0 }
        last = n
        if kind == 1 {
            let now = r.raw(r.u16()), before = r.rest()
            if r.bad || now.isEmpty { return [] }
            if missing > 0, !before.isEmpty { missing -= 1; lost += missing; out = Array(repeating: .gap, count: missing) + [.aac(before)] } else { lost += missing }
            return out + [.aac(now)]
        }
        lost += missing
        return Array(repeating: .gap, count: missing) + [.samples(r.rest())]
    }
}

/// Stereo samples on their way to the speaker. Starts playing when enough is there; runs dry: waits for a little more next time.
/// When more waits than needed it plays a trace faster until that is gone, so the sound stays close to the picture.
final class Jitter {
    static let rate = 48000
    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: Jitter.rate * 2), head = 0, count = 0      // one second, left and right in turn
    private var playing = false, target: Int, least = Int.max, looked = 0, fade: Float = 0
    private(set) var dry = 0
    var waiting: Int { lock.lock(); defer { lock.unlock() }; return count * 1000 / Jitter.rate }

    init(milliseconds: Int) { target = milliseconds * Jitter.rate / 1000 }

    func push(_ s: [Float]) {
        lock.lock(); defer { lock.unlock() }
        let n = s.count / 2, size = ring.count / 2
        if count + n > size { let d = count + n - size; head = (head + d) % size; count -= d }
        var at = (head + count) % size
        for i in 0..<n { ring[at * 2] = s[i * 2]; ring[at * 2 + 1] = s[i * 2 + 1]; at += 1; if at == size { at = 0 } }
        count += n
    }
    /// For the speaker's thread: always gives n samples for each side.
    func pull(_ n: Int, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>) {
        lock.lock(); defer { lock.unlock() }
        let size = ring.count / 2
        if !playing { if count >= target + n { playing = true; least = .max; looked = 0 } }
        if playing { least = min(least, max(0, count - n)) }
        looked += n
        var skip = 0
        if looked >= Jitter.rate {            // once a second
            if playing, least > target + Jitter.rate / 8 { let d = least - target; head = (head + d) % size; count -= d; fade = 0 }      // far behind: jump
            else if playing, least > target + Jitter.rate / 50 { skip = 1 }
            extra = skip == 1 ? least - target : 0; least = .max; looked = 0
        }
        for i in 0..<n {
            if playing, count == 0 { playing = false; dry += 1; target = min(target + Jitter.rate / 50, Jitter.rate / 4); extra = 0 }
            let aim: Float = playing ? 1 : 0
            fade += max(-0.01, min(0.01, aim - fade))
            guard playing else { left[i] = 0; right[i] = 0; continue }
            left[i] = ring[head * 2] * fade; right[i] = ring[head * 2 + 1] * fade
            head += 1; count -= 1; if head == size { head = 0 }
            if extra > 0, i % 100 == 99, count > 0 { head += 1; count -= 1; extra -= 1; if head == size { head = 0 } }
        }
    }
    private var extra = 0
}

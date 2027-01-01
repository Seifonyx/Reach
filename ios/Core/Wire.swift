// What goes over the network, the same as pc/src/Wire.cs. Change both together.
import Foundation

enum Kind { static let pair: UInt8 = 1, pairAnswer: UInt8 = 2, hello: UInt8 = 3, welcome: UInt8 = 4, data: UInt8 = 5 }
enum Inside { static let ping: UInt8 = 1, pong: UInt8 = 2, part: UInt8 = 3, partAck: UInt8 = 4, video: UInt8 = 5, videoMissing: UInt8 = 6, pointer: UInt8 = 7, report: UInt8 = 8, cursor: UInt8 = 9 }
enum Say {
    static let button: UInt8 = 1, wheel: UInt8 = 2, key: UInt8 = 3, text: UInt8 = 4, want: UInt8 = 5, needKey: UInt8 = 6, stats: UInt8 = 7, bye: UInt8 = 8
    static let screen: UInt8 = 20, shape: UInt8 = 21, pcBye: UInt8 = 22
}

struct Writer {
    private(set) var bytes: [UInt8] = []
    init() {}
    init(_ first: UInt8) { bytes = [first] }
    private func adding(_ b: [UInt8]) -> Writer { var w = self; w.bytes += b; return w }
    func u8(_ v: Int) -> Writer { adding([UInt8(truncatingIfNeeded: v)]) }
    func u16(_ v: Int) -> Writer { adding([UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)]) }
    func u32(_ v: UInt32) -> Writer { adding([UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
    func i32(_ v: Int) -> Writer { u32(UInt32(bitPattern: Int32(truncatingIfNeeded: v))) }
    func raw(_ b: [UInt8]) -> Writer { adding(b) }
    func str(_ s: String) -> Writer { let b = Array(s.utf8); return u16(b.count).raw(b) }
}

/// Reading past the end gives zeros and sets `bad`.
struct Reader {
    private let b: [UInt8]; private var i: Int; private(set) var bad = false
    init(_ b: [UInt8], at: Int = 0) { self.b = b; i = at }
    var left: Int { b.count - i }
    mutating func u8() -> Int { guard i < b.count else { bad = true; return 0 }; i += 1; return Int(b[i - 1]) }
    mutating func u16() -> Int { let a = u8(); return a << 8 | u8() }
    mutating func u32() -> UInt32 { let a = u16(); return UInt32(a) << 16 | UInt32(u16()) }
    mutating func raw(_ n: Int) -> [UInt8] { guard n >= 0, n <= left else { bad = true; return [] }; i += n; return Array(b[(i - n)..<i]) }
    mutating func rest() -> [UInt8] { raw(left) }
    mutating func str() -> String { String(decoding: raw(u16()), as: UTF8.self) }
}

struct Replay {
    private var seen: Set<UInt64> = [], top: UInt64 = 0, any = false
    mutating func take(_ n: UInt64) -> Bool {
        if any, n <= top { if top - n >= 2048 || seen.contains(n) { return false } }
        seen.insert(n); top = any ? max(top, n) : n; any = true
        if seen.count > 4096 { let t = top; seen = seen.filter { t - $0 < 2048 } }
        return true
    }
}

/// Messages that always arrive, once and in order. See pc/src/Wire.cs. The caller holds the lock.
final class Reliable {
    static let partSize = 1100, window: UInt32 = 64, maxMessage = 8 << 20
    private struct Out { let seq: UInt32, packet: [UInt8]; var sent: Int64, tries: Int }
    private var waiting: [Out] = [], flying: [Out] = []
    private var early: [UInt32: [UInt8]] = [:], message: [UInt8] = []
    private var next: UInt32 = 0, want: UInt32 = 0
    var rtt = 50
    var send: ([UInt8]) -> Void = { _ in }
    var pending: Int { waiting.count + flying.count }

    func post(_ m: [UInt8], _ now: Int64) {
        var at = 0
        repeat {
            let n = min(Self.partSize, m.count - at)
            waiting.append(Out(seq: next, packet: Writer(Inside.part).u32(next).u8(at + n == m.count ? 1 : 0).raw(Array(m[at..<(at + n)])).bytes, sent: 0, tries: 0))
            next &+= 1; at += n
        } while at < m.count
        fill(now)
    }
    private func fill(_ now: Int64) {
        while let f = waiting.first, flying.isEmpty || f.seq &- flying[0].seq < Self.window {
            var o = waiting.removeFirst(); o.sent = now; o.tries = 1
            flying.append(o); send(o.packet)
        }
    }
    func tick(_ now: Int64) {
        let wait = Int64(max(40, rtt * 2))
        for i in flying.indices where now - flying[i].sent > min(1000, wait << Int64(min(4, flying[i].tries - 1))) {
            flying[i].sent = now; flying[i].tries += 1; send(flying[i].packet)
        }
    }
    func acked(_ p: [UInt8], _ now: Int64) {
        var r = Reader(p, at: 1); let upTo = r.u32(), bits = r.u32()
        guard !r.bad else { return }
        flying.removeAll { o in
            if Int32(bitPattern: o.seq &- upTo) < 0 { return true }
            let d = o.seq &- upTo &- 1
            return d < 32 && bits >> d & 1 != 0
        }
        fill(now)
    }
    /// The messages that are whole now.
    func part(_ p: [UInt8]) -> [[UInt8]] {
        guard p.count >= 6 else { return [] }
        var r = Reader(p, at: 1); let seq = r.u32()
        let ahead = Int32(bitPattern: seq &- want)
        if ahead >= 0, ahead < Int32(Self.window) * 2 { early[seq] = p }
        var ready: [[UInt8]] = []
        while let q = early.removeValue(forKey: want) {
            want &+= 1
            if message.count + q.count > Self.maxMessage { message = []; continue }
            message += q[6...]
            if q[5] == 1 { if !message.isEmpty { ready.append(message) }; message = [] }
        }
        var bits: UInt32 = 0
        for i in 0..<UInt32(32) where early[want &+ 1 &+ i] != nil { bits |= 1 << i }
        send(Writer(Inside.partAck).u32(want).u32(bits).bytes)
        return ready
    }
}

/// The code for pairing, as the PC shows it. Forgives what looks alike.
enum Code {
    private static let letters = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static func clean(_ s: String) -> String {
        // Arabic digits count too: the keyboard may be set to them.
        String(s.uppercased().compactMap { c -> Character? in
            let d: Character = c == "O" ? "0" : c == "I" || c == "L" ? "1" : c == "U" ? "V" : c
            if letters.contains(d) { return d }
            if let n = c.wholeNumberValue, (0...9).contains(n) { return Character(String(n)) }
            return nil
        })
    }
    static func pretty(_ s: String) -> String {
        let c = Array(clean(s).prefix(16))
        return stride(from: 0, to: c.count, by: 4).map { String(c[$0..<min($0 + 4, c.count)]) }.joined(separator: "-")
    }
    /// One change in the field: the text with its dashes, and where the caret is then.
    static func edit(_ old: String, from: Int, count: Int, to new: String) -> (text: String, caret: Int) {
        let o = Array(old); var a = min(max(0, from), o.count); let b = min(o.count, a + max(0, count))
        if new.isEmpty, b - a == 1, a > 0, o[a] == "-" { a -= 1 }       // a dash goes together with the letter before it
        let before = clean(String(o[..<a]) + new), text = pretty(before + String(o[b...])), n = min(16, before.count)
        return (text, min(text.count, n + (n > 0 ? (n - (new.isEmpty ? 1 : 0)) / 4 : 0)))
    }
    static func secret(_ s: String) -> [UInt8] { Crypt.sha(Array("Reach pairing \(clean(s))".utf8)) }
}

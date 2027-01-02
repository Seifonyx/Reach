// What goes over the network, the same as pc/src/Wire.cs. Change both together.
import Foundation

enum Kind { static let pair: UInt8 = 1, pairAnswer: UInt8 = 2, hello: UInt8 = 3, welcome: UInt8 = 4, data: UInt8 = 5 }
enum Inside { static let ping: UInt8 = 1, pong: UInt8 = 2, part: UInt8 = 3, partAck: UInt8 = 4, video: UInt8 = 5, videoMissing: UInt8 = 6, pointer: UInt8 = 7, report: UInt8 = 8, cursor: UInt8 = 9, bulk: UInt8 = 10, bulkAck: UInt8 = 11, sound: UInt8 = 12, seen: UInt8 = 13 }
enum Say {
    static let button: UInt8 = 1, wheel: UInt8 = 2, key: UInt8 = 3, text: UInt8 = 4, want: UInt8 = 5, needKey: UInt8 = 6, stats: UInt8 = 7, bye: UInt8 = 8, wish: UInt8 = 9, ask: UInt8 = 10, clip: UInt8 = 11, chunk: UInt8 = 12
    static let screen: UInt8 = 20, shape: UInt8 = 21, pcBye: UInt8 = 22, answer: UInt8 = 23, pcClip: UInt8 = 24, status: UInt8 = 25, done: UInt8 = 26
}
/// What the phone asks the PC for. Each question has a number, and its answer carries the same one.
enum Ask: UInt8 { case volume = 1, power = 3, apps = 4, appIcon = 5, appStart = 6, windows = 7, windowIcon = 8, windowShow = 9, windowClose = 10, files = 11, get = 12, stop = 13, put = 14, clip = 15, status = 16 }
enum Power: UInt8 { case lock = 1, sleep = 2, restart = 3, shutDown = 4, screenOff = 5 }

struct Writer {
    private(set) var bytes: [UInt8] = []
    init() {}
    init(_ first: UInt8) { bytes = [first] }
    private func adding(_ b: [UInt8]) -> Writer { var w = self; w.bytes += b; return w }
    func u8(_ v: Int) -> Writer { adding([UInt8(truncatingIfNeeded: v)]) }
    func u16(_ v: Int) -> Writer { adding([UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)]) }
    func u32(_ v: UInt32) -> Writer { adding([UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
    func u64(_ v: Int64) -> Writer { u32(UInt32(truncatingIfNeeded: v >> 32)).u32(UInt32(truncatingIfNeeded: v)) }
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
    mutating func u64() -> Int64 { let a = u32(); return Int64(a) << 32 | Int64(u32()) }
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
/// "bulk" is the second one of a connection, for files and pictures: it looks for the line's speed by itself.
final class Reliable {
    static let partSize = 1100, window: UInt32 = 64, maxMessage = 8 << 20, most: UInt32 = 512
    private struct Out { let seq: UInt32, packet: [UInt8], last: Bool; var sent: Int64, tries: Int }
    private let bulk: Bool
    private var waiting: [Out] = [], head = 0, flying: [Out] = []
    private var early: [UInt32: [UInt8]] = [:], message: [UInt8] = []
    private var next: UInt32 = 0, want: UInt32 = 0
    private var room = 32.0, searching = true, cut: Int64 = -10000, halved: Int64 = 0, came = 0.0, lost = 0.0
    var rtt = 50, least = 50
    var send: ([UInt8]) -> Void = { _ in }
    /// Messages not yet with the other side.
    private(set) var messages = 0
    var pending: Int { waiting.count - head + flying.count }

    init(bulk: Bool = false) { self.bulk = bulk }

    func post(_ m: [UInt8], _ now: Int64) {
        var at = 0
        repeat {
            let n = min(Self.partSize, m.count - at), last = at + n == m.count
            waiting.append(Out(seq: next, packet: Writer(bulk ? Inside.bulk : Inside.part).u32(next).u8(last ? 1 : 0).raw(Array(m[at..<(at + n)])).bytes, last: last, sent: 0, tries: 0))
            next &+= 1; at += n
        } while at < m.count
        messages += 1
        fill(now)
    }
    private func fill(_ now: Int64) {
        let window = bulk ? UInt32(room) : Self.window
        while head < waiting.count, flying.isEmpty || waiting[head].seq &- flying[0].seq < window {
            var o = waiting[head]; head += 1; o.sent = now; o.tries = 1
            flying.append(o); send(o.packet)
        }
        if head > 256 || head == waiting.count { waiting.removeFirst(head); head = 0 }
    }
    private func slower(_ now: Int64, _ k: Double) {
        guard now - cut >= Int64(max(100, rtt * 3 / 2)) else { return }
        cut = now; searching = false; room = max(8, room * k)
    }
    /// Radio loses a few packets all the time. Only many, or a queue on the way, mean that the line is full.
    private var full: Bool { rtt > least + 40 || lost > 2 && lost > came * 0.08 }

    func tick(_ now: Int64) {
        let wait = Int64(max(40, rtt * 2)); var late = false
        for i in flying.indices where now - flying[i].sent > min(1000, wait << Int64(min(4, flying[i].tries - 1))) {
            flying[i].sent = now; flying[i].tries += 1; late = true; lost += 1; send(flying[i].packet)
        }
        if now - halved > Int64(max(200, rtt * 4)) { halved = now; came /= 2; lost /= 2 }
        if bulk, late, full { slower(now, 0.6) } else if bulk, !flying.isEmpty, rtt > least + 100 { slower(now, 0.8) }
    }
    func acked(_ p: [UInt8], _ now: Int64) {
        var r = Reader(p, at: 1); let upTo = r.u32(), bits = (0..<(bulk ? Int(Self.most) / 32 : 1)).map { _ in r.u32() }
        guard !r.bad else { return }
        var n = 0, top = upTo
        flying.removeAll { o in
            let d = o.seq &- upTo &- 1
            guard Int32(bitPattern: o.seq &- upTo) < 0 || d < UInt32(bits.count * 32) && bits[Int(d / 32)] >> (d % 32) & 1 != 0 else { return false }
            if o.last { messages -= 1 }
            if Int32(bitPattern: o.seq &- top) > 0 { top = o.seq }
            n += 1; return true
        }
        if bulk, n > 0 {
            came += Double(n); room = min(Double(Self.most), room + (searching ? Double(n) : Double(n) / room))
            // Later ones are there and this one isn't: it is lost, no need to wait any longer.
            for i in flying.indices {
                if Int32(bitPattern: top &- flying[i].seq) < 4 { break }
                if now - flying[i].sent > Int64(rtt * 5 / 4 + 5) { flying[i].sent = now; flying[i].tries += 1; lost += 1; send(flying[i].packet); if full { slower(now, 0.7) } else { searching = false } }
            }
        }
        fill(now)
    }
    /// The messages that are whole now.
    func part(_ p: [UInt8]) -> [[UInt8]] {
        guard p.count >= 6 else { return [] }
        var r = Reader(p, at: 1); let seq = r.u32()
        let ahead = Int32(bitPattern: seq &- want)
        if ahead >= 0, ahead < Int32(bulk ? Self.most : Self.window) * 2 { early[seq] = p }
        var ready: [[UInt8]] = []
        while let q = early.removeValue(forKey: want) {
            want &+= 1
            if message.count + q.count > Self.maxMessage { message = []; continue }
            message += q[6...]
            if q[5] == 1 { if !message.isEmpty { ready.append(message) }; message = [] }
        }
        var w = Writer(bulk ? Inside.bulkAck : Inside.partAck).u32(want)
        for k in 0..<(bulk ? Self.most / 32 : 1) {
            var bits: UInt32 = 0
            if !early.isEmpty { for i in 0..<UInt32(32) where early[want &+ 1 &+ k * 32 &+ i] != nil { bits |= 1 << i } }
            w = w.u32(bits)
        }
        send(w.bytes)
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

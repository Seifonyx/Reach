// Puts the picture together from its packets, in order, and asks for what is missing. No clock and no network in here.
import Foundation

struct Picture { let number: UInt32, key: Bool, at: UInt32, data: [UInt8] }

final class Frames {
    private final class Half { var parts: [[UInt8]?], have = 0, key: Bool, at: UInt32, last: Int64, asked: Int64 = 0, times: Int64 = 0, began: Int64
        init(_ n: Int, _ key: Bool, _ at: UInt32, _ now: Int64) { parts = .init(repeating: nil, count: n); self.key = key; self.at = at; last = now; began = now } }
    private var halves: [UInt32: Half] = [:]
    private var gone: [UInt32: (began: Int64, asked: Int64, times: Int64)] = [:]     // not one packet of it came
    private var next: UInt32?                                          // nil: waiting for a whole picture
    private var latest: UInt32 = 0, askedKey: Int64 = -10_000
    private(set) var parts = 0, lost = 0                               // since the last report
    var rtt = 20
    // While the Wi-Fi stops, nothing is lost, it only waits. This clock nearly stands still then: nobody asks for what is on its
    // way anyway, and no picture is given up too early.
    private var flow: Int64 = 0, flowAt: Int64?
    private func clock(_ now: Int64, quiet: Int64) -> Int64 {
        let d = max(0, now - (flowAt ?? now)); if flowAt == nil { flow = now }
        flowAt = now; flow += quiet < 40 ? d : d / 4
        return flow
    }
    /// Up to which picture packets are here, for the PC: its last packet tells it.
    private(set) var seen: UInt32 = 0

    private func older(_ a: UInt32, _ b: UInt32) -> Bool { Int32(bitPattern: a &- b) < 0 }

    /// One video packet. Gives the pictures that can be shown now, in order.
    func add(_ p: [UInt8], _ real: Int64) -> [Picture] {
        guard p.count > 16 else { return [] }
        let now = clock(real, quiet: 0)
        var r = Reader(p, at: 1)
        let f = r.u32(), i = r.u16(), n = r.u16(), key = r.u8() == 1, at = r.u32()
        guard n > 0, n <= 4000, i < n else { return [] }
        if i == n - 1, older(seen, f) { seen = f }
        if let next, older(f, next) { return [] }
        parts += 1
        if older(latest, f) { latest = f }
        gone[f] = nil
        let h = halves[f] ?? Half(n, key, at, now)
        halves[f] = h
        guard h.parts.count == n, h.parts[i] == nil else { return [] }
        h.parts[i] = Array(p[16...]); h.have += 1; h.last = now
        return ready()
    }

    /// The PC said how far it is, in case the last picture got lost whole.
    func heard(latest f: UInt32) { if older(latest, f) { latest = f } }

    private func ready() -> [Picture] {
        var out: [Picture] = []
        // A whole picture needs none before it: jump to the newest one that is complete.
        if let k = halves.filter({ $0.value.key && $0.value.have == $0.value.parts.count }).keys.max(by: { older($0, $1) }), next == nil || older(next!, k) { next = k; drop(before: k) }
        while let n = next, let h = halves[n], h.have == h.parts.count {
            out.append(Picture(number: n, key: h.key, at: h.at, data: h.parts.flatMap { $0! }))
            halves[n] = nil; next = n &+ 1
        }
        return out
    }
    private func drop(before k: UInt32) { halves = halves.filter { !older($0.key, k) }; gone = gone.filter { !older($0.key, k) } }

    /// What to ask the PC for now: packets, and whether a whole picture is needed.
    /// quiet: how long nothing at all came from the PC.
    func missing(_ real: Int64, quiet: Int64 = 0) -> (packets: [[UInt8]], needKey: Bool) {
        let now = clock(real, quiet: quiet)
        var ask: [[UInt8]] = []
        // Nothing comes at all: the Wi-Fi stopped, and each question now would only bring everything twice later.
        if quiet >= 30 { return ([], false) }
        let again = Int64(max(15, rtt + 10))
        func needKey() -> Bool { if now - askedKey > max(250, Int64(rtt * 2)) { askedKey = now; return true }; return false }
        guard let next else {
            // Nothing can be shown before a whole picture is here; the parts of one on its way still count.
            for (f, h) in halves where h.key && h.have < h.parts.count { want(f, h, now, again, &ask) }
            return (ask, halves.contains { $0.value.key } ? false : needKey())
        }
        if older(next &+ 120, latest) { self.next = nil; halves = [:]; gone = [:]; return ([], needKey()) }
        // Too long: a whole picture is asked for. What is here stays all the same, and the missing rest may still be sooner.
        var late = false
        // Once a whole one is on its way, nothing before it is worth a packet.
        let key = halves.filter { $0.value.key && !older($0.key, next) }.keys.max { older($0, $1) }
        var f = key ?? next
        while !older(latest, f) {
            if let h = halves[f] {
                if h.have < h.parts.count {
                    if now - h.began > 400, key == nil { late = true }
                    want(f, h, now, again, &ask)
                }
            } else {
                var g = gone[f] ?? (now, 0, 0)
                if now - g.began > 400, key == nil { late = true }
                if now - g.began >= 5, now - g.asked > again << min(max(0, g.times - 1), 3) {
                    if g.asked == 0 { lost += 1 }
                    g.asked = now; g.times += 1
                    ask.append(packet(f, Array(0..<20)))
                }
                gone[f] = g
            }
            f = f &+ 1
        }
        return (ask, late && needKey())
    }
    private func want(_ f: UInt32, _ h: Half, _ now: Int64, _ again: Int64, _ ask: inout [[UInt8]]) {
        // Packets overtake each other a little, so a gap counts after 5 ms of silence, or once a newer picture began.
        guard now - h.last >= (older(f, latest) ? 5 : 12), now - h.asked > again << min(max(0, h.times - 1), 3) else { return }
        let m = h.parts.indices.filter { h.parts[$0] == nil }
        if h.asked == 0 { lost += m.count }
        h.asked = now; h.times += 1
        for at in stride(from: 0, to: min(m.count, 1000), by: 200) { ask.append(packet(f, Array(m[at..<min(at + 200, m.count)]))) }
    }
    private func packet(_ f: UInt32, _ m: [Int]) -> [UInt8] { m.reduce(Writer(Inside.videoMissing).u32(f).u8(m.count)) { $0.u16($1) }.bytes }

    /// Percent of packets that got lost since the last time this was asked.
    func takeLoss() -> Int { defer { parts = 0; lost = 0 }; return parts + lost == 0 ? 0 : min(100, lost * 100 / (parts + lost)) }

    /// The next picture has to be a whole one (the decoder gave up, or the app was away).
    func startOver() { next = nil; halves = [:]; gone = [:]; askedKey = -10_000 }
}

/// H.264 as the PC sends it (units after 0 0 1) to what Apple's decoder takes (units after their length).
enum H264 {
    static func units(_ d: [UInt8]) -> [Range<Int>] {
        var r: [Range<Int>] = [], start = -1, i = 0
        let n = d.count
        d.withUnsafeBufferPointer { p in
            while i + 2 < n {
                if p[i + 2] > 1 { i += 3; continue }
                if p[i] == 0, p[i + 1] == 0, p[i + 2] == 1 {
                    if start >= 0 { var e = i; while e > start, p[e - 1] == 0 { e -= 1 }; if e > start { r.append(start..<e) } }
                    start = i + 3; i += 3
                } else { i += 1 }
            }
        }
        if start >= 0, start < n { r.append(start..<n) }
        return r
    }
    /// The stream's description (when this picture has it) and the picture itself.
    static func split(_ d: [UInt8]) -> (sps: [UInt8]?, pps: [UInt8]?, picture: [UInt8]) {
        var sps: [UInt8]?, pps: [UInt8]?, out: [UInt8] = []
        out.reserveCapacity(d.count + 16)
        for u in units(d) {
            switch d[u.lowerBound] & 31 {
            case 7: sps = Array(d[u])
            case 8: pps = Array(d[u])
            case 9, 6: break                                  // separators and remarks
            default:
                let n = UInt32(u.count)
                out += [UInt8(n >> 24), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)]; out += d[u]
            }
        }
        return (sps, pps, out)
    }
}

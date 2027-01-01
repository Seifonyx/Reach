// The phone's half of the handshakes in pc/src/Noise.cs: it starts both.
import Foundation

struct Noise {
    private var ck: [UInt8], h: [UInt8], k: [UInt8] = [], n: UInt64 = 0

    init(_ name: String) {
        h = Array(name.utf8); h += [UInt8](repeating: 0, count: 32 - h.count)
        ck = h
        mixHash(Array("Reach 1".utf8))
    }
    static func hkdf(_ ck: [UInt8], _ d: [UInt8], _ count: Int) -> [[UInt8]] {
        let t = Crypt.hmac(ck, d)
        var r: [[UInt8]] = [], last: [UInt8] = []
        for i in 1...count { last = Crypt.hmac(t, last + [UInt8(i)]); r.append(last) }
        return r
    }
    mutating func mixHash(_ d: [UInt8]) { h = Crypt.sha(h + d) }
    mutating func mixKey(_ d: [UInt8]) { let r = Noise.hkdf(ck, d, 2); ck = r[0]; k = r[1]; n = 0 }
    mutating func mixKeyAndHash(_ d: [UInt8]) { let r = Noise.hkdf(ck, d, 3); ck = r[0]; mixHash(r[1]); k = r[2]; n = 0 }
    mutating func seal(_ d: [UInt8]) -> [UInt8] { let c = Gcm(k).seal(n, d, head: h); n += 1; mixHash(c); return c }
    mutating func open(_ c: [UInt8]) -> [UInt8]? { guard let d = Gcm(k).open(n, c[...], head: h) else { return nil }; n += 1; mixHash(c); return d }
    func split() -> [[UInt8]] { Noise.hkdf(ck, [], 2) }
}

/// A greeting sent once (the same bytes as often as needed) and what is needed to read its answer.
struct Greeting {
    let packet: [UInt8]
    private let noise: Noise, mine: KeyPair, me: KeyPair?

    /// Pairing: both know the code. Hands over the phone's lasting key.
    static func pair(code: String, me: KeyPair, name: String) -> Greeting {
        var s = Noise("Noise_NNpsk0_P256_AESGCM_SHA256"); let e = KeyPair()
        s.mixKeyAndHash(Code.secret(code)); s.mixHash(e.pub); s.mixKey(e.pub)
        let d = s.seal(me.pub + Writer().str(name).bytes)
        return Greeting(packet: [Kind.pair] + e.pub + d, noise: s, mine: e, me: nil)
    }
    /// The PC's lasting key and its name.
    func readPair(_ p: [UInt8]) -> (key: [UInt8], name: String)? {
        guard p.count >= 1 + 64 + 64 + 2 + 16, p[0] == Kind.pairAnswer else { return nil }
        var s = noise; let e = Array(p[1..<65])
        s.mixHash(e); s.mixKey(e)
        guard let a = mine.agree(e) else { return nil }
        s.mixKey(a)
        guard let d = s.open(Array(p[65...])) else { return nil }
        var r = Reader(d); let key = r.raw(64), name = r.str()
        return r.bad ? nil : (key, name)
    }

    static func hello(pc: [UInt8], me: KeyPair, id: UInt32) -> Greeting? {
        var s = Noise("Noise_IK_P256_AESGCM_SHA256"); let e = KeyPair()
        s.mixHash(pc); s.mixHash(e.pub)
        guard let es = e.agree(pc), let ss = me.agree(pc) else { return nil }
        s.mixKey(es)
        let a = s.seal(me.pub)
        s.mixKey(ss)
        let b = s.seal(Writer().u8(2).u32(id).bytes)
        return Greeting(packet: [Kind.hello] + e.pub + a + b, noise: s, mine: e, me: me)
    }
    func readWelcome(_ p: [UInt8]) -> (send: Gcm, receive: Gcm, id: UInt32, name: String)? {
        guard let me, p.count >= 1 + 64 + 16, p[0] == Kind.welcome else { return nil }
        var s = noise; let e = Array(p[1..<65])
        s.mixHash(e)
        guard let ee = mine.agree(e), let se = me.agree(e) else { return nil }
        s.mixKey(ee); s.mixKey(se)
        guard let d = s.open(Array(p[65...])) else { return nil }
        var r = Reader(d); let ver = r.u8(), id = r.u32(), name = r.str()
        guard !r.bad, ver == 2 else { return nil }
        let k = s.split()
        return (Gcm(k[0]), Gcm(k[1]), id, name)
    }
}

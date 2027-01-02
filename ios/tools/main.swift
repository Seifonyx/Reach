// Tests of ios/Core on Linux or a Mac, and the same code against the real PC program.
//   coretest                     all checks
//   coretest live <code> <pc address> <seconds>   pairs, opens, counts pictures, clicks, types
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)
var right = 0, all = 0
func check(_ what: String, _ ok: Bool) { all += 1; if ok { right += 1 } else { print("WRONG: \(what)") } }
func un(_ s: String) -> [UInt8] { let c = Array(s); return stride(from: 0, to: c.count, by: 2).map { UInt8(String(c[$0...($0 + 1)]), radix: 16)! } }
func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

func crypto() {
    check("GCM of nothing", hex(Gcm([UInt8](repeating: 0, count: 32)).seal(0, [], head: [])) == "530f8afbc74536b9a963b4f1c4cb738b")
    let g = Gcm([UInt8](repeating: 0, count: 32))
    check("GCM of zeros", hex(g.seal(0, [UInt8](repeating: 0, count: 16), head: [])) == "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919")
    var s = g.seal(7, [1, 2, 3], head: [9]); check("opens", g.open(7, s[...], head: [9]) == [1, 2, 3]); check("other head", g.open(7, s[...], head: [8]) == nil)
    s[1] ^= 1; check("changed", g.open(7, s[...], head: [9]) == nil)
    check("HMAC (RFC 4231, 2)", hex(Crypt.hmac(Array("Jefe".utf8), Array("what do ya want for nothing?".utf8))) == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
    let a = KeyPair(), b = KeyPair(secret: KeyPair().secret)!
    check("both agree", a.agree(b.pub) != nil && a.agree(b.pub) == b.agree(a.pub))
    var off = b.pub; off[63] ^= 1; check("a point beside the curve", a.agree(off) == nil)
    // RFC 5903, 8.1
    let i = KeyPair(secret: un("C88F01F510D9AC3F70A292DAA2316DE544E9AAB8AFE84049C62A9C57862D1433"))!
    let r = un("D12DFB5289C8D4F81208B70270398C342296970A0BCCB74C736FC7554494BF6356FBF3CA366CC23E8157854C13C58D6AAC23F046ADA30F8353E74F33039872AB")
    check("the book's example", i.agree(r) == Crypt.sha(un("D6840F6B42F6EDAFD13116E0E12565202FEF8E9ECE7DCE03812464D04B9442DE")))
}
func wires() {
    let b = Writer(9).u16(65535).u32(0xdeadbeef).i32(-5).str("جوه Reach").bytes; var r = Reader(b, at: 1)
    check("numbers", r.u16() == 65535 && r.u32() == 0xdeadbeef && Int32(bitPattern: r.u32()) == -5 && r.str() == "جوه Reach" && !r.bad); _ = r.u8(); check("past the end", r.bad)
    var p = Replay(); check("replay", p.take(5) && !p.take(5) && p.take(3) && !p.take(3) && p.take(9000) && !p.take(5) && p.take(9000 - 2047) && !p.take(9000 - 2048))
    check("code", Code.clean("abcd-efoi 2345-678٩") == "ABCDEF0123456789" && Code.pretty("abcdef") == "ABCD-EF" && Code.secret("0l") == Code.secret("O1"))
    check("addresses", UDP.hosts(0xC0A86425, 0xffffff00).count == 253 && UDP.hosts(0xC0A86425, 0xffff0000).count == 1021 && UDP.hosts(0x08080808, 0xffffff00).isEmpty && UDP.hosts(0x0A070001, 0xffffffff).isEmpty)
}
struct Dice { var s: UInt64 = 88172645463325252; mutating func roll(_ n: Int) -> Int { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Int(s % UInt64(n)) } }
func reliable() {
    var d = Dice(); let a = Reliable(), b = Reliable(); var ab: [[UInt8]] = [], ba: [[UInt8]] = [], got: [[UInt8]] = [], sent: [[UInt8]] = []
    a.send = { ab.append($0) }; b.send = { ba.append($0) }
    for i in 0..<40 { let m = (0..<(1 + d.roll(i % 10 == 0 ? 30000 : 300))).map { _ in UInt8(d.roll(256)) }; sent.append(m); a.post(m, 0) }
    var now: Int64 = 0
    while a.pending > 0, now < 60000 {
        now += 10
        var x = ab; ab = []; if x.count > 2 { x.swapAt(0, x.count - 1) }
        for p in x where d.roll(100) >= 20 { got += b.part(p); if d.roll(10) == 0 { got += b.part(p) } }
        let y = ba; ba = []; for p in y where d.roll(100) >= 20 { a.acked(p, now) }
        a.tick(now)
    }
    check("messages arrive whole, once and in order with a fifth lost", got == sent)
}
/// The same made line as in pc/tests: 18 Mbit/s, 20 ms each way.
func bulks() {
    for lossy in [0, 2] {
        var d = Dice(); let a = Reliable(bulk: true), b = Reliable(bulk: true); var ab: [(Int64, [UInt8])] = [], ba: [(Int64, [UInt8])] = [], now: Int64 = 0, free: Int64 = 0, got = 0, sent = 0, fine = true, worst = 0
        a.send = { free = max(free, now * 1000) + 500; if d.roll(100) >= lossy, free / 1000 - now < 400 { ab.append((free / 1000 + 20, $0)) } }; b.send = { ba.append((now + 20, $0)) }; a.least = 40
        while now < 9000, got < 150 {
            while sent < 150, a.messages < 16 { a.post([UInt8(sent)] + [UInt8](repeating: 7, count: 32780), now); sent += 1 }
            let x = ab.prefix { $0.0 <= now }; ab.removeFirst(x.count); for p in x { for m in b.part(p.1) { fine = fine && m.count == 32781 && m[0] == UInt8(got); got += 1 } }
            let y = ba.prefix { $0.0 <= now }; ba.removeFirst(y.count); for p in y { a.acked(p.1, now) }
            a.rtt = 40 + Int(max(0, free / 1000 - now)); if now > 1000 { worst = max(worst, a.rtt - 40) }; if now % 5 == 0 { a.tick(now) }; now += 1
        }
        let rate = Double(got * 32781 * 8) / Double(now) / 1000
        check("files use the line (\(lossy)% lost: \(rate) of 18 Mbit/s), queue \(worst) ms", fine && got == 150 && rate > (lossy == 0 ? 10 : 7) && worst < 260)
    }
}
func sounds() {
    var p = SoundPackets(); func pcm(_ n: UInt32) -> [UInt8] { Writer(Inside.sound).u8(0).u32(n).raw([1, 2, 3, 4]).bytes }; func aac(_ n: UInt32) -> [UInt8] { Writer(Inside.sound).u8(1).u32(n).u16(1).raw([UInt8(n)]).raw([UInt8(n - 1)]).bytes }
    check("sound in order, gaps known", p.take(pcm(1)).count == 1 && p.take(pcm(4)) == [.gap, .gap, .samples([1, 2, 3, 4])] && p.take(pcm(3)).isEmpty && p.take(pcm(5)).count == 1 && p.lost == 2)
    p = SoundPackets(); check("one lost AAC piece is no gap", p.take(aac(7)) == [.aac([7])] && p.take(aac(9)) == [.aac([8]), .aac([9])] && p.take(aac(12)) == [.gap, .aac([11]), .aac([12])])
    let j = Jitter(milliseconds: 40); var l = [Float](repeating: 9, count: 480), r = l
    func play() -> Float { j.pull(480, &l, &r); return l.map(abs).max()! }
    let ten = [Float](repeating: 0.5, count: 960)
    check("silent until enough is there", play() == 0 && { j.push(ten); return play() == 0 }())
    for _ in 0..<6 { j.push(ten) }; _ = play(); j.push(ten); check("then it plays, both sides", play() == 0.5 && r[479] == 0.5)
    for _ in 0..<12 { _ = play() }; check("runs dry without noise", j.dry == 1 && play() == 0)
    for _ in 0..<40 { j.push(ten) }; let much = j.waiting; for _ in 0..<1500 { j.push(ten); _ = play() }
    check("too much waiting melts away (\(much) ms to \(j.waiting) ms)", much > 350 && j.waiting < 110 && j.dry == 1)
}
func lists() {
    let s = PCStatus(Writer().u8(1 | 2 | 8).u8(84).u8(30).str("1.0.0").str("Notes").bytes)
    check("status", s?.battery == 84 && s?.charging == true && s?.locked == true && s?.muted == false && s?.volume == 30 && s?.front == "Notes" && s?.nobody == false && PCStatus([1]) == nil)
    check("apps", AppItem.list(Writer().u16(2).str("a:x").str("Ecks").str("d:y").str("Why").bytes).map(\.name) == ["Ecks", "Why"] && AppItem.list([0, 9]).isEmpty)
    let f = FileItem.list(Writer().u16(2).u8(1).str("Pictures").str("").u64(0).u32(0).u8(0).str("a.TAR.GZ").str("").u64(5_000_000_000).u32(9).bytes, in: "C:\\")
    check("files", f.count == 2 && f[0].kind == .folder && f[0].path == "C:\\Pictures" && f[1].size == 5_000_000_000 && f[1].ending == "gz" && FileItem.join("C:\\a", "b") == "C:\\a\\b")
}
func video(_ f: UInt32, _ i: Int, _ n: Int, key: Bool = false) -> [UInt8] { Writer(Inside.video).u32(f).u16(i).u16(n).u8(key ? 1 : 0).u32(f * 16).u16(0).raw([UInt8(f & 255), UInt8(i)]).bytes }
func pictures() {
    let f = Frames()
    check("nothing before a whole picture", f.add(video(1, 0, 1), 0).isEmpty && f.missing(0).needKey && !f.missing(10).needKey)
    check("half", f.add(video(2, 0, 2, key: true), 20).isEmpty)
    check("whole", f.add(video(2, 1, 2, key: true), 21).map(\.number) == [2])
    check("not in order waits", f.add(video(4, 0, 1), 40).isEmpty && f.missing(41).packets.isEmpty)
    let m = f.missing(50).packets; var r = Reader(m.first ?? [0], at: 1); check("asks for the gap", m.count == 1 && r.u32() == 3)
    check("not twice at once", f.missing(55).packets.isEmpty && f.missing(100).packets.count == 1)
    check("then both", f.add(video(3, 0, 1), 101).map(\.number) == [3, 4])
    _ = f.add(video(5, 0, 3), 110); _ = f.add(video(5, 2, 3), 110)
    let q = f.missing(130).packets; r = Reader(q.first ?? [0], at: 1); check("asks for the missing part", q.count == 1 && r.u32() == 5 && r.u8() == 1 && r.u16() == 1)
    _ = f.add(video(6, 0, 1), 140)
    check("gives up after 400 ms and asks for a whole one", f.missing(520).needKey)
    check("a whole one starts again", f.add(video(9, 0, 1, key: true), 530).map(\.number) == [9])
    f.heard(latest: 10); _ = f.missing(540); check("hears of a picture that never came", f.missing(546).packets.count == 1)
    check("a newer whole picture is jumped to", f.add(video(12, 0, 1, key: true), 547).map(\.number) == [12])
    check("loss is counted", f.takeLoss() > 0 && f.takeLoss() == 0)
    let u = H264.split([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 0, 0, 1, 0x65, 7, 8, 9])
    check("units", u.sps == [0x67, 1, 2] && u.pps == [0x68, 3] && u.picture == [0, 0, 0, 4, 0x65, 7, 8, 9])
}

func hands() {
    let h = Hands(), a = Spot(x: 100, y: 100), b = Spot(x: 200, y: 100)
    func at(_ x: Double, _ y: Double) -> Spot { Spot(x: x, y: y) }
    check("a tap clicks there", h.down(1, a, 0) == [] && h.up(1, a, 0.1) == [.click(button: 0, at: a)])
    check("a second tap beside it is a double click in one place", h.down(1, at(112, 95), 0.25) == [] && h.up(1, at(112, 95), 0.3) == [.click(button: 0, at: a)])
    check("hold and let go is a right click", h.down(1, a, 2) == [] && h.tick(2.2) == [] && h.tick(2.45) == [.held] && h.tick(2.5) == [] && h.up(1, a, 2.6) == [.click(button: 1, at: a)])
    _ = h.down(1, a, 4); _ = h.tick(4.5)
    check("hold and move drags from the start", h.move(1, at(120, 100), 4.6) == [.down(at: a), .drag(to: at(120, 100))] && h.move(1, b, 4.7) == [.drag(to: b)] && h.up(1, b, 4.8) == [.up(at: b)])
    _ = h.down(1, a, 6); _ = h.move(1, at(100, 120), 6.02)
    check("a swipe down scrolls up, like paper", h.move(1, at(100, 140), 6.04) == [.wheel(0, 60)] && h.move(1, at(90, 140), 6.06) == [.wheel(30, 0)])
    check("letting go in motion runs out", h.up(1, at(90, 140), 6.07) == [] && !h.tick(6.1).isEmpty && { for i in 0..<300 { _ = h.tick(6.1 + Double(i) / 60) }; return h.tick(12).isEmpty }())
    _ = h.down(1, a, 20); _ = h.down(2, b, 20.02)
    check("two fingers tapped are a right click between them", h.up(1, a, 20.1) == [.click(button: 1, at: at(150, 100))] && h.up(2, b, 20.12) == [])
    _ = h.down(1, a, 22); _ = h.down(2, b, 22); _ = h.move(2, at(230, 100), 22.1)
    check("two fingers zoom", h.move(2, at(360, 100), 22.2) == [.pan(65, 0), .zoom(2, at: at(230, 100))] && h.up(2, at(360, 100), 22.3) == [] && h.move(1, b, 22.4) == [] && h.up(1, b, 22.5) == [])
    _ = h.down(1, a, 24); _ = h.tick(24.5); _ = h.move(1, b, 24.6)
    check("an interruption lets the button go", h.cancel() == [.up(at: b)])
    h.mode = .trackpad
    check("trackpad: a tap clicks at the pointer", h.down(1, a, 30) == [] && h.up(1, a, 30.1) == [.click(button: 0, at: nil)])
    _ = h.down(1, b, 30.2)
    check("trackpad: tap, touch and move drags", h.move(1, at(220, 100), 30.25) == [.down(at: nil)] && h.move(1, at(221, 100), 30.3).count == 1 && h.up(1, b, 30.5) == [.up(at: nil)])
    _ = h.down(1, a, 31)
    check("trackpad: the smallest move counts, once it is no tap", h.move(1, at(104, 100), 31.05) == [] && h.move(1, at(105, 100), 31.2) == [.glide(5, 0)] && h.up(1, at(105, 100), 31.3) == [])
    _ = h.down(1, a, 31.5); _ = h.move(1, at(104, 102), 31.55); check("trackpad: a tap that slips is a tap", h.up(1, at(104, 102), 31.58) == [.click(button: 0, at: nil)])
    _ = h.down(1, a, 31.95); let held = h.tick(32.4)
    check("trackpad: after resting it moves, it doesn't drag", held == [.held] && h.move(1, at(103, 100), 32.5) == [.glide(3, 0)] && h.up(1, at(103, 100), 32.6) == [])
    _ = h.down(1, a, 33); _ = h.move(1, at(111, 100), 33.1)
    if case .glide(let x, _)? = h.move(1, at(112, 100), 33.2).first { check("trackpad: slow is exact", x > 0.99 && x < 1.1) } else { check("trackpad moves", false) }
    if case .glide(let x, _)? = h.move(1, at(132, 100), 33.21).first { check("trackpad: fast goes further", x > 50) } else { check("trackpad moves", false) }
    _ = h.up(1, b, 33.3); _ = h.down(1, a, 34); _ = h.down(2, b, 34); _ = h.move(1, at(100, 125), 34.1)
    check("trackpad: two fingers scroll", h.move(2, at(200, 120), 34.15) == [.wheel(0, 30)])
}
func pointers() {
    var p = Pointer(); p.screen(1920, 1080); p.came(CursorPlace(x: 100, y: 100, on: true, shape: 1, number: 1), 1)
    check("the pointer is where the PC says", p.x == 100 && p.on)
    p.glide(50, 0, 2, 2); check("it moves at once", p.x == 150)
    p.came(CursorPlace(x: 100, y: 100, on: true, shape: 1, number: 1), 2.5); check("and doesn't jump back while the move is on its way", p.x == 150)
    p.came(CursorPlace(x: 149, y: 100, on: true, shape: 1, number: 2), 2.6); check("the PC has the last word", p.x == 149)
    p.glide(9000, -9000, 3, 3); check("never off the screen", p.x == 1919 && p.y == 0)
    check("nor wrong for good", !p.settle(5) && p.settle(6.1) && p.x == 149)
    p.place(65535, 65535, 4, 7); check("a place", p.x == 1919 && p.y == 1079)
    p = Pointer(); p.came(CursorPlace(x: 5, y: 5, on: true), 1); p.glide(10, 0, 2, 2); check("with an older PC", !p.settle(2.3) && p.x == 15 && p.settle(2.5) && p.x == 5)
}
func stops() {
    let f = Frames(); _ = f.add(video(1, 0, 1, key: true), 0); _ = f.add(video(2, 0, 3), 10); var asked = 0, key = false
    for t in stride(from: Int64(15), to: 600, by: 5) { let m = f.missing(t, quiet: t - 10); asked += m.packets.count; key = key || m.needKey }
    check("a stop of 600 ms loses no picture and asks for little (\(asked))", !key && asked < 3)
    _ = f.add(video(2, 1, 3), 600); check("what waited still counts", f.add(video(2, 2, 3), 601).map(\.number) == [2] && f.seen == 2)
}
func viewports() {
    var v = Viewport(); v.resize(844, 390)
    check("fitted and in the middle", abs(v.size.height - 390) < 0.01 && abs(v.x - 75.33) < 0.01 && v.y == 0)
    check("corners", v.onPicture(Spot(x: v.x, y: 0)) == (0, 0) && v.onPicture(Spot(x: 844, y: 390)) == (65535, 65535) && v.onPicture(Spot(x: 422, y: 195)) == (32768, 32768))
    let p = Spot(x: 300, y: 100), before = v.onPicture(p); v.zoom(3, at: p); let after = v.onPicture(p)
    check("zooming keeps what is under the fingers", abs(before.x - after.x) < 3 && abs(before.y - after.y) < 3)
    v.pan(5000, 5000); check("never past the edge", v.x == 0 && v.y == 0)
    v.follow(pointX: 1919, pointY: 1079); let q = v.onScreen(pointX: 1919, pointY: 1079); check("follows the pointer", q.x <= 844 && q.y <= 390 && q.x > 700)
    v.zoom(0.01, at: p); check("never smaller than fitted", v.zoom == 1); v.resize(390, 700); check("turned", abs(v.size.width - 390) < 0.01 && v.x == 0)
}

func live(_ code: String, _ ip: String, _ seconds: Int) {
    let parts = ip.split(separator: ".").compactMap { UInt32($0) }, address = parts.reduce(0) { $0 << 8 | $1 }
    UDP.extra = [address]
    let me = KeyPair()
    check("a wrong code doesn't pair", Pairing.run(code: "0000-0000-0000-0000", me: me, name: "test", port: 47801, seconds: 1, outside: false, while: { true }) == nil)
    guard let pc = Pairing.run(code: code, me: me, name: "Test phone", port: 47801, outside: false, while: { true }) else { check("pairs", false); return }
    check("pairs with a named PC", !pc.name.isEmpty)
    let lock = NSLock(); var got: [Picture] = [], ages: [Int] = [], screen: ScreenInfo?, cursor: CursorPlace?, shape: Shape?, states: [LinkState] = []
    let link = Link(pc: pc, me: me, port: 47801); link.outside = false; link.want(playing: true, quality: 0); link.wish(sound: true, share: false)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reach-live-\(getpid())"), files = Transfers(folder: folder)
    var heard = SoundPackets(), samples = 0, status: PCStatus?, items: [Transfers.Item] = []
    link.onSound = { p in lock.lock(); for x in heard.take(p) { if case .samples(let b) = x { samples += b.count / 4 } }; lock.unlock() }
    link.onStatus = { s in lock.lock(); status = s; lock.unlock() }; link.onFile = { files.came($0, $1) }; files.changed = { l in lock.lock(); items = l; lock.unlock() }
    link.onState = { s in files.link(s == .connected ? link : nil); lock.lock(); states.append(s); lock.unlock() }
    link.onPicture = { p in let a = link.age(p.at); lock.lock(); got.append(p); if let a { ages.append(a) }; lock.unlock() }
    link.onScreen = { s in lock.lock(); screen = s; lock.unlock() }; link.onCursor = { c in lock.lock(); cursor = c; lock.unlock() }; link.onShape = { s in lock.lock(); shape = s; lock.unlock() }
    link.start()
    let began = Now.ms; var typed = 0
    while Now.ms - began < Int64(seconds) * 1000 {
        usleep(200_000)
        link.button(0, down: true, at: (1000, 2000)); link.button(0, down: false, at: (1000, 2000)); link.text("س"); typed += 1
        if typed == 1 { link.stats("test"); link.ask(.files) { a in guard let t = FileItem.list(a.body, in: "").first else { return }
            link.ask(.files, Writer().str(t.path).bytes) { b in for f in FileItem.list(b.body, in: t.path) where f.name == "some.bin" { files.get(f) } } } }
        // Once it is here it goes back under another name, and comes again: both must be the same.
        lock.lock(); let i = items; lock.unlock()
        if i.count == 1, i[0].state == .done, let f = i[0].file { let c = folder.appendingPathComponent("copy"); if !FileManager.default.fileExists(atPath: c.path) { try? FileManager.default.copyItem(at: f, to: c); files.put(c, name: "back.bin", to: "") } }
        if i.count == 2, i[1].state == .done { files.get(FileItem(kind: .file, name: "back.bin", path: FileItem.join(String(i[0].path.dropLast(9)), i[1].saved), size: 0, time: 0)) }
    }
    usleep(300_000); lock.lock()
    let a = items.first?.file.flatMap { try? Data(contentsOf: $0) }, c = items.last?.file.flatMap { try? Data(contentsOf: $0) }
    check("a file comes, goes back and comes again the same (\(items.map { "\($0.name) \($0.state) \($0.done)" }))", items.count == 3 && a?.count == 3_000_000 && a == c); try? FileManager.default.removeItem(at: folder)
    check("the sound comes along (\(samples * 1000 / 48000) ms in \(seconds) s, \(heard.lost) lost)", samples > (seconds - 1) * 47000); check("the PC says how it is", status?.version.isEmpty == false && status?.front == "Test")
    let ok = zip(got, got.dropFirst()).filter { $1.number == $0.number &+ 1 }.count
    check("opens", states.contains(.connected)); check("the screen's size", screen?.width == 1920 && screen?.videoHeight == 1080)
    check("the pointer and its picture", cursor?.on == true && shape?.width == 2)
    check("first picture is whole", got.first?.key == true && H264.split(got.first?.data ?? []).sps != nil)
    check("at least 45 pictures a second (\(got.count / max(1, seconds)))", got.count > seconds * 45)
    check("none left out (\(got.count - 1 - ok))", got.count - 1 - ok <= 1)
    ages.sort()
    print("\(got.count) pictures in \(seconds) s, from the PC's change to whole at the phone's side: middle \(ages.isEmpty ? -1 : ages[ages.count / 2]) ms, 95% \(ages.isEmpty ? -1 : ages[ages.count * 95 / 100]) ms, there and back \(link.rtt) ms, clicks \(typed * 2)")
    lock.unlock()
    link.stop(); usleep(200_000)
}
/// A Wi-Fi that stops for half a second every 2 s (pc/live.js stall). After each stop the newest picture has to be there at once:
/// what counts is how old the picture on the screen is, looked at 200 times a second.
func stalled(_ code: String, _ ip: String, _ seconds: Int) {
    UDP.extra = [ip.split(separator: ".").compactMap { UInt32($0) }.reduce(0) { $0 << 8 | $1 }]; let me = KeyPair()
    guard let pc = Pairing.run(code: code, me: me, name: "Test phone", port: 47801, outside: false, while: { true }) else { check("pairs", false); return }
    let lock = NSLock(); var at: UInt32?, count = 0, keys = 0, states: [LinkState] = []
    let link = Link(pc: pc, me: me, port: 47801); link.outside = false; link.want(playing: true, quality: 0); link.wish(sound: true, share: false)
    link.onState = { s in lock.lock(); states.append(s); lock.unlock() }
    link.onPicture = { p in lock.lock(); at = p.at; count += 1; if p.key { keys += 1 }; lock.unlock() }
    link.start(); usleep(2_500_000); let began = Now.ms; var old: [Int] = []
    while Now.ms - began < Int64(seconds) * 1000 { usleep(5000); link.glide(1, 0); lock.lock(); let a = at; lock.unlock(); if let a, let n = link.age(a) { old.append(n) } }
    old.sort(); lock.lock()
    print("\(count) pictures, \(keys) whole ones. The picture on the screen is this old: middle \(old[old.count / 2]) ms, 75% \(old[old.count * 3 / 4]) ms, 95% \(old[old.count * 95 / 100]) ms, 98% \(old[old.count * 98 / 100]) ms, worst \(old.last!) ms")
    check("stays connected", !states.contains(.interrupted)); check("a stop of 500 ms costs little more than itself", old[old.count * 98 / 100] < 800 && old[old.count / 2] < 90)
    lock.unlock(); link.stop(); usleep(200_000)
}
/// The PC ends it. This phone behaves as if it never heard that, and tries to come back at once.
func ended(_ code: String, _ ip: String) {
    let address = ip.split(separator: ".").compactMap { UInt32($0) }.reduce(0) { $0 << 8 | $1 }, me = KeyPair()
    UDP.extra = [address]
    guard let pc = Pairing.run(code: code, me: me, name: "Test phone", port: 47801, outside: false, while: { true }) else { check("pairs", false); return }
    let lock = NSLock(); var told = false, back = false
    let a = Link(pc: pc, me: me, port: 47801), b = Link(pc: pc, me: me, port: 47801); a.outside = false; b.outside = false
    a.onPcEnded = { lock.lock(); told = true; lock.unlock() }; b.onState = { s in if s == .connected { lock.lock(); back = true; lock.unlock() } }
    a.start(); let began = Now.ms
    while Now.ms - began < 8000 { usleep(100_000); a.button(0, down: true, at: (1, 1)); a.button(0, down: false, at: (1, 1)); lock.lock(); let t = told; lock.unlock(); if t { break } }
    b.start(); usleep(4_000_000); lock.lock()
    check("the phone hears that the PC ended it", told); check("and stays out for a while", !back); lock.unlock(); b.stop()
}

func fields() {
    var t = "", c = 0
    for x in "abcdefghjkmn2345" { (t, c) = Code.edit(t, from: c, count: 0, to: String(x)) }
    check("typed letter by letter", t == "ABCD-EFGH-JKMN-2345" && c == 19)
    check("no more than 16", Code.edit(t, from: 19, count: 0, to: "9") == (t, 19))
    for _ in 0..<16 { (t, c) = Code.edit(t, from: c - 1, count: 1, to: "") }; check("and taken back one by one (\(t), \(c))", t == "" && c == 0)
    check("pasted", Code.edit("", from: 0, count: 0, to: " abcd-efgh-jkmn-2345 ") == ("ABCD-EFGH-JKMN-2345", 19))
    check("put in between", Code.edit("ABCD-E", from: 1, count: 0, to: "x") == ("AXBC-DE", 2))
    check("a dash taken away takes its letter", Code.edit("ABCD-EF", from: 4, count: 1, to: "") == ("ABCE-F", 3))
    check("nothing else gets in", Code.edit("AB", from: 2, count: 0, to: "!") == ("AB", 2))
}
func meets() {
    func state(_ magic: [UInt8], _ hidden: UInt8) -> [UInt8] { magic + [UInt8](repeating: 9, count: 36) + [hidden, 0, 0, 0] }
    let t: [UInt8] = [0x31, 0x41, 0x44, 0x54]
    check("knows when Tandem shows another app", TandemState.hidden(state(t, 1)) == true && TandemState.hidden(state(t, 0)) == false && TandemState.hidden(state([1, 2, 3, 4], 1)) == nil && TandemState.hidden([]) == nil)
    let p = Place([UInt8](repeating: 0, count: 32))
    check("the meeting place, the same as the PC's", p.call == "reacha739bfe2673d571bc1e73ea850717131" && p.call != p.reply)
    let c = Card(p.open("BwcHBwcHBwcHBwcHBwcHB8G2pxlbrmSX8KaWsC2fqsVkPxTz3ChIPBXNhHb7hK+Xsg=="))
    check("reads a card made elsewhere", c?.type == 2 && c?.call == 77 && c?.hard == true && c?.at == [Door(ip: 0x0a010203, port: 47800)])
    var d = Card(); d.time = 9; d.at = [Door(ip: 1, port: 2), Door(ip: 3, port: 4)]
    check("and its own", Card(p.open(p.seal(d.bytes))) == d); check("nothing else", p.open("nonsense") == nil && Place([1]).open(p.seal(d.bytes)) == nil)
    // RFC 5769, 2.2
    let s = Stun.read(un("0101003c2112a442b7e7a701bc34d686fa87dfae8022000b7465737420766563746f7220002000080001a147e112a643"))
    check("the book's answer is read", s?.door == Door(ip: 0xC0000201, port: 32853) && s?.id == un("b7e7a701bc34d686fa87dfae"))
}
/// The real message services, with a place of its own: how long until a message is heard.
func ears() {
    let p = Place(Crypt.random(32)), e = Ear(p.reply), began = Now.ms
    while !e.settled, Now.ms - began < 8000 { usleep(20_000) }
    print("listening at \(e.open) of \(Ear.services.count) services after \(Now.ms - began) ms"); let sent = Now.ms
    e.post(p.reply, p.seal(Card().bytes)); var got = 0
    while got < e.open, Now.ms - sent < 6000 { usleep(10_000); for t in e.take() where Card(p.open(t)) != nil { got += 1; print("heard after \(Now.ms - sent) ms") } }
    check("a message is heard", got > 0); e.close()
}
/// From anywhere on the internet to a PC program started with -trial. Prints no addresses.
func away(_ key: String, _ seconds: Int) {
    let pc: PC, me: KeyPair
    if key.contains("-") {          // a code: pairs first
        me = KeyPair(); let t = Now.ms
        check("a wrong code doesn't pair from outside", Pairing.run(code: "0000-0000-0000-0000", me: me, name: "test", seconds: 1, while: { true }) == nil)
        print("the wrong code took \(Now.ms - t) ms"); let u = Now.ms
        guard let p = Pairing.run(code: key, me: me, name: "Outside phone", trouble: { print("trouble: \($0)") }, while: { true }) else { check("pairs from outside", false); return }
        check("pairs from outside", !p.name.isEmpty && p.address == 0); print("paired after \(Now.ms - u) ms"); pc = p
        check("the code works only once", Pairing.run(code: key, me: KeyPair(), name: "another", seconds: 1, while: { true }) == nil)
    } else {
        let k = un(key); guard k.count == 96, let m = KeyPair(secret: Array(k[0..<32])) else { check("a key", false); return }
        me = m; pc = PC(key: Array(k[32...]), name: "", address: 0)
    }
    let lock = NSLock(); var got = 0, ages: [Int] = [], at: Int64 = 0, sizes = Set<Int>(), states: [LinkState] = []
    let link = Link(pc: pc, me: me), began = Now.ms; link.want(playing: true, quality: 0)
    link.onState = { s in lock.lock(); states.append(s); if s == .connected, at == 0 { at = Now.ms }; lock.unlock() }
    link.onTrouble = { print("trouble: \($0)") }
    link.onScreen = { s in lock.lock(); sizes.insert(s.videoHeight); lock.unlock() }
    link.onPicture = { p in let a = link.age(p.at); lock.lock(); got += 1; if let a { ages.append(a) }; lock.unlock() }
    link.start()
    var last = 0
    while at > 0 || Now.ms - began < 45_000, at == 0 || Now.ms - at < Int64(seconds) * 1000 {
        usleep(1_000_000); lock.lock(); let n = got; lock.unlock()
        if at > 0 { link.button(0, down: true, at: (1, 1)); link.button(0, down: false, at: (1, 1)); print("\(n - last) pictures, lost \(link.counters.lostPercent)%, waiting \(link.counters.queue) ms, there and back \(link.rtt) ms") }
        last = n
    }
    link.stats(link.way); usleep(300_000)
    lock.lock(); ages.sort()
    check("opens from outside", at > 0); check("and stays", !states.contains(.interrupted)); check("pictures come", got > seconds * 10)
    print("\(link.way). \(got) pictures, middle \(ages.isEmpty ? -1 : ages[ages.count / 2]) ms old, 95% \(ages.isEmpty ? -1 : ages[ages.count * 95 / 100]) ms, heights \(sizes.sorted())"); lock.unlock()
    link.stop(); usleep(300_000)
}

let args = CommandLine.arguments
if args.count > 1, args[1] == "ears" { ears() } else if args.count > 3, args[1] == "away" { away(args[2], Int(args[3])!) } else if args.count > 4, args[1] == "stalled" { stalled(args[2], args[3], Int(args[4])!) } else if args.count > 3, args[1] == "ended" { ended(args[2], args[3]) } else if args.count > 4, args[1] == "live" { live(args[2], args[3], Int(args[4])!) } else { crypto(); wires(); reliable(); pictures(); hands(); pointers(); stops(); viewports(); fields(); meets(); bulks(); sounds(); lists() }
print("Phone core checks: \(right) of \(all) right -- \(right == all ? "PASS" : "FAIL")")
exit(right == all ? 0 : 1)

// The phone's end of the line: one UDP socket, one thread that receives, sends again what got lost, and comes back by
// itself after a break. Nothing in here knows about the screen.
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

enum Now { static var ms: Int64 { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) } }

/// The PC this phone is paired with.
struct PC: Codable, Equatable { var key: [UInt8], name: String, address: UInt32 }   // address: where it was last time

/// number: the newest of this phone's moves that is in it. 0 from a PC that doesn't say (1.0).
struct CursorPlace: Equatable { var x = 0, y = 0, on = false, shape = 0, number: UInt32 = 0 }
struct ScreenInfo: Equatable { var width = 0, height = 0, videoWidth = 0, videoHeight = 0, locked = false }
struct Shape { let id: Int, width: Int, height: Int, hotX: Int, hotY: Int, bgra: [UInt8] }
enum LinkState: Equatable { case off, looking, connected, interrupted }

final class Link {
    static let port: UInt16 = 47800
    private let port: UInt16
    // All called on the link's own thread.
    var onState: (LinkState) -> Void = { _ in }
    var onPicture: (Picture) -> Void = { _ in }
    var onCursor: (CursorPlace) -> Void = { _ in }
    var onShape: (Shape) -> Void = { _ in }
    var onScreen: (ScreenInfo) -> Void = { _ in }
    var onPcEnded: () -> Void = {}
    var onAddress: (UInt32) -> Void = { _ in }
    var onTrouble: (Away.End) -> Void = { _ in }
    var onStatus: (PCStatus) -> Void = { _ in }
    var onSound: ([UInt8]) -> Void = { _ in }
    /// u8 kind (0 text, 1 PNG), data
    var onClip: (Int, [UInt8]) -> Void = { _, _ in }
    /// Pieces of files, and how a sent file ended.
    var onFile: (UInt8, [UInt8]) -> Void = { _, _ in }

    private let lock = NSLock()
    private let me: KeyPair
    private var pc: PC
    private var fd: Int32 = -1
    private var running = false
    private var tx: Gcm?, rx: Gcm?, peerId: UInt32 = 0, myId: UInt32 = 0, number_: UInt64 = 0, peer = Door(ip: 0, port: 0)
    /// Tests at home don't need the internet.
    var outside = true
    private var awayTries = 0, awayNext: Int64 = 0
    /// One of several PCs, and not the one in use: when it doesn't answer, it is looked for only now and then. Looking means a
    /// packet to every address of the Wi-Fi, which would get in the way of the PC in use.
    private var patient = false, nudged = false
    func patient(_ on: Bool) { lock.lock(); patient = on; lock.unlock() }
    /// Look for it now.
    func nudge() { lock.lock(); nudged = true; lock.unlock() }
    /// Looked everywhere, and it isn't there.
    var onMissed: () -> Void = {}
    /// How the PC was reached, for its log.
    private(set) var way = ""
    private(set) var far = false
    private var sure = Reliable(), bulk = Reliable(bulk: true), least = Int.max, seen = Replay(), frames = Frames()
    private var heard: Int64 = 0, state = LinkState.off, cursorNumber: UInt32 = 0
    private var pointerNumber: UInt32 = 0, totalX = 0, totalY = 0
    // The last move has none after it that would make up for it when it gets lost: it goes again until the PC has it.
    private var lastMove: [UInt8] = [], movedAt: Int64 = 0, movedAgain = 0, moveThere: UInt32 = 0
    private var trips: [Int64] = [], toldSeen: UInt32 = 0, toldAt: Int64 = 0, toldAgain = 0
    private var stops = (count: 0, longest: Int64(0))
    private var queue = Queue()
    private(set) var rtt = -1
    private var clockOffset: Int64 = 0, clockRtt = Int64.max, clockAt: Int64 = 0
    private var want: (w: Int, h: Int, fps: Int, on: Int, quality: Int) = (1920, 1080, 60, 0, 0)
    private var wishes: (sound: Bool, share: Bool) = (false, false)
    private var asked: [UInt16: (until: Int64, done: (Answer) -> Void)] = [:], askNumber: UInt16 = 0
    struct Answer { let ok: Bool, body: [UInt8], why: String }
    private(set) var counters = (lostPercent: 0, queue: 0)

    init(pc: PC, me: KeyPair, port: UInt16 = Link.port) { self.pc = pc; self.me = me; self.port = port }

    func start() {
        guard !running else { return }
        running = true
        let t = Thread { [self] in run() }
        t.name = "link"; t.qualityOfService = .userInteractive; t.start()
    }
    func stop() {
        say([Say.bye])
        lock.lock(); running = false; lock.unlock()
    }

    // MARK: what the phone says

    private func say(_ m: [UInt8]) { lock.lock(); defer { lock.unlock() }; if tx != nil { sure.post(m, Now.ms) } }
    /// A place on the picture, 0 to 65535 each way.
    /// All of them give the move's number, which comes back with the pointer's place.
    @discardableResult func point(_ x: Int, _ y: Int) -> UInt32 { lock.lock(); defer { lock.unlock() }; return move(place(x, y)) }
    @discardableResult func glide(_ dx: Double, _ dy: Double) -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        totalX += Int((dx * 16).rounded()); totalY += Int((dy * 16).rounded())
        return move(place(nil, nil))
    }
    private func move(_ p: [UInt8]) -> UInt32 {
        lastMove = Writer(Inside.pointer).raw(p).bytes; movedAt = Now.ms; movedAgain = 0
        seal(lastMove); return pointerNumber
    }
    private func place(_ x: Int?, _ y: Int?) -> [UInt8] {
        pointerNumber &+= 1
        return Writer().u32(pointerNumber).u8(x == nil ? 1 : 0).i32(x ?? totalX).i32(y ?? totalY).bytes
    }
    /// 0 left, 1 right, 2 middle. Without a place: where the PC's pointer is.
    @discardableResult func button(_ b: Int, down: Bool, at: (x: Int, y: Int)? = nil) -> UInt32 {
        lock.lock(); defer { lock.unlock() }; defer { movedAgain = 9 }          // the button brings the place along, and always arrives
        if tx != nil { sure.post(Writer(Say.button).u8(b).u8(down ? 1 : 0).raw(place(at?.x, at?.y)).bytes, Now.ms) }
        return pointerNumber
    }
    func wheel(_ dx: Int, _ dy: Int) { say(Writer(Say.wheel).u16(dx).u16(dy).bytes) }
    func key(_ vk: Int, down: Bool) { say(Writer(Say.key).u16(vk).u8(down ? 1 : 0).bytes) }
    func text(_ s: String) { say([Say.text] + Array(s.utf8)) }
    func stats(_ s: String) { say([Say.stats] + Array(s.utf8)) }
    /// quality: 0 by itself, 1 sharp, 2 saves data
    /// small: only a look at it, a few times a second. It doesn't wake the PC's screen.
    func want(width: Int = 1920, height: Int = 1080, fps: Int = 60, playing: Bool, small: Bool = false, quality: Int) {
        lock.lock(); let was = want; want = small ? (960, 540, 5, playing ? 2 : 0, quality) : (width, height, fps, playing ? 1 : 0, quality); if !playing { frames.startOver() }; let m = wanted, same = was == want; lock.unlock()
        if same { return }
        say(m)
    }
    private var wanted: [UInt8] { Writer(Say.want).u16(want.w).u16(want.h).u8(want.fps).u8(want.on).u8(want.quality).bytes }
    /// Whether the PC's sound comes along, and whether what is copied there comes here.
    func wish(sound: Bool, share: Bool) { lock.lock(); wishes = (sound, share); let m = wished; lock.unlock(); say(m) }
    private var wished: [UInt8] { Writer(Say.wish).u8((wishes.sound ? 1 : 0) | (wishes.share ? 2 : 0) | (far ? 4 : 0)).bytes }

    /// The answer comes on the link's thread, once, and also when there is none.
    func ask(_ what: Ask, _ body: [UInt8] = [], seconds: Int64 = 12, _ done: @escaping (Answer) -> Void = { _ in }) {
        lock.lock()
        guard tx != nil else { lock.unlock(); done(Answer(ok: false, body: [], why: "Not connected to the PC")); return }
        askNumber &+= 1; asked[askNumber] = (Now.ms + seconds * 1000, done)
        sure.post(Writer(Say.ask).u16(Int(askNumber)).u8(Int(what.rawValue)).raw(body).bytes, Now.ms)
        lock.unlock()
    }
    /// For what is large. False when nobody is there.
    @discardableResult func large(_ m: [UInt8]) -> Bool { lock.lock(); defer { lock.unlock() }; guard tx != nil else { return false }; bulk.post(m, Now.ms); return true }
    var largeWaiting: Int { lock.lock(); defer { lock.unlock() }; return bulk.messages }
    func pictureBroken() { lock.lock(); frames.startOver(); lock.unlock(); say([Say.needKey]) }

    /// How old a picture is now, in ms since the PC drew it. nil until the clocks are compared.
    func age(_ at: UInt32) -> Int? {
        lock.lock(); defer { lock.unlock() }
        guard clockRtt != .max else { return nil }
        return Int(Int32(bitPattern: UInt32(truncatingIfNeeded: Now.ms + clockOffset) &- at))
    }

    /// How long nothing has come from the PC. It says something at least every half second, mostly much more often.
    var silence: Int64 { lock.lock(); defer { lock.unlock() }; return tx == nil ? 0 : Now.ms - heard }
    /// How often the connection stopped for more than 150 ms since the last time this was asked, and for how long at most.
    func takeStops() -> (count: Int, longest: Int) { lock.lock(); defer { stops = (0, 0); lock.unlock() }; return (stops.count, Int(stops.longest)) }

    // MARK: the thread

    private func set(_ s: LinkState) { if s != state { state = s; onState(s) } }

    private func run() {
        var wait: UInt32 = 0
        while isRunning {
            rest(wait)
            wait = 250
            guard let s = UDP.open() else { continue }
            lock.lock(); fd = s; lock.unlock()
            let met = connect()
            if met { talk() }
            lock.lock(); tx = nil; rx = nil; let last = fd; fd = -1; let open = asked; asked = [:]; lock.unlock()
            for q in open.values { q.done(Answer(ok: false, body: [], why: "The connection was lost")) }
            close(last)
            if met, isRunning { set(.interrupted) }      // never there yet: still looking
            if !met, isRunning { onMissed(); if isPatient { wait = 6000 } }
        }
        set(.off)
    }
    private var isPatient: Bool { lock.lock(); defer { lock.unlock() }; return patient }
    private func rest(_ ms: UInt32) {
        var left = ms
        while left > 0, isRunning {
            lock.lock(); let now = nudged; nudged = false; if now { awayNext = 0 }; lock.unlock()
            if now, ms > 1000 { return }
            let n = min(left, 100); usleep(n * 1000); left -= n
        }
    }
    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    /// Greets the PC where it was last, and if it isn't there everywhere on this Wi-Fi. Only the right PC can read the
    /// greeting, and only the right PC can answer it.
    private func connect() -> Bool {
        let id = Crypt.random(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard let hello = Greeting.hello(pc: pc.key, me: me, id: id) else { return false }
        if state != .interrupted { set(.looking) }
        // Away from home: now and then only, the message services are free and not ours alone.
        let began = Now.ms
        var away: Away?
        let place = outside && began >= awayNext ? me.agree(pc.key).map { Place($0) } : nil
        let found = UDP.ask(fd, hello.packet, last: pc.address, port: port, for: 9000, away: { [fd] in
            guard let place else { return nil }
            if away == nil { away = Away(fd, place, hello.packet) }
            return away
        }, while: { self.isRunning }) { hello.readWelcome($0) }
        away?.close(keeping: found?.fd ?? -1)
        if let away, found == nil {
            awayTries += 1; awayNext = Now.ms + (isPatient ? 300_000 : min(60_000, 2000 << Int64(min(awayTries, 5))))
            if let e = away.end { onTrouble(e) }
        }
        guard let found else { return false }
        awayTries = 0; awayNext = 0; far = !UDP.home(found.from.ip)
        way = (far ? "from outside" : "at home") + " after \(Now.ms - began) ms" + (away?.hard == true ? ", a new door for everybody" : "")
        lock.lock()
        if found.fd != fd { close(fd); fd = found.fd; UDP.prepare(fd) }
        tx = found.answer.send; rx = found.answer.receive; peerId = found.answer.id; myId = id; peer = found.from
        number_ = 0; sure = Reliable(); bulk = Reliable(bulk: true); least = .max; seen = Replay(); frames = Frames(); heard = Now.ms; cursorNumber = 0; pointerNumber = 0; totalX = 0; totalY = 0; lastMove = []; moveThere = 0; trips = []; toldSeen = 0
        clockRtt = .max; rtt = -1; queue = Queue()
        sure.send = { [unowned self] in seal($0) }
        bulk.send = sure.send
        sure.post(wanted, Now.ms); sure.post(wished, Now.ms)
        lock.unlock()
        if !far, peer.ip != pc.address { pc.address = peer.ip; onAddress(peer.ip) }
        set(.connected)
        return true
    }

    /// With the lock held.
    private func seal(_ plain: [UInt8]) {
        guard let tx, fd >= 0 else { return }
        number_ += 1
        let head = Writer(Kind.data).u32(peerId).u32(UInt32(number_ >> 32)).u32(UInt32(truncatingIfNeeded: number_)).bytes
        UDP.send(fd, head + tx.seal(number_, plain, head: head), to: peer.ip, port: peer.port)
    }

    private func talk() {
        var buf = [UInt8](repeating: 0, count: 2048)
        var tick: Int64 = 0, ping: Int64 = 0, report = Now.ms
        while isRunning {
            let n = UDP.receive(fd, &buf)
            let now = Now.ms
            if n.count > 0 { packet(buf, n.count, now) } else if n.failed { return }
            if now - tick >= 5 {
                tick = now
                lock.lock()
                sure.tick(now); bulk.tick(now)
                let late = asked.filter { $0.value.until < now }; for k in late.keys { asked[k] = nil }
                let m = frames.missing(now, quiet: now - heard)
                // The PC waits for this one: should it get lost, the next picture would come late.
                if toldSeen > 0, toldAgain < 3, now - toldAt >= 15 << Int64(toldAgain) { toldAgain += 1; seal(Writer(Inside.seen).u32(toldSeen).bytes) }
                if !lastMove.isEmpty, movedAgain < 5, moveThere != pointerNumber, now - movedAt >= 25 << Int64(movedAgain) { movedAgain += 1; seal(lastMove) }
                for p in m.packets { seal(p) }
                if m.needKey { sure.post([Say.needKey], now) }
                if now - ping >= (clockRtt == .max ? 50 : 500) { ping = now; seal(Writer(Inside.ping).u32(UInt32(truncatingIfNeeded: now)).bytes) }
                if now - report >= 250 {
                    report = now
                    let q = queue.take()
                    counters = (frames.takeLoss(), q)
                    seal(Writer(Inside.report).u8(counters.lostPercent).u16(min(q, 60000)).u32(frames.seen).bytes)
                }
                let quiet = now - heard
                lock.unlock()
                for q in late.values { q.done(Answer(ok: false, body: [], why: "The PC didn't answer")) }
                if quiet > (far ? 5000 : 3000) { return }          // gone: the PC asleep, the Wi-Fi changed, or iOS paused the app
            }
        }
        // Give "bye" a moment to get through.
        usleep(20_000)
    }

    private func packet(_ b: [UInt8], _ n: Int, _ now: Int64) {
        guard n >= 13 + 16 + 1, b[0] == Kind.data else { return }
        var r = Reader(Array(b[1..<13]))
        let id = r.u32(), num = UInt64(r.u32()) << 32 | UInt64(r.u32())
        guard id == myId, let rx, let d = rx.open(num, b[13..<n], head: Array(b[0..<13])), let kind = d.first else { return }
        lock.lock()
        guard seen.take(num) else { lock.unlock(); return }
        if now - heard > 150 { stops.count += 1; stops.longest = max(stops.longest, now - heard) }
        heard = now
        var pictures: [Picture] = [], messages: [[UInt8]] = [], cursor: CursorPlace?
        r = Reader(d, at: 1)
        switch kind {
        case Inside.ping: seal(Writer(Inside.pong).u32(r.u32()).u32(UInt32(truncatingIfNeeded: now)).bytes)
        case Inside.pong:
            let sent = r.u32(), pcTime = r.u32(), trip = Int64(Int32(bitPattern: UInt32(truncatingIfNeeded: now) &- sent))
            if !r.bad, trip >= 0, trip < 5000 {
                // The middle of the last five: one answer that had to wait says nothing about the line.
                trips.append(trip); if trips.count > 5 { trips.removeFirst() }
                rtt = Int(trips.sorted()[trips.count / 2]); least = min(least, Int(trip)); frames.rtt = min(rtt, least + 100); sure.rtt = min(rtt, least + 60); bulk.rtt = rtt; bulk.least = least
                // The quickest answer tells the PC's clock best. Once a minute it starts over: clocks drift.
                if trip <= clockRtt || now - clockAt > 60_000 { clockRtt = trip; clockAt = now; clockOffset = Int64(pcTime) + trip / 2 - now }
            }
        case Inside.part: messages = sure.part(d)
        case Inside.partAck: sure.acked(d, now)
        case Inside.bulk: messages = bulk.part(d)
        case Inside.bulkAck: bulk.acked(d, now)
        case Inside.video:
            pictures = frames.add(d, now)
            if frames.seen != toldSeen { toldSeen = frames.seen; toldAt = now; toldAgain = 0; seal(Writer(Inside.seen).u32(toldSeen).bytes) }
            if d.count > 16, d[5] == 0, d[6] == 0 { queue.add(UInt16(d[14]) << 8 | UInt16(d[15]), now) }
        case Inside.cursor:
            let c = r.u32(), x = r.u16(), y = r.u16(), on = r.u8() == 1, shape = r.u16(), latest = r.u32(), n = r.left >= 4 ? r.u32() : 0
            if !r.bad, Int32(bitPattern: c &- cursorNumber) > 0 { cursorNumber = c; moveThere = n; cursor = CursorPlace(x: x, y: y, on: on, shape: shape, number: n); if latest > 0 { frames.heard(latest: latest) } }
        default: break
        }
        lock.unlock()
        if kind == Inside.sound { onSound(d) }
        for p in pictures { onPicture(p) }
        if let cursor { onCursor(cursor) }
        for m in messages { message(m) }
    }

    private func message(_ m: [UInt8]) {
        var r = Reader(m, at: 1)
        switch m[0] {
        case Say.screen:
            let s = ScreenInfo(width: r.u16(), height: r.u16(), videoWidth: r.u16(), videoHeight: r.u16(), locked: r.u8() != 0)
            if !r.bad { onScreen(s) }
        case Say.shape:
            let id = r.u16(), w = r.u16(), h = r.u16(), x = r.u16(), y = r.u16(), px = r.rest()
            if !r.bad, w > 0, h > 0, w <= 256, h <= 256, px.count == w * h * 4 { onShape(Shape(id: id, width: w, height: h, hotX: x, hotY: y, bgra: px)) }
        case Say.answer:
            let id = UInt16(r.u16()), status = r.u8()
            lock.lock(); let q = asked.removeValue(forKey: id); lock.unlock()
            q?.done(status == 0 ? Answer(ok: true, body: r.rest(), why: "") : Answer(ok: false, body: [], why: r.str()))
        case Say.status: if let s = PCStatus(r.rest()) { onStatus(s) }
        case Say.pcClip: let k = r.u8(), d = r.rest(); if !r.bad, !d.isEmpty { onClip(k, d) }
        case Say.chunk, Say.done: onFile(m[0], Array(m[1...]))
        case Say.pcBye:
            lock.lock(); running = false; lock.unlock()
            onPcEnded()
        default: break
        }
    }

    /// How long pictures wait on the way, more than the quickest ones of the last 10 seconds.
    struct Queue {
        private var base: [(at: Int64, least: Int64)] = [], sum: Int64 = 0, count: Int64 = 0, first: UInt16?
        /// sent: the PC's clock when the packet went out, its last 16 bits. Only differences count.
        mutating func add(_ sent: UInt16, _ now: Int64) {
            let way = UInt16(truncatingIfNeeded: now) &- sent; if first == nil { first = way }
            let d = Int64(Int16(bitPattern: way &- first!))
            if let l = base.last, now - l.at < 1000 { base[base.count - 1].least = min(l.least, d) } else { base.append((now, d)); if base.count > 10 { base.removeFirst() } }
            sum += d - (base.map(\.least).min() ?? d); count += 1
        }
        mutating func take() -> Int { defer { sum = 0; count = 0 }; return count == 0 ? 0 : Int(sum / count) }
    }
}

/// Pairing, once: sends the greeting around the Wi-Fi, and then the way from outside, until the PC showing this code answers.
enum Pairing {
    static func run(code: String, me: KeyPair, name: String, port: UInt16 = Link.port, seconds: Int = 20, outside: Bool = true, trouble: (Away.End) -> Void = { _ in }, while go: @escaping () -> Bool) -> PC? {
        guard let fd = UDP.open() else { return nil }
        let g = Greeting.pair(code: code, me: me, name: name)
        var away: Away?
        let r = UDP.ask(fd, g.packet, last: 0, port: port, for: Int64(seconds) * 1000, away: {
            if outside, away == nil { away = Away(fd, Place(Code.secret(code)), g.packet) }
            return away
        }, while: go, read: { g.readPair($0) })
        away?.close(keeping: -1); close(fd)
        guard let r else { if let e = away?.end { trouble(e) }; return nil }
        return PC(key: r.answer.key, name: r.answer.name, address: UDP.home(r.from.ip) ? r.from.ip : 0)
    }
}

#if canImport(Darwin)
private let MSG_DONTWAIT_ = MSG_DONTWAIT
#else
private let MSG_DONTWAIT_ = 0x40
#endif

enum UDP {
    static func open(small: Bool = false) -> Int32? {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_DGRAM.rawValue), 0)
        #endif
        guard fd >= 0 else { return nil }
        if !small { prepare(fd) }
        return fd
    }
    static func prepare(_ fd: Int32) {
        var size: Int32 = 4 << 20
        while setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, 4) != 0, size > 100_000 { size /= 2 }
        var t = timeval(tv_sec: 0, tv_usec: 4000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        #if canImport(Darwin)
        var first = NET_SERVICE_TYPE_VI                  // on the Wi-Fi before downloads
        setsockopt(fd, SOL_SOCKET, SO_NET_SERVICE_TYPE, &first, 4)
        #endif
    }
    /// An app may have 256 files open, until it asks for more.
    static func allowMany() {
        #if canImport(Darwin)
        var l = rlimit(); if getrlimit(RLIMIT_NOFILE, &l) == 0, l.rlim_cur < 1024 { l.rlim_cur = min(1024, l.rlim_max); setrlimit(RLIMIT_NOFILE, &l) }
        #endif
    }
    static func home(_ ip: UInt32) -> Bool { ip >> 24 == 10 || ip >> 24 == 127 || ip >> 16 == 0xC0A8 || ip >> 20 == 0xAC1 }
    /// Tests only: where the PC is, when it isn't on a home network.
    static var extra: [UInt32] = []

    static func address(_ ip: UInt32, _ port: UInt16) -> sockaddr_in {
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = ip.bigEndian
        #if canImport(Darwin)
        a.sin_len = 16
        #endif
        return a
    }
    static func send(_ fd: Int32, _ p: [UInt8], to ip: UInt32, port: UInt16) {
        var a = address(ip, port)
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, p, p.count, 0, $0, 16) } }
    }
    static func receive(_ fd: Int32, _ buf: inout [UInt8], wait: Bool = true) -> (count: Int, from: Door, failed: Bool) {
        var a = sockaddr_in(), l: socklen_t = 16
        let n = withUnsafeMutablePointer(to: &a) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, wait ? 0 : Int32(MSG_DONTWAIT_), $0, &l) } }
        if n >= 0 { return (n, Door(ip: UInt32(bigEndian: a.sin_addr.s_addr), port: UInt16(bigEndian: a.sin_port)), false) }
        return (0, Door(ip: 0, port: 0), !(errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR || errno == ECONNREFUSED || errno == EHOSTUNREACH || errno == ENETUNREACH || errno == EHOSTDOWN))
    }

    /// Sends the same packet again and again, first to where the PC was, then to every address of the networks here.
    static func ask<T>(_ fd: Int32, _ p: [UInt8], last: UInt32, port: UInt16, for ms: Int64, away: () -> Away? = { nil }, while go: () -> Bool, read: ([UInt8]) -> T?) -> (answer: T, from: Door, fd: Int32)? {
        var buf = [UInt8](repeating: 0, count: 2048)
        let began = Now.ms; var direct: Int64 = -1000, around: [UInt32] = [], aroundAt = began + (last == 0 ? 0 : 500), tried = 0, out: Away?
        // On a Wi-Fi it may be the home one: a moment for the short way first.
        let outAt = began + (neighbours().isEmpty ? 0 : 1500)
        while go(), Now.ms - began < ms || out != nil && out?.end == nil {
            let now = Now.ms
            if out == nil, now >= outAt { out = away() }
            out?.step(now)
            if let r = out?.look(now, read) { return r }
            if now - direct > 200 { direct = now; if last != 0 { send(fd, p, to: last, port: port) }; for x in extra { send(fd, p, to: x, port: port) } }
            if around.isEmpty, now >= aroundAt { around = neighbours(); aroundAt = now + 2000; tried += 1 }
            // A few at a time: the phone has to find out each address first, and drops what it can't send.
            for x in around.prefix(16) { send(fd, p, to: x, port: port) }
            around.removeFirst(min(16, around.count))
            let r = receive(fd, &buf)
            if r.count > 0 {
                let b = Array(buf[0..<r.count])
                if let a = read(b) { return (a, r.from, fd) }
                out?.heard(b, r.from)
            }
            if r.failed { return nil }
        }
        return nil
    }

    /// Every address of the home networks this phone is in, 1022 at most for each.
    static func neighbours() -> [UInt32] {
        var list: UnsafeMutablePointer<ifaddrs>?, r: [UInt32] = []
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var i = list
        while let x = i {
            defer { i = x.pointee.ifa_next }
            let name = String(cString: x.pointee.ifa_name)
            guard let a = x.pointee.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET), let m = x.pointee.ifa_netmask, name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            let ip = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            r += hosts(ip, mask)
        }
        return r
    }
    static func hosts(_ ip: UInt32, _ mask: UInt32) -> [UInt32] {
        guard home(ip), mask != 0xffff_ffff else { return [] }
        let m = max(mask, 0xffff_fc00), net = ip & m, last = net | ~m
        return last - net < 2 ? [] : ((net + 1)..<last).filter { $0 != ip }
    }
}

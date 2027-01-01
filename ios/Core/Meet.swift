// Away from home, the phone's half of pc/src/Meet.cs: it asks outside servers under which address it is seen, tells the PC
// through a free message service, hears the PC's, and then both send first, so both networks let the other in.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// What both sides work out from their lasting keys: where messages are left and what they are sealed with.
struct Place {
    let call: String, reply: String
    private let key: [UInt8]
    init(_ shared: [UInt8]) {
        func name(_ s: String) -> String { "reach" + Crypt.hmac(shared, Array(s.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }
        call = name("Reach call place"); reply = name("Reach answer place"); key = Crypt.hmac(shared, Array("Reach meeting key".utf8))
    }
    func seal(_ d: [UInt8]) -> String { let salt = Crypt.random(16); return Data(salt + Gcm(Crypt.hmac(key, salt)).seal(0, d, head: [])).base64EncodedString() }
    func open(_ s: String) -> [UInt8]? {
        guard let d = Data(base64Encoded: s), d.count >= 33 else { return nil }
        let b = Array(d); return Gcm(Crypt.hmac(key, Array(b[0..<16]))).open(0, b[16...], head: [])
    }
}

struct Door: Hashable { let ip: UInt32, port: UInt16 }

/// "Here I am". type 1: the phone calls, 2: the PC answers. hard: this side gets a new door for everyone it talks to.
struct Card: Equatable {
    var type = 1, time: UInt32 = 0, call: UInt32 = 0, hard = false, at: [Door] = []
    var bytes: [UInt8] { at.reduce(Writer(UInt8(type)).u32(time).u32(call).u8(hard ? 1 : 0).u8(at.count)) { $0.u32($1.ip).u16(Int($1.port)) }.bytes }
    init() {}
    init?(_ b: [UInt8]?) {
        guard let b else { return nil }
        var r = Reader(b); type = r.u8(); time = r.u32(); call = r.u32(); hard = r.u8() == 1
        for _ in 0..<min(8, r.u8()) { let ip = r.u32(), p = r.u16(); if p > 0 { at.append(Door(ip: ip, port: UInt16(p))) } }
        if r.bad { return nil }
    }
}

/// "Which address do you see?" (STUN, RFC 8489)
enum Stun {
    static let servers = [("stun.l.google.com", UInt16(19302)), ("stun.cloudflare.com", 3478), ("stun.nextcloud.com", 3478)]
    static func ask(_ id: [UInt8]) -> [UInt8] { [0, 1, 0, 0, 0x21, 0x12, 0xa4, 0x42] + id }
    static func read(_ b: [UInt8]) -> (id: [UInt8], door: Door)? {
        guard b.count >= 20, b[0] == 1, b[1] == 1, Array(b[4..<8]) == [0x21, 0x12, 0xa4, 0x42] else { return nil }
        var i = 20
        while i + 4 <= b.count {
            let t = Int(b[i]) << 8 | Int(b[i + 1]), l = Int(b[i + 2]) << 8 | Int(b[i + 3])
            if t == 0x20, l >= 8, i + 12 <= b.count, b[i + 5] == 1 {
                var r = Reader(b, at: i + 6); let p = r.u16() ^ 0x2112, ip = r.u32() ^ 0x2112a442
                return (Array(b[8..<20]), Door(ip: ip, port: UInt16(p)))
            }
            i += 4 + (l + 3) / 4 * 4
        }
        return nil
    }
    static func address(_ host: String) -> UInt32? {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?; hints.ai_family = AF_INET
        guard getaddrinfo(host, nil, &hints, &list) == 0, let l = list else { return nil }
        defer { freeaddrinfo(list) }
        return l.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
    }
}

/// Listens at one place of all the message services, and leaves messages there.
final class Ear: NSObject, URLSessionDataDelegate {
    static let services = ["https://ntfy.sh/", "https://ntfy.adminforge.de/"]
    private let lock = NSLock()
    private var session: URLSession!, rest: [Int: Data] = [:], texts: [String] = [], open_ = Set<Int>(), failed_ = Set<Int>(), tasks = Set<Int>()
    init(_ topic: String) {
        super.init()
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 60; c.urlCache = nil
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
        for s in Ear.services { let t = session.dataTask(with: request(s + topic + "/json")); lock.lock(); tasks.insert(t.taskIdentifier); lock.unlock(); t.resume() }
    }
    private func request(_ s: String) -> URLRequest { var r = URLRequest(url: URL(string: s)!); r.setValue("reach", forHTTPHeaderField: "User-Agent"); return r }
    var open: Int { lock.lock(); defer { lock.unlock() }; return open_.subtracting(failed_).count }
    var settled: Bool { lock.lock(); defer { lock.unlock() }; return open_.union(failed_).count == tasks.count }
    func take() -> [String] { lock.lock(); defer { lock.unlock() }; defer { texts = [] }; return texts }
    func post(_ topic: String, _ text: String) {
        for s in Ear.services {
            var r = request(s + topic); r.httpMethod = "POST"; r.httpBody = Data(text.utf8)
            r.setValue("no", forHTTPHeaderField: "Cache"); r.setValue("no", forHTTPHeaderField: "Firebase")
            session.dataTask(with: r).resume()
        }
    }
    func close() { session.invalidateAndCancel() }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        lock.lock(); defer { lock.unlock() }
        guard tasks.contains(t.taskIdentifier) else { return }
        var b = (rest[t.taskIdentifier] ?? Data()) + d
        while let i = b.firstIndex(of: 10) {
            let line = Data(b[b.startIndex..<i]); b = Data(b[(i + 1)...])
            guard let j = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            if j["event"] as? String == "open" { open_.insert(t.taskIdentifier) }
            if j["event"] as? String == "message", let m = j["message"] as? String, texts.count < 50 { texts.append(m) }
        }
        rest[t.taskIdentifier] = b.count > 10_000 ? Data() : b
    }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) { lock.lock(); failed_.insert(t.taskIdentifier); lock.unlock() }
}

/// One try to reach the PC from outside. Used by the link's thread only.
final class Away {
    enum End { case noInternet, noAnswer, noWay }
    private(set) var end: End?
    private(set) var hard = false
    private let fd: Int32, place: Place, hello: [UInt8], ear: Ear, began = Now.ms, call = Crypt.random(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    private final class Book { let lock = NSLock(); var doors: [(Int, Door)] = [] }
    private let book = Book()
    private var asked: [[UInt8]: Int] = [:], seen: [Int: Door] = [:], askedAt: Int64 = 0, calledAt: Int64 = 0, sealed = "", calls = 0, knockedAt: Int64 = 0, answeredAt: Int64 = 0
    private var targets: [Door] = [], extra: [Int32] = [], turn = 0, lookedAt: Int64 = 0

    init(_ fd: Int32, _ place: Place, _ hello: [UInt8]) {
        self.fd = fd; self.place = place; self.hello = hello; ear = Ear(place.reply)
        for (i, s) in Stun.servers.enumerated() {
            Thread.detachNewThread { [book] in if let a = Stun.address(s.0) { book.lock.lock(); book.doors.append((i, Door(ip: a, port: s.1))); book.lock.unlock() } }
        }
    }

    func step(_ now: Int64) {
        guard end == nil else { return }
        if calledAt == 0 {
            if now - askedAt > 250 {
                askedAt = now
                book.lock.lock(); let doors = book.doors; book.lock.unlock()
                for (i, d) in doors where seen[i] == nil { let id = Crypt.random(12); asked[id] = i; UDP.send(fd, Stun.ask(id), to: d.ip, port: d.port) }
            }
            let late = now - began > 1500
            if seen.count >= 2 || late && seen.count == 1, ear.open > 0, ear.settled || late {
                var c = Card(); c.time = UInt32(Date().timeIntervalSince1970); c.call = call
                for d in seen.values where !c.at.contains(d) { c.at.append(d) }
                hard = c.at.count > 1; c.hard = hard
                sealed = place.seal(c.bytes); ear.post(place.call, sealed); calledAt = now; calls = 1
            } else if now - began > 8000 { end = .noInternet }
            return
        }
        if answeredAt == 0 {
            for t in ear.take() {
                guard let c = Card(place.open(t)), c.type == 2, c.call == call else { continue }
                targets = c.at; answeredAt = now
                // A network with a new door for everybody: many doors at once, and the PC guesses one of them.
                if hard { UDP.allowMany(); while extra.count < 220, let s = UDP.open(small: true) { extra.append(s) } }
                break
            }
            // Once more: the PC may have been opening its line just then. It takes a call only once.
            if answeredAt == 0, calls == 1, now - calledAt > 2500 { calls = 2; ear.post(place.call, sealed) }
            if answeredAt == 0 { if now - calledAt > 8000 { end = .noAnswer }; return }
        }
        if now - knockedAt >= 200 {
            knockedAt = now
            for d in targets { UDP.send(fd, hello, to: d.ip, port: d.port) }
            if let d = targets.first, !extra.isEmpty { for _ in 0..<40 { UDP.send(extra[turn % extra.count], hello, to: d.ip, port: d.port); turn += 1 } }
        }
        if now - answeredAt > 14_000 { end = .noWay }
    }

    /// Something came to the main socket that isn't the PC's welcome.
    func heard(_ b: [UInt8], _ from: Door) {
        if let s = Stun.read(b), let i = asked[s.id] { seen[i] = s.door } else if b.count == 1, answeredAt > 0 { UDP.send(fd, hello, to: from.ip, port: from.port) }
    }
    /// What came to the many other sockets.
    func look<T>(_ now: Int64, _ read: ([UInt8]) -> T?) -> (answer: T, from: Door, fd: Int32)? {
        guard !extra.isEmpty, now - lookedAt >= 15 else { return nil }
        lookedAt = now
        var buf = [UInt8](repeating: 0, count: 2048)
        for s in extra {
            let r = UDP.receive(s, &buf, wait: false)
            guard r.count > 0 else { continue }
            if let a = read(Array(buf[0..<r.count])) { return (a, r.from, s) }
            if r.count == 1 { UDP.send(s, hello, to: r.from.ip, port: r.from.port) }      // the PC guessed this one
        }
        return nil
    }
    func close(keeping: Int32) { ear.close(); for s in extra where s != keeping { closeSocket(s) }; extra = [] }
}
func closeSocket(_ s: Int32) { close(s) }

import Combine
import SwiftUI
import UIKit
import Security

/// What the screens show: the PCs, which of them is open, and the settings. Everything here is on the main thread.
final class Model: ObservableObject {
    /// In the order they stand on the first page. The first one is the main one.
    @Published private(set) var machines: [Machine] = []
    /// The PC whose screen is open, or was last.
    @Published private(set) var now: Machine?
    /// The way from the first page into a PC and back. Both are there only while one turns into the other.
    enum Stage { case home, opening, desk, closing }
    @Published var stage = Stage.home
    var open: Bool { stage == .opening || stage == .desk }

    @Published var pairing = false
    @Published var pairProblem: String?
    @Published var numbers = ""
    /// What to say when it is the connection that is slow.
    @Published var slow = ""
    @Published var toast: String?
    @Published private(set) var inbox: [URL] = []
    /// Which PC a file came from, by the file's name.
    private(set) var origin = UserDefaults.standard.dictionary(forKey: "origin") as? [String: String] ?? [:]

    @Published var trackpad: Bool { didSet { set(trackpad, "trackpad") } }
    @Published var sound: Bool { didSet { set(sound, "sound"); hear(); wish() } }
    @Published var share: Bool { didSet { set(share, "share"); wish() } }
    @Published var quality: Int { didSet { set(quality, "quality"); look() } }
    @Published var pointerSpeed: Double { didSet { set(pointerSpeed, "pointer") } }
    @Published var wheelSpeed: Double { didSet { set(wheelSpeed, "wheel") } }
    @Published var wheelTurned: Bool { didSet { set(wheelTurned, "turned") } }
    @Published var showsNumbers: Bool { didSet { set(showsNumbers, "numbers") } }
    /// Straight into the PC used last.
    @Published var startsInside: Bool { didSet { set(startsInside, "inside") } }

    let speaker = Speaker(), rest = Rest(), guardian = Guardian()
    /// Where each PC's small screen is on the first page: it grows from there, and goes back there.
    var spots: [String: CGRect] = [:]
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    private(set) var glances = false
    var able: Bool { !rest.resting && !guardian.locked }
    private var meter: Timer?, pulse: Timer?, slowAt = Date.distantPast, toasting: DispatchWorkItem?, resting: DispatchWorkItem?, clip: (Int, [UInt8])?, widget = Widget(), dropped = false

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private func set(_ v: Any, _ k: String) { UserDefaults.standard.set(v, forKey: k) }

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["sound": true, "share": true, "pointer": 1.0, "wheel": 1.0])
        trackpad = d.bool(forKey: "trackpad"); sound = d.bool(forKey: "sound"); share = d.bool(forKey: "share"); quality = d.integer(forKey: "quality")
        pointerSpeed = d.double(forKey: "pointer"); wheelSpeed = d.double(forKey: "wheel"); wheelTurned = d.bool(forKey: "turned")
        showsNumbers = d.bool(forKey: "numbers"); startsInside = d.bool(forKey: "inside")
        if demo { show(); return }
        rest.changed = { [weak self] r in self?.rested(r) }
        guardian.opened = { [weak self] in self?.look(); self?.wish(); self?.pasteKept() }
        if ProcessInfo.processInfo.arguments.contains("-fresh") { return }
        machines = Kept.pcs.map { Machine($0, self) }; received()
        guard !machines.isEmpty else { return }
        guardian.close()
        if startsInside { let last = d.string(forKey: "last"); enter(machines.first { $0.id == last } ?? machines[0], at: .desk) }
        reach()
    }

    // MARK: the PCs

    func keep() { if !demo { Kept.pcs = machines.map(\.pc) } }
    /// On the first page every PC is connected. With one open, the others keep the connection they have, but nobody is looked for.
    func reach() {
        guard !rest.resting else { return }
        for m in machines { if !open { if !m.parted { m.connect(patient: true) } } else if m === now { m.connect(patient: false) } else if !m.there { m.disconnect() } }
    }
    func again() { for m in machines where !m.there { m.again() } }
    func first(_ m: Machine) { guard let i = machines.firstIndex(where: { $0 === m }) else { return }; withAnimation(Look.ease) { machines.move(fromOffsets: [i], toOffset: 0) }; keep(); face(m) }
    func forget(_ m: Machine) {
        m.forget(); withAnimation(Look.ease) { machines.removeAll { $0 === m } }; spots[m.id] = nil; if now === m { now = nil }
        keep(); if let f = machines.first { face(f) } else if !demo { Widget.remove(); Icons.forgetAll() }
        say("\(m.name) was removed")
    }

    // MARK: into a PC and back

    /// at: .desk goes there without the movement.
    func enter(_ m: Machine, at s: Stage = .opening) {
        guard stage == .home else { return }
        now = m; stage = s; numbers = ""; slow = ""; if !demo { UserDefaults.standard.set(m.id, forKey: "last") }
        reach(); m.link?.nudge(); hear(); look(); wish(); m.loadWindows()
        _ = m.player.take(seconds: 1); _ = m.link?.takeStops()
        pulse = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.feel() }
        meter = .scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.measure() }
    }
    func leave() {
        guard stage == .desk else { return }
        stage = .closing; numbers = ""; slow = ""; pulse?.invalidate(); pulse = nil; meter?.invalidate(); meter = nil
        hear(); wish()
    }
    /// The way back is done. Until then the big picture goes on, so it doesn't blur on its way.
    func landed() { guard stage == .closing else { return }; stage = .home; look(); reach() }
    private func hear() { if open, sound { speaker.start() } else { speaker.stop() } }
    func look() { for m in machines { m.look() }; UIApplication.shared.isIdleTimerDisabled = open && able }
    private func wish() { if !able { speaker.quiet() }; for m in machines { m.wish() } }
    func glance(_ on: Bool) { guard glances != on else { return }; glances = on; look() }

    private func measure() {
        guard let m = now, let link = m.link, m.there, !rest.resting, stage == .desk, let n = m.player.take(seconds: 5) else { return }
        numbers = "\(n.perSecond) pictures a second\n\(n.age) ms behind the PC\n\(link.rtt) ms there and back"
        link.stats("\(n.perSecond) pictures a second, \(n.age) ms old when shown (95% \(n.worst) ms), decoded in \(n.decode) ms, lost \(link.counters.lostPercent)%, waiting \(link.counters.queue) ms, there and back \(link.rtt) ms, decoder stopped \(n.failed) times" + speaker.report()
            + { let s = link.takeStops(); return s.count == 0 ? "" : ", nothing came \(s.count) times, \(s.longest) ms at most" }() + (machines.count > 1 ? ", \(machines.count) PCs" : ""))
    }
    /// Twice a second: whether the line is what makes it slow.
    private func feel() {
        guard let m = now, let link = m.link, open, m.there, !rest.resting else { if !slow.isEmpty { slow = "" }; return }
        let s = link.silence, r = link.rtt
        if s > 700 { slow = "Nothing comes through right now"; slowAt = Date() }
        else if r > 220 { slow = "Slow connection, \(r) ms"; slowAt = Date() }
        else if !slow.isEmpty, Date().timeIntervalSince(slowAt) > 2 { slow = "" }
    }

    /// Nobody sees Reach: no pictures, no sound. After a while the connections go too, unless files are on their way.
    private func rested(_ r: Bool) {
        resting?.cancel(); resting = nil
        if r { guardian.left(); let w = DispatchWorkItem { [weak self] in self?.tooLong() }; resting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: w) } else { guardian.back() }
        look(); wish()
        guard !r else { return }
        if dropped { dropped = false; reach() }
        for m in machines { _ = m.player.take(seconds: 1); if m.there, glances || m === now { m.link?.pictureBroken() } }      // iOS may have thrown away what was on the screen
        received(); if !guardian.locked { pasteKept() }
    }
    private func tooLong() {
        guard rest.resting else { return }
        if machines.contains(where: { $0.transfers.contains(where: \.open) }) { let w = DispatchWorkItem { [weak self] in self?.tooLong() }; resting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w); return }
        for m in machines { m.disconnect() }; dropped = true
    }

    func say(_ s: String) {
        toasting?.cancel(); withAnimation(Look.ease) { toast = s }
        UIAccessibility.post(notification: .announcement, argument: s)
        let w = DispatchWorkItem { [weak self] in withAnimation(Look.ease) { self?.toast = nil } }
        toasting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: w)
    }

    // MARK: what came from the PCs

    func copied(_ kind: Int, _ d: [UInt8]) {
        if !able { clip = (kind, d); return }         // iOS lets only the app in front write there
        let here: [UIPasteboard.OptionsKey: Any] = [.localOnly: true]
        if kind == 0 { UIPasteboard.general.setItems([["public.utf8-plain-text": String(decoding: d, as: UTF8.self)]], options: here) } else { UIPasteboard.general.setItems([["public.png": Data(d)]], options: here) }
        say(kind == 0 ? "Copied on the PC, ready to paste here" : "Picture copied on the PC, ready to paste here")
    }
    private func pasteKept() { if let c = clip { clip = nil; copied(c.0, c.1) } }
    /// The newest first.
    func received() {
        if demo { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let all = (try? FileManager.default.contentsOfDirectory(at: Machine.folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: .skipsHiddenFiles)) ?? []
            func at(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
            let l = all.map { ($0, at($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
            DispatchQueue.main.async { if let self, self.inbox != l { self.inbox = l } }
        }
    }
    func came(_ u: URL, from m: Machine) { origin[u.lastPathComponent] = m.name; keepOrigin() }
    private func keepOrigin() { if !demo { set(origin, "origin") } }
    func drop(_ u: URL) { origin[u.lastPathComponent] = nil; keepOrigin(); try? FileManager.default.removeItem(at: u); inbox.removeAll { $0 == u } }

    // MARK: pairing

    func pair(_ code: String, _ done: @escaping (Machine) -> Void) {
        guard !pairing, let me = Kept.me() else { return }
        pairing = true; pairProblem = nil
        let name = UIDevice.current.name
        Thread.detachNewThread { [weak self] in
            var end: Away.End?
            let pc = Pairing.run(code: code, me: me, name: name, trouble: { end = $0 }) { true }
            let why = end
            DispatchQueue.main.async {
                guard let self else { return }
                self.pairing = false
                guard let pc else {
                    switch why {
                    case .noInternet: self.pairProblem = "This iPhone has no internet connection right now."
                    case .noWay: self.pairProblem = "The PC answers, but this network lets no direct connection through. Try another Wi-Fi or mobile data."
                    default: self.pairProblem = "No PC answered to this code. It works for 5 minutes and only once: check it, or have the PC show a new one."
                    }
                    return
                }
                // The same PC once more: what is known about it stays.
                let id = Machine.name(pc.key); var place = self.machines.count
                if let i = self.machines.firstIndex(where: { $0.id == id }) { self.machines[i].disconnect(); self.machines.remove(at: i); place = i }
                let m = Machine(pc, self)
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.45)) { self.machines.insert(m, at: place) }
                self.keep(); m.connect(patient: true); self.say("\(m.name) is paired"); done(m)
            }
        }
    }

    // MARK: Tandem's widget, and its buttons

    func face(_ m: Machine) { if !demo, m === machines.first { widget.show(m.pc, m.state, m.status) } }
    func opened(_ u: URL) {
        guard let m = machines.first else { return }
        switch u.host ?? "" {
        case "screen": enter(m)
        case "lock": m.whenThere { m.power(.lock) }
        default: break
        }
    }

    // MARK: for screenshots and tests

    private(set) lazy var heard = speaker.demo()
    private func show() {
        let a = ProcessInfo.processInfo.arguments
        func pc(_ n: String) -> PC { PC(key: [], name: n, address: 0) }
        let study = Machine(pc("Study PC"), self, id: "1"); study.demo(status: Demo.status, windows: Demo.windows, apps: Demo.apps, laptop: true, film: true)
        machines = [study]
        if !a.contains("-one") {
            var s = PCStatus(); s.volume = 50; s.version = Model.version; s.front = "Library"
            let game = Machine(pc("Gaming PC"), self, id: "2"), living = Machine(pc("Living room"), self, id: "3")
            game.demo(status: s, windows: [], apps: Array(Demo.apps.suffix(6)), laptop: false, film: true); living.demo(status: nil, windows: [], apps: [], laptop: false, film: false)
            machines += [game, living]
        }
        inbox = ["Titration.xlsx", "Screenshot 12.png", "Chemistry page 212.pdf", "Lab setup.jpg"].map { Machine.folder.appendingPathComponent($0) }
        for (i, u) in inbox.enumerated() { origin[u.lastPathComponent] = i == 1 ? "Gaming PC" : "Study PC" }
        if a.contains("-screen") { now = study; stage = .desk }
        if a.contains("-locked") { guardian.demo() }
    }
}

/// The phone's own key (in the keychain, for this phone only) and the PCs it is paired with.
enum Kept {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "reach", kSecAttrAccount as String: "key"]
    static func me() -> KeyPair? {
        var q = query, out: CFTypeRef?; q[kSecReturnData as String] = true
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, let k = KeyPair(secret: Array(d)) { return k }
        let k = KeyPair()
        var a = query; a[kSecValueData as String] = Data(k.secret); a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(a as CFDictionary, nil) == errSecSuccess ? k : nil
    }
    static var pcs: [PC] {
        get {
            let d = UserDefaults.standard
            if let l = d.data(forKey: "pcs").flatMap({ try? JSONDecoder().decode([PC].self, from: $0) }) { return l }
            // Up to 1.1 there was only one, and what belongs to it had no PC's name.
            guard let one = d.data(forKey: "pc").flatMap({ try? JSONDecoder().decode(PC.self, from: $0) }) else { return [] }
            let id = Machine.name(one.key)
            for k in ["apps", "pinned", "recent"] { if let v = d.object(forKey: k) { d.set(v, forKey: "\(k)-\(id)") }; d.removeObject(forKey: k) }
            Kept.pcs = [one]
            for f in (try? FileManager.default.contentsOfDirectory(atPath: Machine.folder.path)) ?? [] where f.hasPrefix(".part-") { try? FileManager.default.removeItem(at: Machine.folder.appendingPathComponent(f)) }
            return [one]
        }
        set { let d = UserDefaults.standard; if let v = try? JSONEncoder().encode(newValue) { d.set(v, forKey: "pcs"); d.removeObject(forKey: "pc") } }
    }
}

enum Demo {
    static let status: PCStatus = { var s = PCStatus(); s.battery = 84; s.charging = true; s.volume = 30; s.version = Model.version; s.front = "Chemistry notes"; return s }()
    static let apps = ["Brave", "Notepad", "File Explorer", "Spotify", "Calculator", "GitHub Desktop", "Paint", "Rocket League", "Steam", "Task Manager", "Terminal", "WhatsApp"].map { AppItem(id: $0, name: $0) }
    static let windows = [WindowItem(id: 1, front: true, small: false, title: "Chemistry notes", app: "Notepad"), WindowItem(id: 2, front: false, small: false, title: "Downloads", app: "File Explorer"), WindowItem(id: 3, front: false, small: true, title: "Discover Weekly", app: "Spotify")]
    static func files(_ p: String) -> [FileItem] {
        if p.isEmpty { return ["Desktop", "Downloads", "Documents", "Pictures"].map { FileItem(kind: .folder, name: $0, path: "C:\\" + $0, size: 0, time: 0) } + [FileItem(kind: .drive, name: "Data (D:)", path: "D:\\", size: 212_000_000_000, time: 0)] }
        return [("Lab reports", 0, FileItem.Kind.folder), ("Semester plan.pdf", 824_000, .file), ("Titration.xlsx", 48_200, .file), ("Whiteboard.jpg", 3_410_000, .file), ("Lecture 12.mp4", 418_000_000, .file)].map { FileItem(kind: $0.2, name: $0.0, path: FileItem.join(p, $0.0), size: Int64($0.1), time: 1_798_700_000) }
    }
}

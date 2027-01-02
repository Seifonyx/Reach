import SwiftUI
import UIKit

/// One PC this phone is paired with: its connection, its picture, and what it says about itself. Everything here is on the main thread.
final class Machine: ObservableObject, Identifiable {
    /// Made from the PC's key: the same after every start.
    let id: String
    @Published private(set) var pc: PC
    @Published private(set) var state = LinkState.off
    @Published private(set) var far = false
    /// Why there is no connection, in words.
    @Published private(set) var ended: String?
    @Published private(set) var trouble: String?
    /// Looked for everywhere at least once, and nobody answered.
    @Published private(set) var missed = false
    /// It was sent to sleep from here.
    @Published private(set) var asleep = false
    @Published private(set) var screen = ScreenInfo()
    @Published private(set) var status: PCStatus?
    /// There is a picture of its screen to show.
    @Published private(set) var pictured = false
    @Published private(set) var places: [FileItem] = []
    @Published private(set) var windows: [WindowItem] = []
    @Published private(set) var apps: [AppItem] = []
    @Published private(set) var transfers: [Transfers.Item] = []
    /// App ids: the ones kept by hand, and the ones started lately.
    @Published private(set) var pinned: [String] { didSet { set(pinned, "pinned") } }
    @Published private(set) var recent: [String] { didSet { set(recent, "recent") } }
    /// It has a battery: it is drawn as a laptop.
    @Published private(set) var laptop: Bool { didSet { set(laptop, "laptop") } }

    let player = Player(), icons = Icons(), files: Transfers
    private(set) var link: Link?
    private unowned let model: Model
    /// Ended on purpose, here or at the PC: it stays so until somebody opens it again.
    private(set) var parted = false
    private var then: (() -> Void)?, wanted = (on: false, small: false), turn = 0

    var name: String { pc.name }
    var there: Bool { state == .connected }
    /// Somebody is signed in there: files, apps and sound are there.
    var person: Bool { there && status?.nobody != true }

    static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("From the PC")
    static func name(_ key: [UInt8]) -> String { Crypt.sha(key).prefix(6).map { String(format: "%02x", $0) }.joined() }
    private func set(_ v: Any, _ k: String) { if !model.demo { UserDefaults.standard.set(v, forKey: "\(k)-\(id)") } }

    init(_ p: PC, _ m: Model, id: String? = nil) {
        pc = p; model = m; let i = id ?? Machine.name(p.key); self.id = i
        let d = UserDefaults.standard
        pinned = d.stringArray(forKey: "pinned-\(i)") ?? []; recent = d.stringArray(forKey: "recent-\(i)") ?? []
        laptop = d.object(forKey: "laptop-\(i)") as? Bool ?? true
        apps = d.data(forKey: "apps-\(i)").flatMap { try? JSONDecoder().decode([AppItem].self, from: $0) } ?? []
        files = Transfers(folder: Machine.folder, mark: i)
        files.changed = { [weak self] l in DispatchQueue.main.async { self?.moved(l) } }
        player.onFirst = { [weak self] in self?.pictured = true }
    }

    // MARK: the connection

    /// patient: it isn't the one in use, so it is looked for only now and then once it didn't answer.
    func connect(patient: Bool) {
        link?.patient(patient)
        guard let me = Kept.me(), link == nil, !model.demo else { return }
        ended = nil; trouble = nil; missed = false; parted = false; state = .looking; status = nil; wanted = (false, false)
        let l = Link(pc: pc, me: me)
        link = l; l.patient(patient); icons.link = l; player.start(l)
        // On the main thread, and only while this is still the connection.
        let here: (@escaping (Machine, Link) -> Void) -> Void = { [weak self, weak l] act in DispatchQueue.main.async { if let self, let l, self.link === l { act(self, l) } } }
        l.onState = { s in here { $0.became(s, $1) } }
        l.onScreen = { s in here { m, _ in m.screen = s } }
        l.onPcEnded = { here { m, _ in m.disconnect("The PC ended the connection", parted: true) } }
        l.onAddress = { a in here { m, _ in m.pc.address = a; m.model.keep() } }
        l.onMissed = { here { m, _ in if !m.there { m.missed = true } } }
        l.onStatus = { s in here { m, _ in m.says(s) } }
        l.onTrouble = { e in here { m, _ in
            switch e {
            case .noInternet: m.trouble = "This iPhone has no internet connection right now."
            case .noAnswer: m.trouble = "It doesn't answer. It has to be on, awake and online."
            case .noWay: m.trouble = "It answers, but this network lets no direct connection through. Another Wi-Fi or mobile data may work."
            }
        } }
        l.onPicture = { [player] p in player.show(p) }
        l.onCursor = { [player] c in player.cursorMoved(c) }
        l.onShape = { [player] s in player.cursorShape(s) }
        l.onSound = { [speaker = model.speaker] p in speaker.came(p) }        // a PC sends it only when it was asked to
        l.onFile = { [files] k, d in files.came(k, d) }
        l.onClip = { k, d in here { m, _ in m.model.copied(k, d) } }
        look(); wish()
        l.start()
    }
    private func became(_ s: LinkState, _ l: Link) {
        guard s != .off else { return }
        state = s; far = l.far
        files.link(s == .connected ? l : nil)
        if s == .connected {
            trouble = nil; missed = false; asleep = false; player.startOver(); if model.now === self { model.speaker.fresh(far: l.far) }
            wish(); l.stats("connected " + l.way + ", version " + Model.version)
            loadApps(); loadWindows(); loadPlaces(); look()
            let t = then; then = nil; t?()
        } else { status = nil }
        model.face(self)
    }
    private func says(_ s: PCStatus) {
        guard status != s else { return }
        let new = status?.version != s.version, front = status?.front != s.front
        status = s; if laptop != (s.battery != nil) { laptop = s.battery != nil }
        if new { look() }; if front { loadWindows() }
        model.face(self)
    }
    func disconnect(_ why: String? = nil, parted p: Bool = false) {
        parted = p
        link?.stop(); link = nil; icons.link = nil; files.link(nil); player.stop()
        then = nil; pictured = false; screen = ScreenInfo(); state = .off; ended = why; trouble = nil; missed = false; status = nil; windows = []
        model.face(self); if model.now === self { model.look() }
    }
    /// Look for it right now.
    func again() { asleep = false; missed = false; trouble = nil; if let link { link.nudge() } else { connect(patient: true) } }
    func forget() {
        disconnect(); icons.forget()
        for k in ["pinned", "recent", "apps", "laptop"] { UserDefaults.standard.removeObject(forKey: "\(k)-\(id)") }
    }
    /// Runs once the PC is there, now or in a moment.
    func whenThere(_ act: @escaping () -> Void) { if there { act() } else { then = act; connect(patient: false); link?.nudge() } }

    /// Tells the PC whether anybody looks, and how good the picture should be.
    func look() {
        let open = model.now === self && model.stage != .home, on = open && model.able
        // The first page shows the screen small. A PC with 1.0 doesn't know that and would light up its screen for it.
        let small = !open && model.able && model.glances && status != nil && (status?.version ?? "").compare("1.1", options: .numeric) != .orderedAscending
        let m = model; turn += 1; let t = turn
        link?.want(playing: on || small, small: small, quality: m.quality)
        // Mobile data costs: from outside one look, and then it stands still.
        if small, far { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in guard let self, self.turn == t else { return }; self.link?.want(playing: false, quality: m.quality) } }
    }
    func wish() { link?.wish(sound: model.now === self && model.open && model.able && model.sound, share: model.share && !model.guardian.locked) }

    func tell(_ s: String) { model.say(s) }

    // MARK: what the phone asks of it

    private func ask(_ what: Ask, _ body: [UInt8] = [], said: String? = nil, _ done: @escaping (Link.Answer) -> Void = { _ in }) {
        guard let link else { if model.demo, let said { model.say(said) } else if !model.demo { model.say("\(name) isn't connected") }; return }
        link.ask(what, body) { [weak self] a in DispatchQueue.main.async {
            if a.ok { if let said { self?.model.say(said) } } else if !a.why.isEmpty { self?.model.say(a.why) }
            done(a)
        } }
    }
    func power(_ p: Power) {
        let said = switch p { case .lock: "\(name) is locked"; case .sleep: "\(name) goes to sleep"; case .restart: "\(name) restarts"; case .shutDown: "\(name) shuts down"; case .screenOff: "Its screen is off" }
        ask(.power, [p.rawValue], said: said) { [weak self] a in if a.ok, p == .sleep { self?.asleep = true } }
    }
    func volume(_ v: Int) { let n = max(0, min(100, v)); status?.volume = n; status?.muted = false; link?.ask(.volume, [UInt8(n), 0]) }
    func mute() { let m = !(status?.muted ?? false); status?.muted = m; link?.ask(.volume, [255, m ? 1 : 0]) }
    func press(_ keys: [Int]) { for k in keys { link?.key(k, down: true) }; for k in keys.reversed() { link?.key(k, down: false) } }

    func loadWindows() { guard link != nil else { return }; link?.ask(.windows) { [weak self] a in DispatchQueue.main.async { if a.ok { let l = WindowItem.list(a.body); if self?.windows != l { self?.windows = l } } } } }
    private func loadPlaces() { list("") { [weak self] l, _ in if let l { self?.places = l } } }
    func show(_ w: WindowItem) {
        if model.demo { windows = windows.map { WindowItem(id: $0.id, front: $0.id == w.id, small: $0.small && $0.id != w.id, title: $0.title, app: $0.app) }; return }
        ask(.windowShow, Writer().u32(w.id).bytes) { [weak self] _ in self?.loadWindows() }
    }
    func close(_ w: WindowItem) { ask(.windowClose, Writer().u32(w.id).bytes) { [weak self] _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.loadWindows() } } }

    func loadApps() { link?.ask(.apps, seconds: 30) { [weak self] a in DispatchQueue.main.async {
        guard let self, a.ok else { return }
        let l = AppItem.list(a.body); if !l.isEmpty, l != self.apps { self.apps = l; if let d = try? JSONEncoder().encode(l) { self.set(d, "apps") } }
    } } }
    func start(_ a: AppItem) {
        recent = ([a.id] + recent.filter { $0 != a.id }).prefix(12).map { $0 }
        whenThere { [weak self] in self?.ask(.appStart, Writer().str(a.id).bytes, said: "\(a.name) starts") }
    }
    func pin(_ a: AppItem) { if pinned.contains(a.id) { pinned.removeAll { $0 == a.id } } else { pinned.append(a.id) } }
    /// Kept ones first, then the latest.
    var favourites: [AppItem] { let all = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); return (pinned + recent.filter { !pinned.contains($0) }).compactMap { all[$0] } }

    // MARK: clipboard and files

    func sendClip(andPaste: Bool = false) {
        let b = UIPasteboard.general
        guard let link else { model.say(model.demo ? "On \(name)'s clipboard" : "\(name) isn't connected"); return }
        if b.hasStrings, let s = b.string, !s.isEmpty { link.large(Writer(Say.clip).u8(0).raw(Array(s.utf8)).bytes) }
        else if b.hasImages, let p = b.image?.pngData(), p.count < 7 << 20 { link.large(Writer(Say.clip).u8(1).raw(Array(p)).bytes) }
        else { model.say("Nothing is copied on this iPhone"); return }
        if andPaste { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.press([17, 86]) } } else { model.say("On \(name)'s clipboard") }
    }
    func list(_ path: String, _ done: @escaping ([FileItem]?, String) -> Void) {
        if model.demo { done(Demo.files(path), ""); return }
        guard let link else { done(nil, "\(name) isn't connected"); return }
        link.ask(.files, Writer().str(path).bytes, seconds: 20) { a in let l = a.ok ? FileItem.list(a.body, in: path) : nil; DispatchQueue.main.async { done(l, a.why) } }
    }
    /// Where files go that are sent without choosing a folder.
    var inbox: String { places.first { $0.name == "Downloads" }?.path ?? places.first { $0.kind == .folder }?.path ?? "" }
    private func moved(_ l: [Transfers.Item]) {
        for i in l where i.state == .done && transfers.first(where: { $0.id == i.id })?.state != .done { if !i.incoming { model.say("\(i.saved) is on \(name)") } else if let f = i.file { model.came(f, from: self) }; model.received() }
        transfers = l
    }

    // MARK: for screenshots and tests

    func demo(status s: PCStatus?, windows w: [WindowItem], apps a: [AppItem], laptop l: Bool, film: Bool) {
        laptop = l; status = s; windows = w; apps = a; pinned = a.prefix(4).map(\.id); recent = []
        places = Demo.files(""); icons.demo(a.map(\.id) + w.map { "w\($0.id)" })
        guard film else { state = .looking; missed = true; return }
        state = .connected; screen = ScreenInfo(width: 1920, height: 1080, videoWidth: 1920, videoHeight: 1080); pictured = true
        player.demo()
    }
}

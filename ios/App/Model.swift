import SwiftUI
import UIKit
import Security

/// What the screens show, and the one link. Everything here is on the main thread.
final class Model: ObservableObject {
    @Published var pc: PC?
    /// The PC's screen is open. The connection itself stays as long as Reach is in use.
    @Published var open = false
    @Published var state = LinkState.off
    @Published var far = false
    @Published var ended: String?
    @Published var trouble: String?
    @Published var pairing = false
    @Published var pairProblem: String?
    @Published var screen = ScreenInfo()
    @Published var status: PCStatus?
    @Published var numbers = ""
    /// What to say when it is the connection that is slow.
    @Published var slow = ""
    /// There is a picture of the PC's screen to show.
    @Published var pictured = false
    @Published var places: [FileItem] = []
    @Published var toast: String?
    @Published var windows: [WindowItem] = []
    @Published var apps: [AppItem] = []
    @Published var transfers: [Transfers.Item] = []
    @Published var guide = false
    /// App ids: the ones kept by hand, and the ones started lately.
    @Published var pinned: [String] { didSet { set(pinned, "pinned") } }
    @Published var recent: [String] { didSet { set(recent, "recent") } }

    @Published var trackpad: Bool { didSet { set(trackpad, "trackpad") } }
    @Published var sound: Bool { didSet { set(sound, "sound"); wish() } }
    @Published var share: Bool { didSet { set(share, "share"); wish() } }
    @Published var quality: Int { didSet { set(quality, "quality"); look() } }
    @Published var pointerSpeed: Double { didSet { set(pointerSpeed, "pointer") } }
    @Published var wheelSpeed: Double { didSet { set(wheelSpeed, "wheel") } }
    @Published var wheelTurned: Bool { didSet { set(wheelTurned, "turned") } }

    let player = Player(), speaker = Speaker(), rest = Rest(), guardian = Guardian()
    let files: Transfers, icons = Icons()
    private(set) var link: Link?
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    private var meter: Timer?, pulse: Timer?, slowAt = Date.distantPast, glances = false, glanceTurn = 0, toasting: DispatchWorkItem?, resting: DispatchWorkItem?, clip: (Int, [UInt8])?
    private var then: (() -> Void)?, widget = Widget()

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private func set(_ v: Any, _ k: String) { UserDefaults.standard.set(v, forKey: k) }

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["sound": true, "share": true, "pointer": 1.0, "wheel": 1.0])
        trackpad = d.bool(forKey: "trackpad"); sound = d.bool(forKey: "sound"); share = d.bool(forKey: "share"); quality = d.integer(forKey: "quality")
        pointerSpeed = d.double(forKey: "pointer"); wheelSpeed = d.double(forKey: "wheel"); wheelTurned = d.bool(forKey: "turned")
        pinned = d.stringArray(forKey: "pinned") ?? []; recent = d.stringArray(forKey: "recent") ?? []
        files = Transfers(folder: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("From the PC"))
        files.changed = { [weak self] l in DispatchQueue.main.async { self?.moved(l) } }
        if demo { show(); return }
        rest.changed = { [weak self] r in self?.rested(r) }
        guardian.opened = { [weak self] in self?.look(); self?.wish(); self?.pasteKept() }
        if ProcessInfo.processInfo.arguments.contains("-fresh") { return }
        pc = Kept.pc
        apps = d.data(forKey: "apps").flatMap { try? JSONDecoder().decode([AppItem].self, from: $0) } ?? []
        if pc != nil { guardian.close(); connect() }
    }

    // MARK: the connection

    func connect() {
        guard let pc, let me = Kept.me(), link == nil else { return }
        ended = nil; trouble = nil; state = .looking; screen = ScreenInfo(); status = nil
        let l = Link(pc: pc, me: me)
        link = l
        icons.link = l; speaker.start(); player.start(l)
        l.onState = { [weak self] s in DispatchQueue.main.async { self?.became(s, l) } }
        l.onScreen = { [weak self] s in DispatchQueue.main.async { if self?.link === l { self?.screen = s } } }
        l.onPcEnded = { [weak self] in DispatchQueue.main.async { if self?.link === l { self?.disconnect("The PC ended the connection") } } }
        l.onAddress = { [weak self] a in DispatchQueue.main.async { guard let self, self.pc != nil else { return }; self.pc?.address = a; Kept.pc = self.pc } }
        l.onStatus = { [weak self] s in DispatchQueue.main.async { guard let self, self.link === l else { return }; if self.status != s { let new = self.status?.version != s.version; self.status = s; if new { self.look() }; self.face() } } }
        l.onTrouble = { [weak self] e in DispatchQueue.main.async {
            guard let self, self.link === l else { return }
            switch e {
            case .noInternet: self.trouble = "This iPhone has no internet connection right now."
            case .noAnswer: self.trouble = "The PC doesn't answer. It has to be on, awake and online."
            case .noWay: self.trouble = "The PC answers, but this network lets no direct connection through. Another Wi-Fi or mobile data may work."
            }
        } }
        l.onPicture = { [player] p in player.show(p) }
        l.onCursor = { [player] c in player.cursorMoved(c) }
        l.onShape = { [player] s in player.cursorShape(s) }
        l.onSound = { [speaker] p in speaker.came(p) }
        l.onFile = { [files] k, d in files.came(k, d) }
        l.onClip = { [weak self] k, d in DispatchQueue.main.async { self?.copied(k, d) } }
        pictured = false; player.onFirst = { [weak self] in self?.pictured = true }
        look(); wish()
        l.start()
        pulse = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.feel() }
        meter = .scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.measure() }
    }
    private func became(_ s: LinkState, _ l: Link) {
        guard link === l, s != .off else { return }
        state = s; far = l.far
        files.link(s == .connected ? l : nil)
        if s == .connected {
            trouble = nil; player.startOver(); speaker.fresh(far: l.far); wish(); l.stats("connected " + l.way + ", version " + Model.version)
            loadApps(); loadWindows(); loadPlaces(); look()
            let t = then; then = nil; t?()
        } else { status = nil }
        face()
    }
    private func measure() {
        guard let link, state == .connected, !rest.resting, open, let n = player.take(seconds: 5) else { return }
        numbers = "\(n.perSecond) pictures a second\n\(n.age) ms behind the PC\n\(link.rtt) ms there and back"
        link.stats("\(n.perSecond) pictures a second, \(n.age) ms old when shown (95% \(n.worst) ms), decoded in \(n.decode) ms, lost \(link.counters.lostPercent)%, waiting \(link.counters.queue) ms, there and back \(link.rtt) ms, decoder stopped \(n.failed) times" + speaker.report()
            + { let s = link.takeStops(); return s.count == 0 ? "" : ", nothing came \(s.count) times, \(s.longest) ms at most" }() + (trackpad ? ", mouse" : ", finger"))
    }
    /// Twice a second: whether the line is what makes it slow.
    private func feel() {
        guard let link, open, state == .connected, !rest.resting else { if !slow.isEmpty { slow = "" }; return }
        let s = link.silence, r = link.rtt
        if s > 700 { slow = "Nothing comes through right now"; slowAt = Date() }
        else if r > 220 { slow = "Slow connection, \(r) ms"; slowAt = Date() }
        else if !slow.isEmpty, Date().timeIntervalSince(slowAt) > 2 { slow = "" }
    }
    func disconnect(_ why: String? = nil) {
        link?.stop(); link = nil; icons.link = nil; files.link(nil)
        player.stop(); speaker.stop(); meter?.invalidate(); meter = nil; pulse?.invalidate(); pulse = nil; slow = ""; pictured = false; screen = ScreenInfo()
        open = false; state = .off; ended = why; numbers = ""; status = nil; windows = []
        UIApplication.shared.isIdleTimerDisabled = false
        face()
    }
    func forget() { disconnect(); pc = nil; Kept.pc = nil; apps = []; pinned = []; recent = []; UserDefaults.standard.removeObject(forKey: "apps"); icons.forget(); Widget.remove() }

    /// Runs once the PC is there, now or in a moment.
    func whenThere(_ act: @escaping () -> Void) { if state == .connected { act() } else { then = act; connect() } }

    // MARK: the screen

    func openScreen() {
        if !UserDefaults.standard.bool(forKey: "guided") { guide = true; UserDefaults.standard.set(true, forKey: "guided") }
        open = true
        if !demo { connect(); look(); _ = player.take(seconds: 1); _ = link?.takeStops() }
    }
    func closeScreen() { open = false; numbers = ""; look() }
    /// Tells the PC whether anybody looks, and how good the picture should be.
    private func look() {
        let able = !rest.resting && !guardian.locked, on = open && able
        // The first page shows the screen small. A PC with 1.0 doesn't know that and would light up its screen for it.
        let small = !open && able && glances && (status?.version ?? "").compare("1.1", options: .numeric) != .orderedAscending && status != nil
        glanceTurn += 1; let turn = glanceTurn
        link?.want(playing: on || small, small: small, quality: quality)
        // Mobile data costs: from outside one look, and then it stands still.
        if small, far { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in guard let self, self.glanceTurn == turn else { return }; self.link?.want(playing: false, quality: self.quality) } }
        UIApplication.shared.isIdleTimerDisabled = on
    }
    func glance(_ on: Bool) { glances = on; if !demo { look() } }
    private func wish() {
        let on = sound && !rest.resting && !guardian.locked
        if !on { speaker.quiet() }
        link?.wish(sound: on, share: share && !guardian.locked)
    }

    /// Nobody sees Reach: no pictures, no sound. After a while the connection goes too, unless files are on their way.
    private func rested(_ r: Bool) {
        resting?.cancel(); resting = nil
        if r { guardian.left(); let w = DispatchWorkItem { [weak self] in self?.tooLong() }; resting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: w) } else { guardian.back() }
        look(); wish()
        guard !r else { return }
        if dropped { dropped = false; connect() }
        _ = player.take(seconds: 1); if open || glances { link?.pictureBroken() }      // iOS may have thrown away what was on the screen
        if !guardian.locked { pasteKept() }
    }
    private var dropped = false
    private func tooLong() {
        guard rest.resting, link != nil else { return }
        if transfers.contains(where: \.open) { let w = DispatchWorkItem { [weak self] in self?.tooLong() }; resting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w); return }
        let was = open; disconnect(); open = was; dropped = true
    }

    // MARK: what the first page does

    func say(_ s: String) {
        toasting?.cancel(); withAnimation(.snappy) { toast = s }
        let w = DispatchWorkItem { [weak self] in withAnimation(.snappy) { self?.toast = nil } }
        toasting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: w)
    }
    private func ask(_ what: Ask, _ body: [UInt8] = [], said: String? = nil, _ done: @escaping (Link.Answer) -> Void = { _ in }) {
        guard let link else { if demo, let said { say(said) } else if !demo { say("Not connected to the PC") }; return }
        link.ask(what, body) { [weak self] a in DispatchQueue.main.async {
            if a.ok { if let said { self?.say(said) } } else if !a.why.isEmpty { self?.say(a.why) }
            done(a)
        } }
    }
    func power(_ p: Power) {
        let said = switch p { case .lock: "The PC is locked"; case .sleep: "The PC goes to sleep"; case .restart: "The PC restarts"; case .shutDown: "The PC shuts down"; case .screenOff: "Its screen is off" }
        ask(.power, [p.rawValue], said: said)
    }
    func volume(_ v: Int) { status?.volume = v; status?.muted = false; ask(.volume, [UInt8(v), 0]) }
    func mute() { let m = !(status?.muted ?? false); status?.muted = m; ask(.volume, [255, m ? 1 : 0]) }
    /// 179 play or pause, 176 next, 177 back: keys every keyboard has.
    func media(_ key: Int) { press([key]) }
    func press(_ keys: [Int]) { for k in keys { link?.key(k, down: true) }; for k in keys.reversed() { link?.key(k, down: false) } }

    func loadWindows() { guard link != nil else { return }; ask(.windows) { [weak self] a in if a.ok { self?.windows = WindowItem.list(a.body) } } }
    /// The folders on the first page.
    private func loadPlaces() { list("") { [weak self] l, _ in if let l { self?.places = Array(l.filter { $0.kind == .folder }.prefix(4)) } } }
    func show(_ w: WindowItem) { ask(.windowShow, Writer().u32(w.id).bytes); openScreen() }
    func close(_ w: WindowItem) { ask(.windowClose, Writer().u32(w.id).bytes) { [weak self] _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.loadWindows() } } }

    func loadApps() { link?.ask(.apps, seconds: 30) { [weak self] a in DispatchQueue.main.async {
        guard let self, a.ok else { return }
        let l = AppItem.list(a.body); if !l.isEmpty, l != self.apps { self.apps = l; self.set(try! JSONEncoder().encode(l), "apps") }
    } } }
    func start(_ a: AppItem, look: Bool = true) {
        recent = ([a.id] + recent.filter { $0 != a.id }).prefix(12).map { $0 }
        whenThere { [weak self] in self?.ask(.appStart, Writer().str(a.id).bytes, said: "\(a.name) starts") }
        if look { openScreen() }
    }
    func pin(_ a: AppItem) { if pinned.contains(a.id) { pinned.removeAll { $0 == a.id } } else { pinned.append(a.id) } }
    /// What stands on the first page: kept ones first, then the latest.
    var favourites: [AppItem] { let all = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); return (pinned + recent.filter { !pinned.contains($0) }).compactMap { all[$0] }.prefix(8).map { $0 } }

    // MARK: clipboard

    private func copied(_ kind: Int, _ d: [UInt8]) {
        if rest.resting || guardian.locked { clip = (kind, d); return }         // iOS lets only the app in front write there
        let day: [UIPasteboard.OptionsKey: Any] = [.localOnly: true]
        if kind == 0 { UIPasteboard.general.setItems([["public.utf8-plain-text": String(decoding: d, as: UTF8.self)]], options: day) } else { UIPasteboard.general.setItems([["public.png": Data(d)]], options: day) }
        say(kind == 0 ? "Copied on the PC, ready to paste here" : "Picture copied on the PC, ready to paste here")
    }
    private func pasteKept() { if let c = clip { clip = nil; copied(c.0, c.1) } }
    func fetchClip() { ask(.clip) }
    func sendClip(andPaste: Bool = false) {
        let b = UIPasteboard.general
        guard let link else { say("Not connected to the PC"); return }
        if b.hasStrings, let s = b.string, !s.isEmpty { link.large(Writer(Say.clip).u8(0).raw(Array(s.utf8)).bytes) }
        else if b.hasImages, let p = b.image?.pngData(), p.count < 7 << 20 { link.large(Writer(Say.clip).u8(1).raw(Array(p)).bytes) }
        else { say("Nothing to paste on this iPhone"); return }
        if andPaste { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.press([17, 86]) } } else { say("On the PC's clipboard") }
    }

    // MARK: files

    func list(_ path: String, _ done: @escaping ([FileItem]?, String) -> Void) {
        if demo { done(Demo.files(path), ""); return }
        guard let link else { done(nil, "Not connected to the PC"); return }
        link.ask(.files, Writer().str(path).bytes, seconds: 20) { a in let l = a.ok ? FileItem.list(a.body, in: path) : nil; DispatchQueue.main.async { done(l, a.why) } }
    }
    private func moved(_ l: [Transfers.Item]) {
        for i in l where i.state == .done && !i.incoming && transfers.first(where: { $0.id == i.id })?.state != .done { say("\(i.saved) is on the PC") }
        transfers = l
    }

    // MARK: pairing

    func pair(_ code: String) {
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
                if let pc { Kept.pc = pc; self.pc = pc; self.connect() } else {
                    switch why {
                    case .noInternet: self.pairProblem = "This iPhone has no internet connection right now."
                    case .noWay: self.pairProblem = "The PC answers, but this network lets no direct connection through. Try another Wi-Fi or mobile data."
                    default: self.pairProblem = "No PC answered to this code. It works for 5 minutes and only once: check it, or have the PC show a new one."
                    }
                }
            }
        }
    }

    // MARK: Tandem's widget, and its buttons

    private func face() { if !demo { widget.show(pc, state, status) } }
    func opened(_ u: URL) {
        switch u.host ?? "" {
        case "screen": openScreen()
        case "lock": whenThere { [weak self] in self?.power(.lock) }
        default: break
        }
    }

    // MARK: for screenshots and tests

    private(set) lazy var heard = speaker.demo()
    private func show() {
        pc = PC(key: [], name: "STUDY-PC", address: 0); state = .connected
        screen = ScreenInfo(width: 1920, height: 1080, videoWidth: 1920, videoHeight: 1080)
        status = Demo.status; apps = Demo.apps; pinned = Demo.apps.prefix(8).map(\.id); recent = []; windows = Demo.windows; pictured = true; icons.demo(Demo.apps.map(\.id) + Demo.windows.map { "w\($0.id)" }); places = Array(Demo.files("").prefix(4))
        UserDefaults.standard.set(true, forKey: "guided")
        open = ProcessInfo.processInfo.arguments.contains("-screen")
        if ProcessInfo.processInfo.arguments.contains("-locked") { guardian.demo() }
        player.demo()
    }
}

/// The phone's own key (in the keychain, for this phone only) and the PC it is paired with.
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
    static var pc: PC? {
        get { UserDefaults.standard.data(forKey: "pc").flatMap { try? JSONDecoder().decode(PC.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "pc") }
    }
}

enum Demo {
    static let status: PCStatus = { var s = PCStatus(); s.battery = 84; s.charging = true; s.volume = 30; s.version = Model.version; s.front = "Chemistry notes"; return s }()
    static let apps = ["Brave", "Calculator", "File Explorer", "GitHub Desktop", "Notepad", "Paint", "Rocket League", "Spotify", "Steam", "Task Manager", "Terminal", "WhatsApp"].map { AppItem(id: $0, name: $0) }
    static let windows = [WindowItem(id: 1, front: true, small: false, title: "Chemistry notes", app: "Notepad"), WindowItem(id: 2, front: false, small: false, title: "Downloads", app: "File Explorer"), WindowItem(id: 3, front: false, small: true, title: "Discover Weekly", app: "Spotify")]
    static func files(_ p: String) -> [FileItem] {
        if p.isEmpty { return ["Desktop", "Downloads", "Documents", "Pictures"].map { FileItem(kind: .folder, name: $0, path: "C:\\" + $0, size: 0, time: 0) } + [FileItem(kind: .drive, name: "Data (D:)", path: "D:\\", size: 212_000_000_000, time: 0)] }
        return [("Lab reports", 0, FileItem.Kind.folder), ("Semester plan.pdf", 824_000, .file), ("Titration.xlsx", 48_200, .file), ("Whiteboard.jpg", 3_410_000, .file), ("Lecture 12.mp4", 418_000_000, .file)].map { FileItem(kind: $0.2, name: $0.0, path: FileItem.join(p, $0.0), size: Int64($0.1), time: 1_798_700_000) }
    }
}

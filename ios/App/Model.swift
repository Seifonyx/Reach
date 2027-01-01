import SwiftUI
import UIKit
import Security

/// What the screens show, and the one link. Everything here is on the main thread.
final class Model: ObservableObject {
    @Published var pc: PC?
    @Published var open = false
    @Published var state = LinkState.off
    @Published var ended: String?
    @Published var trouble: String?
    @Published var pairing = false
    @Published var pairProblem: String?
    @Published var screen = ScreenInfo()
    @Published var numbers = ""
    @Published var trackpad: Bool { didSet { UserDefaults.standard.set(trackpad, forKey: "trackpad") } }
    let player = Player()
    private(set) var link: Link?
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    private var meter: Timer?
    let rest = Rest()

    init() {
        trackpad = UserDefaults.standard.bool(forKey: "trackpad")
        if demo {
            pc = PC(key: [], name: "STUDY-PC", address: 0); open = true; state = .connected
            screen = ScreenInfo(width: 1920, height: 1080, videoWidth: 1920, videoHeight: 1080)
            player.demo()
            return
        }
        rest.changed = { [weak self] r in self?.rested(r) }
        if ProcessInfo.processInfo.arguments.contains("-fresh") { return }
        pc = Kept.pc
        if pc != nil { connect() }
    }

    func connect() {
        guard let pc, let me = Kept.me(), link == nil else { return }
        ended = nil; trouble = nil; open = true; state = .looking; screen = ScreenInfo()
        let l = Link(pc: pc, me: me)
        link = l
        player.start(l)
        l.onState = { [weak self] s in DispatchQueue.main.async { self?.became(s, l) } }
        l.onScreen = { [weak self] s in DispatchQueue.main.async { if self?.link === l { self?.screen = s } } }
        l.onPcEnded = { [weak self] in DispatchQueue.main.async { if self?.link === l { self?.close("The PC ended the connection") } } }
        l.onAddress = { [weak self] a in DispatchQueue.main.async { guard let self, self.pc != nil else { return }; self.pc?.address = a; Kept.pc = self.pc } }
        l.onTrouble = { [weak self] e in DispatchQueue.main.async {
            guard let self, self.link === l else { return }
            switch e {
            case .noInternet: self.trouble = "This iPhone has no internet connection right now."
            case .noAnswer: self.trouble = "The PC doesn't answer. It has to be on and online, with Reach open."
            case .noWay: self.trouble = "The PC answers, but this network lets no direct connection through. Another Wi-Fi or mobile data may work."
            }
        } }
        l.onPicture = { [player] p in player.show(p) }
        l.onCursor = { [player] c in player.cursorMoved(c) }
        l.onShape = { [player] s in player.cursorShape(s) }
        l.want(width: 1920, height: 1080, fps: 60, playing: !rest.resting)
        l.start()
        UIApplication.shared.isIdleTimerDisabled = !rest.resting
        meter = .scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.measure() }
    }
    private func became(_ s: LinkState, _ l: Link) {
        guard link === l, s != .off else { return }
        state = s
        if s == .connected { trouble = nil; player.startOver(); l.stats("connected " + l.way) }
    }
    private func measure() {
        guard let link, state == .connected, !rest.resting, let n = player.take(seconds: 5) else { return }
        numbers = "\(n.perSecond) pictures a second\n\(n.age) ms behind the PC\n\(link.rtt) ms there and back"
        link.stats("\(n.perSecond) pictures a second, \(n.age) ms old when shown (95% \(n.worst) ms), decoded in \(n.decode) ms, lost \(link.counters.lostPercent)%, waiting \(link.counters.queue) ms, there and back \(link.rtt) ms, decoder stopped \(n.failed) times")
    }
    func close(_ why: String? = nil) {
        link?.stop(); link = nil
        player.stop(); meter?.invalidate(); meter = nil
        open = false; state = .off; ended = why; numbers = ""
        UIApplication.shared.isIdleTimerDisabled = false
    }
    func forget() { close(); pc = nil; Kept.pc = nil }

    /// Away, the PC stops sending pictures; back, it starts with a whole one. After a longer break the link finds the PC again by itself.
    private func rested(_ r: Bool) {
        guard let link else { return }
        link.want(width: 1920, height: 1080, fps: 60, playing: !r)
        UIApplication.shared.isIdleTimerDisabled = !r
        if !r { _ = player.take(seconds: 1); link.pictureBroken() }      // iOS may have thrown away what was on the screen
    }

    func pair(_ code: String) {
        guard !pairing, let me = Kept.me() else { return }
        pairing = true; pairProblem = nil
        let name = UIDevice.current.name
        Thread.detachNewThread { [weak self] in
            var end: Away.End?
            let pc = Pairing.run(code: code, me: me, name: name, trouble: { end = $0 }) { true }
            DispatchQueue.main.async {
                guard let self else { return }
                self.pairing = false
                if let pc { Kept.pc = pc; self.pc = pc; self.connect() } else {
                    switch end {
                    case .noInternet: self.pairProblem = "This iPhone has no internet connection right now."
                    case .noWay: self.pairProblem = "The PC answers, but this network lets no direct connection through. Try another Wi-Fi or mobile data."
                    default: self.pairProblem = "No PC answered to this code. It works for 5 minutes and only once: check it, or have the PC show a new one."
                    }
                }
            }
        }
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

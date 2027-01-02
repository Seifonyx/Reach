import SwiftUI
import UIKit

/// One key: what stands on it and what it does.
struct Key: Equatable {
    enum What: Equatable {
        case text(String)
        /// As Windows numbers them.
        case key(Int), chord([Int])
        /// Ctrl, Alt, Shift and Win stay down for the next key.
        case hold(Int)
        case other, globe, paste
    }
    let what: What, name: String
    var icon = "", wide = 1.0, small = false
    static func letters(_ s: String) -> [Key] { s.map { Key(what: .text(String($0)), name: String($0)) } }
}

/// The small laptop's keyboard, and the one for the code. It follows every finger by itself: with buttons of their own, letters get
/// lost when two thumbs type quickly. A letter counts when the finger leaves it, or when the next finger comes.
struct Keys: UIViewRepresentable {
    enum Kind { case pc, code }
    enum Nub { case glide(Double, Double), click }
    let kind: Kind
    var hold: (Int, Bool) -> Void = { _, _ in }
    var nub: (Nub) -> Void = { _ in }
    let press: (Key) -> Void
    init(kind: Kind, hold: @escaping (Int, Bool) -> Void = { _, _ in }, nub: @escaping (Nub) -> Void = { _ in }, press: @escaping (Key) -> Void) { self.kind = kind; self.hold = hold; self.nub = nub; self.press = press }
    func makeUIView(context: Context) -> KeysView { let v = KeysView(kind); updateUIView(v, context: context); return v }
    func updateUIView(_ v: KeysView, context: Context) { v.press = press; v.hold = hold; v.nub = nub; v.alpha = 1; v.isUserInteractionEnabled = context.environment.isEnabled }
    static func dismantleUIView(_ v: KeysView, coordinator: ()) { v.letGo() }
}

final class KeysView: UIView {
    var press: (Key) -> Void = { _ in }, hold: (Int, Bool) -> Void = { _, _ in }, nub: (Keys.Nub) -> Void = { _ in }
    private let kind: Keys.Kind, tap = UIImpactFeedbackGenerator(style: .light), pop = Pop(), dot = Dot()
    private var faces: [[Face]] = [], signs = false, held: Set<Int> = []
    private struct Finger { var face: Face?, at: CGPoint, since: Double, fresh = false, used = false, dot = false, moved = false, next = 0.0, done = false }
    private var fingers: [ObjectIdentifier: Finger] = [:], clock: CADisplayLink?

    private static let delete = Key(what: .key(8), name: "Delete", icon: "delete.left", wide: 1.55)
    private static let code: [[Key]] = [Key.letters("1234567890"), Key.letters("QWERTYUIOP"), Key.letters("ASDFGHJKL"), [Key(what: .paste, name: "Paste", wide: 1.9, small: true)] + Key.letters("ZXCVBNM") + [Key(what: .key(8), name: "Delete", icon: "delete.left", wide: 1.9)]]
    private static func low(_ other: String) -> [Key] {
        [Key(what: .other, name: other, wide: 1.1, small: true), Key(what: .hold(17), name: "Ctrl", wide: 1.1, small: true), Key(what: .hold(91), name: "Win", wide: 1.1, small: true), Key(what: .hold(18), name: "Alt", wide: 1.1, small: true),
         Key(what: .text(" "), name: "Space", wide: 2.6), Key(what: .globe, name: "iPhone keyboard", icon: "globe"), Key(what: .key(37), name: "Left", icon: "arrow.left"), Key(what: .key(39), name: "Right", icon: "arrow.right")]
    }
    private static let letters: [[Key]] = [
        [("Start", [91]), ("Copy", [17, 67]), ("Paste", [17, 86]), ("Undo", [17, 90]), ("Alt Tab", [18, 9]), ("Close", [18, 115])].map { Key(what: .chord($0.1), name: $0.0, small: true) },
        Key.letters("1234567890"), Key.letters("qwertyuiop"), Key.letters("asdfghjkl") + [Key(what: .key(13), name: "Enter", icon: "return", wide: 1.3)],
        [Key(what: .hold(16), name: "Shift", icon: "shift", wide: 1.55)] + Key.letters("zxcvbnm") + [delete], low("?#+")]
    private static let marks: [[Key]] = [
        [("Tab", 9), ("Home", 36), ("End", 35), ("Pg up", 33), ("Pg dn", 34), ("Del", 46)].map { Key(what: .key($0.1), name: $0.0, small: true) },
        Key.letters("!@#$%^&*()"), Key.letters("-_=+[]{}\\|"), Key.letters(";:'\",.<>/?"),
        [Key(what: .hold(16), name: "Shift", icon: "shift", wide: 1.55)] + Key.letters("`~\u{20AC}\u{A3}") + [Key(what: .key(38), name: "Up", icon: "arrow.up"), Key(what: .key(40), name: "Down", icon: "arrow.down"), Key(what: .key(13), name: "Enter", icon: "return"), delete], low("abc")]

    init(_ k: Keys.Kind) {
        kind = k; super.init(frame: .zero)
        isMultipleTouchEnabled = true; clipsToBounds = false; tap.prepare(); build()
        pop.isHidden = true; addSubview(pop)
        if k == .pc { addSubview(dot); dot.activated = { [weak self] in self?.nub(.click) } }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        for f in faces.joined() { f.removeFromSuperview() }
        faces = (kind == .code ? KeysView.code : signs ? KeysView.marks : KeysView.letters).map { $0.map { k in
            let f = Face(k); insertSubview(f, at: 0)
            f.activated = { [weak self, weak f] in if let self, let f { self.down(f); if case .hold = f.key.what {} else { self.fire(f) } } }
            return f
        } }
        light(); setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let gapX = 5.0, gapY = 6.0, top = kind == .pc ? min(34, bounds.height / 7) : 0, n = Double(faces.count)
        let high = kind == .pc ? (bounds.height - top - gapY * (n - 1)) / (n - 1) : (bounds.height - gapY * (n - 1)) / n
        var y = 0.0
        for (i, r) in faces.enumerated() {
            let h = kind == .pc && i == 0 ? top : high, one = (bounds.width - gapX * Double(r.count - 1)) / r.reduce(0) { $0 + $1.key.wide }
            var x = 0.0
            for f in r { let w = one * f.key.wide; f.place(CGRect(x: x, y: y, width: w, height: h)); x += w + gapX }
            y += h + gapY
        }
        // Between G, H and B, where a ThinkPad has it.
        if kind == .pc { let g = faces[3][4].home, h = faces[3][5].home; dot.home = CGPoint(x: (g.maxX + h.minX) / 2, y: g.maxY - 4); dot.bounds.size = CGSize(width: 20, height: 20); dot.center = dot.home }
    }

    // MARK: fingers

    private func face(_ p: CGPoint) -> Face? { faces.joined().min { $0.far(p) < $1.far(p) }.flatMap { $0.far(p) < 26 ? $0 : nil } }
    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { bounds.insetBy(dx: -8, dy: -4).contains(p) }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        for x in t {
            let p = x.location(in: self), now = x.timestamp
            for (k, f) in fingers { if let a = f.face, !f.done, case .text = a.key.what { fingers[k]?.done = true; a.down = false; fire(a) } }        // the next finger is there already
            if kind == .pc, hypot(p.x - dot.home.x, p.y - dot.home.y) < 15 { fingers[ObjectIdentifier(x)] = Finger(face: nil, at: p, since: now, dot: true); run(); continue }
            guard let a = face(p) else { continue }
            var f = Finger(face: a, at: p, since: now); f.fresh = down(a); a.down = true; show(a)
            if case .key = a.key.what { fire(a); f.done = true; f.next = now + 0.42; run() }
            fingers[ObjectIdentifier(x)] = f
        }
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) {
        for x in t {
            let k = ObjectIdentifier(x), p = x.location(in: self)
            guard let f = fingers[k] else { continue }
            if f.dot { if hypot(p.x - f.at.x, p.y - f.at.y) > 3 { fingers[k]?.moved = true }; steer(p, f.at); continue }
            guard !f.done, let a = f.face, case .text = a.key.what, let b = face(p), b !== a, a.home.insetBy(dx: -6, dy: -6).contains(p) == false, case .text = b.key.what else { continue }
            a.down = false; b.down = true; fingers[k]?.face = b; show(b)
        }
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { for x in t { up(x, true) } }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { for x in t { up(x, false) } }
    private func up(_ x: UITouch, _ counts: Bool) {
        guard let f = fingers.removeValue(forKey: ObjectIdentifier(x)) else { return }
        if f.dot { push = .zero; dot.move(.zero); if counts, !f.moved, x.timestamp - f.since < 0.35 { tap.impactOccurred(); nub(.click) }; rest(); return }
        guard let a = f.face else { return }
        a.down = false; if pop.face === a { pop.isHidden = true; pop.face = nil }
        if case .hold(let vk) = a.key.what { if f.used || !f.fresh { release(vk) } } else if counts, !f.done { fire(a) }
        rest()
    }

    // MARK: what the keys do

    /// True when a key that stays down wasn't down yet.
    @discardableResult private func down(_ a: Face) -> Bool {
        tap.impactOccurred(intensity: 0.7); tap.prepare()
        guard case .hold(let vk) = a.key.what, !held.contains(vk) else { return false }
        held.insert(vk); if vk != 16 { hold(vk, true) }; light()
        return true
    }
    private func release(_ vk: Int) { if held.remove(vk) != nil { if vk != 16 { hold(vk, false) }; light() } }
    private static let over = Dictionary(uniqueKeysWithValues: zip("1234567890", "!@#$%^&*()"))
    private func fire(_ a: Face) {
        let shift = held.contains(16), strong = held.contains { $0 != 16 }
        switch a.key.what {
        case .hold: return
        case .other: signs.toggle(); build(); return
        case .text(let s):
            // With Ctrl, Alt or Win it is the key that counts, not the letter.
            if strong, let c = s.uppercased().utf8.first, c == 32 || (48...57).contains(c) || (65...90).contains(c) { with(shift) { press(Key(what: .key(Int(c)), name: s)) } }
            else if shift { press(Key(what: .text(KeysView.over[Character(s)].map(String.init) ?? s.uppercased()), name: s)) } else { press(a.key) }
        case .key: with(shift) { press(a.key) }
        default: press(a.key)
        }
        for k in fingers.keys { if case .hold? = fingers[k]?.face?.key.what { fingers[k]?.used = true } }
        // A finger that is still on Ctrl keeps it.
        let kept = Set(fingers.values.compactMap { f -> Int? in if case .hold(let v)? = f.face?.key.what { return v }; return nil })
        for vk in held.subtracting(kept) { release(vk) }
    }
    private func with(_ shift: Bool, _ act: () -> Void) { if shift { hold(16, true) }; act(); if shift { hold(16, false) } }
    private func light() { for f in faces.joined() { if case .hold(let v) = f.key.what { f.lit = held.contains(v) }; f.upper = kind == .pc && held.contains(16) } }
    func letGo() { for v in held { release(v) }; fingers = [:]; push = .zero; clock?.invalidate(); clock = nil }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { letGo() } }

    private func show(_ a: Face) {
        guard case .text(let s) = a.key.what, s != " " else { pop.isHidden = true; pop.face = nil; return }
        let w = max(a.home.width + 14, 46), h = 54.0
        pop.face = a; pop.say(a.text, CGRect(x: min(max(a.home.midX - w / 2, -4), bounds.width + 4 - w), y: a.home.minY - h - 4, width: w, height: h)); pop.isHidden = false
        bringSubviewToFront(pop)
    }

    // MARK: the red dot, and keys that repeat

    private var push = CGPoint.zero
    private func steer(_ p: CGPoint, _ from: CGPoint) { let a = max(-1, min(1, (p.x - from.x) / 34)), b = max(-1, min(1, (p.y - from.y) / 34)); push = CGPoint(x: a, y: b); dot.move(CGPoint(x: a * 4, y: b * 4)) }
    private final class Weak { weak var v: KeysView?; init(_ v: KeysView) { self.v = v }; @objc func tick(_ l: CADisplayLink) { v?.tick(l) } }
    private func run() { guard clock == nil else { return }; let c = CADisplayLink(target: Weak(self), selector: #selector(Weak.tick)); c.add(to: .main, forMode: .common); clock = c }
    private func rest() { if !fingers.values.contains(where: { $0.dot || $0.next > 0 }) { clock?.invalidate(); clock = nil } }
    private func tick(_ l: CADisplayLink) {
        let dt = min(0.05, l.targetTimestamp - l.timestamp)
        if push != .zero {
            // Slow for a small push, and quick for a big one.
            let far = hypot(push.x, push.y), k = 420 * far * dt
            nub(.glide(push.x * k, push.y * k))
        }
        let now = CACurrentMediaTime()
        for (k, f) in fingers where f.next > 0 && now >= f.next { if let a = f.face, [8, 37, 38, 39, 40, 46].contains(where: { a.key.what == .key($0) }) { press(a.key) }; fingers[k]?.next = now + 0.045 }
    }
}

/// How a key looks. SwiftUI's `CapFace` is the same for everything else.
private final class Face: UIView {
    let key: Key
    private(set) var home = CGRect.zero
    private let foot = CALayer(), top = CAGradientLayer(), shine = CAGradientLayer(), rim = CAShapeLayer(), word = UILabel(), sign = UIImageView()
    var activated: () -> Void = {}
    var down = false { didSet { if was != down { was = down; paint(); transform = down ? CGAffineTransform(translationX: 0, y: 1.5) : .identity } } }
    private var was = false
    var lit = false { didSet { if lit != oldValue { paint() } } }
    var upper = false { didSet { if upper != oldValue { paint() } } }
    private static let over = Dictionary(uniqueKeysWithValues: zip("1234567890", "!@#$%^&*()"))
    var text: String { guard case .text(let s) = key.what, s != " " else { return key.name == "Space" ? "" : key.name }; return upper ? Face.over[Character(s)].map(String.init) ?? s.uppercased() : s }

    init(_ k: Key) {
        key = k; super.init(frame: .zero)
        isUserInteractionEnabled = false; isAccessibilityElement = true; accessibilityTraits = .button; accessibilityLabel = k.name; accessibilityIdentifier = "key \(k.name)"
        foot.cornerRadius = 8; foot.cornerCurve = .continuous; top.cornerRadius = 7; top.cornerCurve = .continuous
        rim.fillColor = nil; rim.lineWidth = 1; rim.strokeColor = UIColor.black.cgColor; shine.mask = rim
        for l in [foot, top, shine] { layer.addSublayer(l) }
        word.textAlignment = .center; word.font = .systemFont(ofSize: k.small ? 13 : 18, weight: k.small ? .medium : .regular); word.adjustsFontSizeToFitWidth = true; word.minimumScaleFactor = 0.7
        sign.contentMode = .center; if !k.icon.isEmpty { sign.image = UIImage(systemName: k.icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)) }
        addSubview(word); addSubview(sign); paint()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityActivate() -> Bool { activated(); return true }

    func far(_ p: CGPoint) -> Double { hypot(max(home.minX - p.x, 0, p.x - home.maxX), max(home.minY - p.y, 0, p.y - home.maxY)) }
    func place(_ r: CGRect) {
        guard r != home else { return }
        home = r; transform = .identity; frame = r
        CATransaction.begin(); CATransaction.setDisableActions(true)
        top.frame = bounds; shine.frame = bounds; foot.frame = bounds.insetBy(dx: -1, dy: -1).offsetBy(dx: 0, dy: 1)
        rim.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6.5).cgPath
        CATransaction.commit()
        word.frame = bounds.insetBy(dx: 2, dy: 0); sign.frame = bounds
    }
    private func paint() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        func c(_ x: Color) -> CGColor { UIColor(x).cgColor }
        foot.backgroundColor = c(Look.foot)
        top.colors = lit ? [c(Look.text), c(Look.text)] : down ? [UIColor(white: 0.095, alpha: 1).cgColor, UIColor(white: 0.095, alpha: 1).cgColor] : [UIColor(red: 0.137, green: 0.141, blue: 0.153, alpha: 1).cgColor, UIColor(red: 0.106, green: 0.11, blue: 0.122, alpha: 1).cgColor]
        shine.colors = [UIColor(white: 1, alpha: down ? 0.02 : 0.11).cgColor, UIColor.clear.cgColor]; shine.endPoint = CGPoint(x: 0.5, y: 0.5)
        CATransaction.commit()
        let ink = UIColor(lit ? Look.ink : Look.text)
        word.text = key.icon.isEmpty ? text : nil; word.textColor = ink; sign.tintColor = ink
        accessibilityTraits = lit ? [.button, .selected] : .button
    }
}
/// The letter under the finger, above it.
private final class Pop: UIView {
    weak var face: Face?
    private let word = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false; backgroundColor = UIColor(red: 0.235, green: 0.247, blue: 0.27, alpha: 1); layer.cornerRadius = 11; layer.cornerCurve = .continuous
        layer.borderWidth = 1; layer.borderColor = UIColor(white: 1, alpha: 0.12).cgColor; layer.shadowOpacity = 0.5; layer.shadowRadius = 8; layer.shadowOffset = CGSize(width: 0, height: 4)
        word.font = .systemFont(ofSize: 28, weight: .regular); word.textAlignment = .center; word.textColor = UIColor(Look.text); addSubview(word)
    }
    required init?(coder: NSCoder) { fatalError() }
    func say(_ s: String, _ r: CGRect) { frame = r; word.frame = bounds; word.text = s; layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 11).cgPath }
}
private final class Dot: UIView {
    var home = CGPoint.zero, activated: () -> Void = {}
    private let ball = CAGradientLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false; isAccessibilityElement = true; accessibilityLabel = "Pointer stick, moves the mouse"; accessibilityIdentifier = "stick"; accessibilityTraits = .button
        ball.type = .radial; ball.colors = [UIColor(red: 0.95, green: 0.38, blue: 0.357, alpha: 1).cgColor, UIColor(red: 0.753, green: 0.184, blue: 0.176, alpha: 1).cgColor, UIColor(red: 0.56, green: 0.122, blue: 0.125, alpha: 1).cgColor]
        ball.locations = [0, 0.65, 1]; ball.startPoint = CGPoint(x: 0.4, y: 0.3); ball.endPoint = CGPoint(x: 1.05, y: 0.95)
        ball.frame = CGRect(x: 0, y: 0, width: 20, height: 20); ball.cornerRadius = 10
        let ring = CALayer(); ring.frame = CGRect(x: -2.5, y: -2.5, width: 25, height: 25); ring.cornerRadius = 12.5; ring.backgroundColor = UIColor(red: 0.078, green: 0.082, blue: 0.09, alpha: 1).cgColor
        layer.addSublayer(ring); layer.addSublayer(ball)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityActivate() -> Bool { activated(); return true }
    func move(_ p: CGPoint) { if p == .zero { UIView.animate(withDuration: 0.14) { self.transform = .identity } } else { transform = CGAffineTransform(translationX: p.x, y: p.y) } }
}

import SwiftUI
import UIKit

/// The PC's picture with its pointer, and everything that reaches the PC from fingers and keys. The trackpad and the keyboard below the
/// picture go through the same controller, so the pointer is always the same one.
final class Pilot: ObservableObject {
    fileprivate(set) weak var desk: DeskController?
    @Published fileprivate(set) var zoomed = false
    /// The pointer was moved once: the hint may go.
    @Published fileprivate(set) var moved = false
    func hold(_ vk: Int, _ down: Bool) { desk?.pressed(vk, down) }
    func press(_ keys: [Int]) { for k in keys { desk?.pressed(k, true) }; for k in keys.reversed() { desk?.pressed(k, false) } }
    func type(_ s: String) { desk?.typed(s) }
    func nub(_ n: Keys.Nub) { desk?.nub(n) }
    func zoom() { desk?.zoomOver(nil) }
    /// Before it goes back to its shelf.
    func whole() { desk?.whole() }
}

struct Desk: UIViewControllerRepresentable {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    let pilot: Pilot, sideways: Bool
    @Binding var keyboard: Bool
    func makeUIViewController(context: Context) -> DeskController {
        let c = DeskController(model, machine, pilot); pilot.desk = c
        c.keyboardClosed = { if keyboard { keyboard = false } }
        return c
    }
    func updateUIViewController(_ c: DeskController, context: Context) { c.update(keyboard: keyboard, sideways: sideways) }
}

final class DeskController: UIViewController {
    private let model: Model, machine: Machine, pilot: Pilot, hands = Hands(), pad = Hands(), surface = Surface(), pointer = UIImageView(), stage = UIView()
    private var view_ = Viewport(), cursor = Pointer()
    private var clock: CADisplayLink?, ids: [ObjectIdentifier: Int] = [:], nextId = 0, keyboardHeight = 0.0
    private let feel = UIImpactFeedbackGenerator(style: .medium)
    private var said: [String] = [], sideways = false, steered = false, ended = (at: Spot(), t: -10.0), flight: (from: Double, to: Double, at: Spot, began: Double)?
    var keyboardClosed: () -> Void = {}

    init(_ m: Model, _ x: Machine, _ p: Pilot) { model = m; machine = x; pilot = p; super.init(nibName: nil, bundle: nil); pad.mode = .trackpad }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        stage.layer.addSublayer(machine.player.layer); stage.isUserInteractionEnabled = false
        pointer.isUserInteractionEnabled = false; pointer.layer.magnificationFilter = .trilinear
        surface.addSubview(stage); surface.addSubview(pointer)
        surface.isMultipleTouchEnabled = true; surface.clipsToBounds = true
        surface.isAccessibilityElement = true; surface.accessibilityIdentifier = "desk"; surface.accessibilityLabel = "\(machine.name)'s screen"
        surface.accessibilityTraits = .allowsDirectInteraction
        surface.touched = { [weak self] k, t, e in self?.touched(k, t, e) }
        surface.typed = { [weak self] in self?.typed($0) }
        surface.pressed = { [weak self] k, d in self?.pressed(k, d) }
        surface.closed = { [weak self] in self?.keyboardClosed() }
        view.addSubview(surface)
        machine.player.onCursor = { [weak self] c in self?.moved(c) }
        machine.player.onShape = { [weak self] in self?.draw() }
        cursor.screen(machine.screen.width, machine.screen.height); cursor.came(machine.player.place, CACurrentMediaTime())
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoves), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        for n in [UIApplication.willResignActiveNotification, Rest.began] { NotificationCenter.default.addObserver(self, selector: #selector(away), name: n, object: nil) }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let c = CADisplayLink(target: Weak(self), selector: #selector(Weak.tick)); c.add(to: .main, forMode: .common); clock = c
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); clock?.invalidate(); clock = nil; away() }
    private final class Weak { weak var c: DeskController?; init(_ c: DeskController) { self.c = c }; @objc func tick() { c?.tick() } }

    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    func update(keyboard: Bool, sideways s: Bool) {
        // Upright the picture is for pointing, and the trackpad is under it.
        sideways = s; hands.mode = s && model.trackpad ? .trackpad : .touch
        for h in [hands, pad] { h.speedUp = model.pointerSpeed; h.wheelUp = model.wheelSpeed * (model.wheelTurned ? -1 : 1) }
        view_.picture(Double(machine.screen.width), Double(machine.screen.height)); cursor.screen(machine.screen.width, machine.screen.height)
        if keyboard != surface.isFirstResponder { if keyboard { surface.becomeFirstResponder() } else { surface.resignFirstResponder() } }
        draw()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        surface.frame = view.bounds
        fitIn()
    }
    private func fitIn() {
        // The picture stays clear of the camera and of the keyboard.
        let s = view.safeAreaInsets, b = view.bounds, sides = sideways ? max(s.left, s.right) : 0, top = 0.0
        inset = CGPoint(x: sides, y: top)
        view_.resize(b.width - sides * 2, b.height - top - max(keyboardHeight, 0))
        draw()
    }
    private var inset = CGPoint.zero
    @objc private func keyboardMoves(_ n: Notification) {
        guard let f = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        keyboardHeight = max(0, view.bounds.height - view.convert(f, from: nil).minY)
        UIView.animate(withDuration: 0.25) { self.fitIn() }
    }

    private func draw() {
        let s = view_.size
        CATransaction.begin(); CATransaction.setDisableActions(true)
        stage.frame = CGRect(x: inset.x + view_.x, y: inset.y + view_.y, width: s.width, height: s.height)
        if machine.player.layer.superlayer === stage.layer { machine.player.layer.frame = stage.bounds }       // the first page may have it already
        if cursor.on, let (i, hot) = machine.player.shapes[cursor.shape] {
            // As big as on the PC, but never too small to see.
            let k = max(view_.scale, 0.45), p = view_.onScreen(pointX: cursor.x, pointY: cursor.y)
            if pointer.image?.cgImage !== i { pointer.image = UIImage(cgImage: i) }
            pointer.isHidden = false
            pointer.frame = CGRect(x: inset.x + p.x - hot.x * k, y: inset.y + p.y - hot.y * k, width: Double(i.width) * k, height: Double(i.height) * k)
        } else { pointer.isHidden = true }
        CATransaction.commit()
        if model.demo { surface.accessibilityValue = "zoom \(String(format: "%.1f", view_.zoom)), at \(pointer.isHidden ? "nowhere" : "\(Int(cursor.x)) \(Int(cursor.y))"), shown \(machine.player.total), did \(said.joined(separator: " "))" }
    }
    private func moved(_ c: CursorPlace) { let was = cursor; cursor.came(c, CACurrentMediaTime()); if cursor != was { follow(was) } }
    private func follow(_ was: Pointer) {
        if steered, view_.zoom > 1, was.x != cursor.x || was.y != cursor.y { view_.follow(pointX: cursor.x, pointY: cursor.y) }
        draw()
    }

    // MARK: fingers

    private func touched(_ kind: Surface.Touch, _ touches: Set<UITouch>, _ event: UIEvent?) {
        model.rest.touched()
        if kind == .down, hands.mode == .touch { steered = false }
        for t in touches {
            let key = ObjectIdentifier(t), q = t.location(in: surface), p = Spot(x: q.x - inset.x, y: q.y - inset.y)
            switch kind {
            case .down: nextId += 1; ids[key] = nextId; perform(hands.down(nextId, p, t.timestamp))
            case .move: if let i = ids[key] { perform(hands.move(i, p, t.timestamp)) }
            case .up: if let i = ids.removeValue(forKey: key) { perform(hands.up(i, p, t.timestamp)) }
            case .lost: ids = [:]; perform(hands.cancel()); return
            }
        }
    }
    /// The same for the trackpad, whose fingers have places of their own.
    func padTouched(_ kind: Surface.Touch, _ touches: Set<UITouch>, in v: UIView) {
        model.rest.touched()
        for t in touches {
            let key = ObjectIdentifier(t), q = t.location(in: v), p = Spot(x: q.x, y: q.y)
            switch kind {
            case .down: nextId += 1; ids[key] = nextId; corner = q.x > v.bounds.width * 0.68 && q.y > v.bounds.height * 0.76; perform(pad.down(nextId, p, t.timestamp), pad: true)
            case .move: if let i = ids[key] { perform(pad.move(i, p, t.timestamp), pad: true) }
            case .up: if let i = ids.removeValue(forKey: key) { perform(pad.up(i, p, t.timestamp), pad: true) }
            case .lost: ids = [:]; perform(pad.cancel(), pad: true); return
            }
        }
    }
    private var corner = false
    func nub(_ n: Keys.Nub) { model.rest.touched(); corner = false; switch n { case .glide(let x, let y): perform([.glide(x, y)], pad: true); case .click: perform([.click(button: 0, at: nil)], pad: true) } }

    /// In and out again, at a place on the phone's screen or at the pointer.
    func zoomOver(_ at: Spot?) { fly(to: view_.zoom > 1.05 ? 1 : 2.4, at ?? view_.onScreen(pointX: cursor.x, pointY: cursor.y)) }
    func whole() { ids = [:]; perform(hands.cancel()); perform(pad.cancel(), pad: true); surface.letGo(); if view_.zoom > 1 { fly(to: 1, Spot()) } }
    private func fly(to z: Double, _ at: Spot) { flight = (view_.zoom, z, at, CACurrentMediaTime()); pilot.zoomed = z > 1 }

    private func tick() {
        let t = CACurrentMediaTime(), was = cursor
        perform(hands.tick(t)); perform(pad.tick(t), pad: true)
        if let f = flight {
            let k = min(1, (t - f.began) / 0.24), e = 1 - pow(1 - k, 3)
            view_.zoom(f.from * pow(f.to / f.from, e) / view_.zoom, at: f.at); if k >= 1 { flight = nil }; draw()
        }
        if model.demo { draw() } else if cursor.settle(t) { follow(was) }        // in the demo nobody answers
    }
    @objc private func away() { ids = [:]; perform(hands.cancel()); perform(pad.cancel(), pad: true); surface.letGo() }

    private func perform(_ acts: [Act], pad: Bool = false) {
        let l = machine.link, t = CACurrentMediaTime()
        // The pointer is there at once, and not only when the PC has answered.
        func went(_ p: (x: Int, y: Int)?, _ n: UInt32?) { if let p, let n { cursor.place(p.x, p.y, n, t); draw() } }
        func place(_ s: Spot?) -> (x: Int, y: Int)? { s.map { view_.onPicture($0) } }
        for a in acts {
            if model.demo, a != .held { let n = String("\(a)".prefix { $0 != "(" }); if said.last != n { said.append(n) }; if said.count > 6 { said.removeFirst() } }
            switch a {
            case .click(0, nil) where pad && corner: corner = false; machine.link?.button(1, down: true); machine.link?.button(1, down: false)
            case .click(0, let at?) where !sideways && at == ended.at && t - ended.t < 0.8: ended.t = -10; zoomOver(at)      // the second tap on the picture
            case .click(let b, let at): if b == 0, let at { ended = (at, t) }; let p = place(at); l?.button(b, down: true, at: p); went(p, l?.button(b, down: false, at: p))
            case .down(let at): let p = place(at); went(p, l?.button(0, down: true, at: p))
            case .up(let at): let p = place(at); went(p, l?.button(0, down: false, at: p))
            case .drag(let to): let p = view_.onPicture(to); went(p, l?.point(p.x, p.y))
            case .glide(let x, let y):
                let k = 0.6 / max(view_.scale, 0.3), was = cursor; steered = true; if !pilot.moved { pilot.moved = true }
                if let n = l?.glide(x * k, y * k) ?? (model.demo ? 1 : nil) { cursor.glide(x * k, y * k, n, t); follow(was) }
            case .wheel(let x, let y): l?.wheel(x, y)
            case .pan(let x, let y): if !pad { view_.pan(x, y); draw() }
            case .zoom(let k, let at): flight = nil; view_.zoom(k, at: pad ? view_.onScreen(pointX: cursor.x, pointY: cursor.y) : at); if pilot.zoomed != (view_.zoom > 1.05) { pilot.zoomed.toggle() }; draw()
            case .held: feel.impactOccurred()
            }
        }
    }

    // MARK: keys

    func typed(_ s: String) { machine.link?.text(s); if model.demo { said.append("typed"); draw() } }
    func pressed(_ vk: Int, _ down: Bool) { machine.link?.key(vk, down: down); if model.demo, down { said.append("key\(vk)"); draw() } }
}

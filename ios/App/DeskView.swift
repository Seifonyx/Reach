import SwiftUI
import UIKit

/// The PC's screen with what lies over it.
struct DeskView: View {
    @ObservedObject var model: Model
    @State private var keyboard = false
    @State private var numbers = false
    @State private var bar = true
    @State private var panel = false
    @State private var windows = false
    var body: some View {
        GeometryReader { g in
            ZStack {
                Desk(model: model, keyboard: $keyboard).ignoresSafeArea()
                if model.state != .connected { waiting } else if model.screen.locked { locked }
                if panel { Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { close() }.accessibilityHidden(true) }
                VStack(alignment: .trailing, spacing: 10) {
                    Spacer(minLength: 0)
                    if panel { ScrollView { tools }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: 380).frame(maxHeight: min(448, g.size.height - 74)).fixedSize(horizontal: false, vertical: g.size.height > 540)
                        .background(Look.raised, in: RoundedRectangle(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).stroke(Look.line)).transition(.scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity)) }
                    controls
                }
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 10).padding(.bottom, keyboard ? 62 : 10)
                if numbers, !model.numbers.isEmpty {
                    VStack { HStack { Text(model.numbers).font(.caption.monospacedDigit()).padding(10).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10)); Spacer() }; Spacer() }
                        .padding(10).allowsHitTesting(false)
                }
            }
        }
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .sheet(isPresented: $windows) { NavigationStack { WindowsView(model: model) { windows = false }.toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { windows = false } } } }.tint(Look.accent).preferredColorScheme(.dark) }
    }
    private func close() { withAnimation(.snappy(duration: 0.2)) { panel = false } }

    private var waiting: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large).tint(.white)
            Text(model.state == .interrupted ? "Connection lost. Trying again" : "Looking for \(model.pc?.name ?? "your PC")").font(.headline)
            if let t = model.trouble { Text(t).font(.subheadline).foregroundStyle(Look.quiet).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 340) }
            Button("Back") { model.closeScreen() }.buttonStyle(.bordered).tint(.white).padding(.top, 4).accessibilityIdentifier("stop")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.72)).ignoresSafeArea()
    }
    private var locked: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.fill").font(.title)
            Text("The PC is at its sign-in screen").font(.headline)
            Text("Windows shows that one only on the PC itself. To see it here, open Reach on the PC once and choose Set up.").font(.subheadline).foregroundStyle(Look.quiet).multilineTextAlignment(.center)
        }
        .padding(24).frame(maxWidth: 360).background(Look.raised, in: RoundedRectangle(cornerRadius: 20)).padding(20)
    }

    private var controls: some View {
        HStack(spacing: 2) {
            if bar {
                tool("house.fill", "Back to Reach", on: false) { keyboard = false; model.closeScreen() }
                tool(model.trackpad ? "rectangle.and.hand.point.up.left.filled" : "hand.tap.fill", model.trackpad ? "Use touch" : "Use trackpad", on: false) { model.trackpad.toggle(); model.say(model.trackpad ? "Trackpad: slide to move the pointer" : "Touch: tap where you want to click") }
                tool("keyboard", "Keyboard", on: keyboard) { keyboard.toggle(); if keyboard { close() } }
                tool("ellipsis", "Tools", on: panel) { keyboard = false; withAnimation(.snappy(duration: 0.2)) { panel.toggle() } }
            }
            tool(bar ? "chevron.right" : "slider.horizontal.3", bar ? "Hide controls" : "Show controls", on: false) { close(); withAnimation(.snappy(duration: 0.2)) { bar.toggle() } }
        }
        .padding(4).background(Look.raised.opacity(0.94), in: Capsule()).overlay(Capsule().stroke(Look.line))
    }
    private func tool(_ icon: String, _ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                .foregroundStyle(on ? Color.black : .white).background(on ? Look.accent : .clear, in: Circle())
        }.accessibilityLabel(name).accessibilityIdentifier(name)
    }

    /// Keys pressed together, as Windows numbers them: 17 Ctrl, 16 Shift, 18 Alt, 91 Win.
    private static let shortcuts: [(String, String, [Int])] = [("Copy", "doc.on.doc", [17, 67]), ("Paste", "clipboard", [17, 86]), ("Undo", "arrow.uturn.backward", [17, 90]), ("Select all", "selection.pin.in.out", [17, 65]),
        ("Start", "square.grid.2x2.fill", [91]), ("Desktop", "menubar.dock.rectangle", [91, 68]), ("Close window", "xmark.square", [18, 115]), ("Tasks", "gauge.with.needle", [17, 16, 27])]
    private var tools: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Self.shortcuts, id: \.0) { s in
                    Button { model.press(s.2); if s.2.contains(91) || s.2.contains(115) { close() } } label: {
                        VStack(spacing: 6) { Image(systemName: s.1).font(.system(size: 17)).frame(height: 20); Text(s.0).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75) }
                            .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 58).background(Look.key, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(Press()).accessibilityIdentifier("do \(s.0)")
                }
            }
            VStack(spacing: 0) {
                line("macwindow.on.rectangle", "Switch window") { close(); model.loadWindows(); windows = true }
                Divider().overlay(Look.line)
                line("iphone.and.arrow.forward", "Paste from this iPhone") { close(); model.sendClip(andPaste: true) }
            }
            Picker("Quality", selection: $model.quality) { Text("Automatic").tag(0); Text("Sharp").tag(1); Text("Data saver").tag(2) }.pickerStyle(.segmented)
            Toggle("Play the PC's sound", isOn: $model.sound).tint(Look.accent)
            Toggle("Show speed", isOn: $numbers).tint(Look.accent)
        }.font(.subheadline).padding(16)
    }
    private func line(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { HStack(spacing: 12) { Image(systemName: icon).foregroundStyle(Look.accent).frame(width: 24); Text(name); Spacer() }.foregroundStyle(.white).frame(height: 44).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityIdentifier(name)
    }
}

struct Desk: UIViewControllerRepresentable {
    @ObservedObject var model: Model
    @Binding var keyboard: Bool
    func makeUIViewController(context: Context) -> DeskController {
        let c = DeskController(model)
        c.keyboardClosed = { if keyboard { keyboard = false } }
        return c
    }
    func updateUIViewController(_ c: DeskController, context: Context) { c.update(keyboard: keyboard) }
}

final class DeskController: UIViewController {
    private let model: Model, hands = Hands(), surface = Surface(), pointer = UIImageView(), stage = UIView()
    private var view_ = Viewport(), cursor = CursorPlace(), shapes: [Int: (CGImage, CGPoint)] = [:], order: [Int] = []
    private var clock: CADisplayLink?, ids: [ObjectIdentifier: Int] = [:], nextId = 0, keyboardHeight = 0.0
    private let feel = UIImpactFeedbackGenerator(style: .medium)
    private var said: [String] = []
    var keyboardClosed: () -> Void = {}

    init(_ m: Model) { model = m; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        stage.layer.addSublayer(model.player.layer); stage.isUserInteractionEnabled = false
        pointer.isUserInteractionEnabled = false; pointer.layer.magnificationFilter = .trilinear
        surface.addSubview(stage); surface.addSubview(pointer)
        surface.isMultipleTouchEnabled = true; surface.clipsToBounds = true
        surface.isAccessibilityElement = true; surface.accessibilityIdentifier = "desk"; surface.accessibilityLabel = "The PC's screen"
        surface.accessibilityTraits = .allowsDirectInteraction
        surface.touched = { [weak self] k, t, e in self?.touched(k, t, e) }
        surface.typed = { [weak self] in self?.typed($0) }
        surface.pressed = { [weak self] k, d in self?.pressed(k, d) }
        surface.closed = { [weak self] in self?.keyboardClosed() }
        view.addSubview(surface)
        model.player.onCursor = { [weak self] c in self?.moved(c) }
        model.player.onShape = { [weak self] id, i, hot in
            guard let self else { return }
            shapes[id] = (i, hot); order.append(id)
            if order.count > 24 { shapes[order.removeFirst()] = nil }
            draw()
        }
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

    func update(keyboard: Bool) {
        hands.mode = model.trackpad ? .trackpad : .touch
        hands.speedUp = model.pointerSpeed; hands.wheelUp = model.wheelSpeed * (model.wheelTurned ? -1 : 1)
        view_.picture(Double(model.screen.width), Double(model.screen.height))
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
        let s = view.safeAreaInsets, b = view.bounds, sides = b.width > b.height ? max(s.left, s.right) : 0, top = b.width > b.height ? 0 : s.top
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
        model.player.layer.frame = stage.bounds
        if cursor.on, let (i, hot) = shapes[cursor.shape] {
            // As big as on the PC, but never too small to see.
            let k = max(view_.scale, 0.45), p = view_.onScreen(pointX: Double(cursor.x), pointY: Double(cursor.y))
            if pointer.image?.cgImage !== i { pointer.image = UIImage(cgImage: i) }
            pointer.isHidden = false
            pointer.frame = CGRect(x: inset.x + p.x - hot.x * k, y: inset.y + p.y - hot.y * k, width: Double(i.width) * k, height: Double(i.height) * k)
        } else { pointer.isHidden = true }
        CATransaction.commit()
        if model.demo { surface.accessibilityValue = "zoom \(String(format: "%.1f", view_.zoom)), shown \(model.player.total), did \(said.joined(separator: " "))" }
    }
    private func moved(_ c: CursorPlace) {
        let was = cursor
        cursor = c
        if hands.mode == .trackpad, view_.zoom > 1, was.x != c.x || was.y != c.y { view_.follow(pointX: Double(c.x), pointY: Double(c.y)) }
        draw()
    }

    // MARK: fingers

    private func touched(_ kind: Surface.Touch, _ touches: Set<UITouch>, _ event: UIEvent?) {
        model.rest.touched()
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
    private func tick() { perform(hands.tick(CACurrentMediaTime())); if model.demo { draw() } }
    @objc private func away() { ids = [:]; perform(hands.cancel()); surface.letGo() }

    private func perform(_ acts: [Act]) {
        let l = model.link
        func place(_ s: Spot?) -> (x: Int, y: Int)? { s.map { view_.onPicture($0) } }
        for a in acts {
            if model.demo, a != .held { let n = String("\(a)".prefix { $0 != "(" }); if said.last != n { said.append(n) }; if said.count > 6 { said.removeFirst() } }
            switch a {
            case .click(let b, let at): let p = place(at); l?.button(b, down: true, at: p); l?.button(b, down: false, at: p)
            case .down(let at): l?.button(0, down: true, at: place(at))
            case .up(let at): l?.button(0, down: false, at: place(at))
            case .drag(let to): let p = view_.onPicture(to); l?.point(p.x, p.y)
            case .glide(let x, let y): l?.glide(x / max(view_.scale, 0.3) * 0.6, y / max(view_.scale, 0.3) * 0.6)
            case .wheel(let x, let y): l?.wheel(x, y)
            case .pan(let x, let y): view_.pan(x, y); draw()
            case .zoom(let k, let at): view_.zoom(k, at: at); draw()
            case .held: feel.impactOccurred()
            }
        }
    }

    // MARK: keys

    private func typed(_ s: String) { model.link?.text(s); if model.demo { said.append("typed"); draw() } }
    private func pressed(_ vk: Int, _ down: Bool) { model.link?.key(vk, down: down); if model.demo, down { said.append("key\(vk)"); draw() } }
}

import SwiftUI

// What Reach is made of: PCs on shelves, and the one in use as a small laptop. The PC's own picture carries the colour. Everything
// around it is graphite metal with dark keys, lit from above. White means "on" or "here". Every colour and measure is in this file.

enum Look {
    private static func grey(_ hex: UInt32) -> Color { Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    /// The wall behind the shelves.
    static let wallTop = grey(0x26282c), wallLow = grey(0x1d1e21)
    static let back = wallLow
    /// Under something: a groove, a small display.
    static let well = grey(0x0b0c0d)
    static let raised = grey(0x2b2d31)
    static let key = grey(0x3c3f45)
    static let line = Color.white.opacity(0.08)
    static let text = grey(0xeceef0)
    static let quiet = grey(0xabaeb4)
    static let accent = text
    static let ink = grey(0x17181a)
    static let good = grey(0x6ad58a)
    static let bad = grey(0xff8a80)

    static let wall = LinearGradient(colors: [wallTop, wallLow], startPoint: .top, endPoint: .init(x: 0.5, y: 0.7))
    /// Bent metal: a bright edge where the light falls on it.
    static let deck = LinearGradient(stops: [.init(color: grey(0x484b51), location: 0), .init(color: grey(0x3a3c41), location: 0.02), .init(color: grey(0x35373c), location: 0.6), .init(color: grey(0x2f3135), location: 1)], startPoint: .top, endPoint: .bottom)
    static let shelf = LinearGradient(stops: [.init(color: grey(0x4b4e54), location: 0), .init(color: grey(0x3e4046), location: 0.12), .init(color: grey(0x34363b), location: 1)], startPoint: .top, endPoint: .bottom)
    static let edge = grey(0x8a8d94)
    static let cap = LinearGradient(colors: [grey(0x232427), grey(0x1b1c1f)], startPoint: .top, endPoint: .bottom)
    static let capDown = LinearGradient(colors: [grey(0x17181a), grey(0x17181a)], startPoint: .top, endPoint: .bottom)
    static let lit = LinearGradient(colors: [grey(0xf1f2f4), grey(0xdfe1e4)], startPoint: .top, endPoint: .bottom)
    static let pad = LinearGradient(colors: [grey(0x383a3f), grey(0x3d4045)], startPoint: .top, endPoint: .bottom)
    static let foot = grey(0x0d0e0f)

    static func name(_ size: Double) -> Font { .system(size: size, weight: .semibold) }
    static func plain(_ size: Double) -> Font { .system(size: size, weight: .medium) }
    private static let slow = ProcessInfo.processInfo.arguments.contains("-slow")       // to look at the movement
    /// Everything settles the same way.
    static let ease = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.26)
    static let open = Animation.timingCurve(0.22, 0.8, 0.2, 1, duration: slow ? 6 : 0.42)
    static let shut = Animation.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.36)
}

/// A key: a dark face on a darker foot. Pressed it goes down, and the finger feels it.
struct CapFace: View {
    var down = false, lit = false, radius = 8.0
    var body: some View {
        let r = RoundedRectangle(cornerRadius: radius, style: .continuous)
        r.fill(lit ? Look.lit : down ? Look.capDown : Look.cap)
            .overlay(alignment: .top) { r.strokeBorder(LinearGradient(colors: [.white.opacity(lit ? 0.5 : down ? 0.02 : 0.11), .clear], startPoint: .top, endPoint: .center), lineWidth: 1) }
            .background { RoundedRectangle(cornerRadius: radius + 1, style: .continuous).fill(Look.foot).padding(-1).offset(y: down ? 0 : 1.5) }
    }
}
struct Cap: ButtonStyle {
    var lit = false, radius = 8.0
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        let down = c.isPressed
        c.label.foregroundStyle(lit ? Look.ink : Look.text.opacity(on ? 1 : 0.35))
            .background(CapFace(down: down, lit: lit, radius: radius)).contentShape(Rectangle())
            .offset(y: down ? 1.5 : 0).animation(.easeOut(duration: 0.07), value: down).animation(Look.ease, value: lit)
            .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.5), trigger: down) { was, now in !was && now }
    }
}
/// The one thing to do here: a lit key.
struct Main: ButtonStyle {
    var wide = true
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Look.name(16)).foregroundStyle(Look.ink).lineLimit(1)
            .frame(maxWidth: wide ? .infinity : nil).frame(height: wide ? 50 : 40).padding(.horizontal, wide ? 0 : 18)
            .background(CapFace(down: c.isPressed, lit: true, radius: 9)).opacity(on ? 1 : 0.35).contentShape(Rectangle())
            .offset(y: c.isPressed ? 1.5 : 0).animation(.easeOut(duration: 0.07), value: c.isPressed)
            .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.5), trigger: c.isPressed) { was, now in !was && now }
    }
}
struct Press: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.5 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed) } }
/// Something that stands there: it gives way a little.
struct Nudge: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.98 : 1, anchor: .bottom).animation(Look.ease, value: c.isPressed) } }

/// What stands on a key: a sign and its name.
struct Legend: View {
    let icon: String, name: String
    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(Look.plain(16)).frame(height: 19)
            Text(name).font(Look.plain(13)).lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 60)
    }
}

/// The names at the lower edge, with a light over the one that is shown.
struct Tabs<T: Hashable>: View {
    let all: [(T, String)]
    let now: T?
    let pick: (T) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.0) { t in
                let on = t.0 == now
                Button { pick(t.0) } label: {
                    VStack(spacing: 8) {
                        Capsule().fill(on ? Look.text : Look.ink).frame(width: 14, height: 3)
                        Text(t.1).font(Look.plain(15)).foregroundStyle(on ? Look.text : Look.quiet).lineLimit(1).minimumScaleFactor(0.8)
                    }.frame(maxWidth: .infinity).frame(height: 50).contentShape(Rectangle())
                }.buttonStyle(Press()).accessibilityLabel(t.1).accessibilityIdentifier("tab \(t.1)").accessibilityAddTraits(on ? .isSelected : [])
            }
        }.animation(Look.ease, value: now).sensoryFeedback(.selection, trigger: now)
    }
}

/// The PC's picture, small. There is only one picture: who has it says so.
struct Glass: UIViewRepresentable {
    let player: Player
    /// Not while the same PC is open: then its big screen has the picture.
    var mine = true
    final class Pane: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin(); CATransaction.setDisableActions(true); for l in layer.sublayers ?? [] { l.frame = bounds }; CATransaction.commit()
        }
    }
    func makeUIView(context: Context) -> Pane { let v = Pane(); v.isUserInteractionEnabled = false; v.clipsToBounds = true; return v }
    func updateUIView(_ v: Pane, context: Context) {
        guard mine, player.layer.superlayer !== v.layer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true); v.layer.addSublayer(player.layer); player.layer.frame = v.bounds; CATransaction.commit()
    }
}

/// Changes a value by sliding: a grip in a groove.
struct Slide: View {
    @Binding var value: Double
    let range: ClosedRange<Double>, name: String
    private let grip = 20.0
    private var part: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
    var body: some View {
        GeometryReader { g in
            let room = g.size.width - grip
            ZStack(alignment: .leading) {
                Capsule().fill(Look.well).frame(height: 6)
                Capsule().fill(Look.text).frame(width: grip / 2 + room * part, height: 6)
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LinearGradient(colors: [Color(white: 0.47), Color(white: 0.32)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .clear], startPoint: .top, endPoint: .center)))
                    .shadow(color: .black.opacity(0.6), radius: 1.5, y: 1).frame(width: grip, height: 26).offset(x: room * part)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value = range.lowerBound + max(0, min(1, ($0.location.x - grip / 2) / room)) * (range.upperBound - range.lowerBound) })
        }
        .frame(height: 44)
        .accessibilityElement().accessibilityLabel(name).accessibilityValue("\(Int((part * 100).rounded()))%").accessibilityIdentifier(name)
        .accessibilityAdjustableAction { value = max(range.lowerBound, min(range.upperBound, value + (range.upperBound - range.lowerBound) * ($0 == .increment ? 0.1 : -0.1))) }
    }
}
/// On or off: a grip that stands left or right.
struct Flip: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(spacing: 14) {
                c.label; Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(c.isOn ? Look.text : Look.well).frame(width: 56, height: 32)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(LinearGradient(colors: c.isOn ? [Color(white: 0.24), Color(white: 0.16)] : [Color(white: 0.42), Color(white: 0.32)], startPoint: .top, endPoint: .bottom))
                            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.2), .clear], startPoint: .top, endPoint: .center)))
                            .shadow(color: .black.opacity(0.5), radius: 1, y: 1).frame(width: 27, height: 26).offset(x: c.isOn ? 26 : 3)
                    }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).animation(Look.ease, value: c.isOn).sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.5), trigger: c.isOn)
            .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// A line of a list: what it is, maybe a word about it, and what stands at its end.
struct Row<End: View>: View {
    let icon: String?, name: String, note: String, colour: Color, end: End
    init(icon: String? = nil, name: String, note: String = "", colour: Color = Look.text, @ViewBuilder end: () -> End) { self.icon = icon; self.name = name; self.note = note; self.colour = colour; self.end = end() }
    var body: some View {
        HStack(spacing: 14) {
            if let icon { Image(systemName: icon).font(Look.plain(17)).foregroundStyle(colour == Look.text ? Look.quiet : colour).frame(width: 24) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 17)).foregroundStyle(colour).lineLimit(1).truncationMode(.middle)
                if !note.isEmpty { Text(note).font(.system(size: 14)).foregroundStyle(Look.quiet).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0); end
        }.frame(minHeight: 42).contentShape(Rectangle())
    }
}
extension Row where End == EmptyView { init(icon: String? = nil, name: String, note: String = "", colour: Color = Look.text) { self.init(icon: icon, name: name, note: note, colour: colour) { EmptyView() } } }
extension View {
    /// Room and a hairline under it, as every line of a list has.
    func lined(_ last: Bool = false) -> some View { padding(.vertical, 6).overlay(alignment: .bottom) { if !last { Rectangle().fill(Look.line).frame(height: 1) } }.padding(.horizontal, 20) }
    /// A sheet of the same metal as the deck, as high as what is on it.
    func plate(_ title: String) -> some View { modifier(Plate(title: title)) }
}
struct Plate: ViewModifier {
    let title: String
    @State private var height = 320.0
    func body(content: Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(Look.name(21)).foregroundStyle(Look.text).accessibilityAddTraits(.isHeader).padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 10)
                content
            }.padding(.bottom, 12).onGeometryChange(for: Double.self, of: { Double($0.size.height) }) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize).presentationDetents([.height(height)]).presentationDragIndicator(.visible).presentationCornerRadius(26)
        .presentationBackground { Look.deck.ignoresSafeArea() }.preferredColorScheme(.dark)
    }
}
struct Nothing: View {
    let icon: String, text: String
    var body: some View { VStack(spacing: 14) { Image(systemName: icon).font(.system(size: 26)); Text(text).font(.system(size: 16)).multilineTextAlignment(.center) }.foregroundStyle(Look.quiet).padding(40).frame(maxWidth: .infinity) }
}

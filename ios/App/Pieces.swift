import SwiftUI

// What Reach is made of: a desk at night. The monitor carries the colour, everything around it is graphite, and what can be
// pressed is a key with a legend. One accent, the amber of a lit key: it says "on" or "here", never "look at me".

enum Look {
    static let back = Color(red: 0.063, green: 0.066, blue: 0.074)
    /// Under something: a groove, a field.
    static let well = Color(red: 0.035, green: 0.037, blue: 0.043)
    static let raised = Color(red: 0.098, green: 0.103, blue: 0.114)
    static let key = Color(red: 0.157, green: 0.165, blue: 0.182)
    static let line = Color.white.opacity(0.08)
    static let text = Color(red: 0.93, green: 0.932, blue: 0.938)
    static let quiet = Color(red: 0.635, green: 0.646, blue: 0.672)
    static let accent = Color(red: 0.95, green: 0.665, blue: 0.24)
    static let good = Color(red: 0.36, green: 0.74, blue: 0.53)
    static let bad = Color(red: 0.93, green: 0.45, blue: 0.40)

    /// Names and headings: wide, like the lettering on a device.
    static func name(_ size: Double) -> Font { .system(size: size, weight: .medium).width(.expanded) }
    /// Key legends and figures.
    static func legend(_ size: Double) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
    static let ease = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.22)
}

/// A key: a face on a darker foot. Pressed it goes down, and the finger feels it.
struct Cap: ButtonStyle {
    var lit = false, radius = 11.0
    func makeBody(configuration c: Configuration) -> some View {
        let down = c.isPressed
        c.label
            .foregroundStyle(lit ? Look.back : Look.text)
            .background(lit ? Look.accent : Look.key, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom)))
            .offset(y: down ? 2 : 0).padding(.bottom, 3)
            .background(Look.well, in: RoundedRectangle(cornerRadius: radius + 1))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.08), value: down)
            .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.55), trigger: down) { was, now in !was && now }
    }
}
/// The one thing to do here.
struct Main: ButtonStyle {
    var wide = true
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 16, weight: .semibold)).foregroundStyle(Look.back).lineLimit(1)
            .frame(maxWidth: wide ? .infinity : nil).frame(height: wide ? 50 : 38).padding(.horizontal, wide ? 0 : 16)
            .background(Look.text.opacity(on ? 1 : 0.35), in: RoundedRectangle(cornerRadius: wide ? 12 : 9))
            .contentShape(Rectangle()).scaleEffect(c.isPressed ? 0.98 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}
struct Press: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.55 : 1) } }

/// What stands on a key: a sign and its name.
struct Legend: View {
    let icon: String, name: String
    var height = 60.0
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(height: 20)
            Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: height)
    }
}

/// A part of a page, with its name and where the rest of it is.
struct Part<More: View, Content: View>: View {
    let title: String
    @ViewBuilder var more: More
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(title).font(Look.name(15)).foregroundStyle(Look.text).accessibilityAddTraits(.isHeader); Spacer(); more.font(.system(size: 15)).foregroundStyle(Look.quiet) }.frame(minHeight: 28)
            content
        }
    }
}

/// The volume: a slide in a groove. It follows the finger, and so does the PC.
struct Fader: View {
    let value: Int, muted: Bool, set: (Int) -> Void
    @State private var held: Double?
    @State private var from = 0.0
    @State private var said = Date.distantPast
    private var shown: Double { held ?? Double(value) }
    var body: some View {
        GeometryReader { g in
            let room = g.size.width - 8, w = max(44, room * shown / 100)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 12).fill(Look.well)
                RoundedRectangle(cornerRadius: 8).fill(Look.key).frame(width: w).overlay(alignment: .trailing) { Capsule().fill(muted ? Look.quiet : Look.accent).frame(width: 3, height: 22).padding(.trailing, 7) }.padding(4)
                HStack {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 15, weight: .medium)).foregroundStyle(muted ? Look.quiet : Look.text).frame(width: 24)
                    Spacer()
                    Text(muted ? "Muted" : "\(Int(shown.rounded()))").font(Look.legend(13)).foregroundStyle(Look.quiet)
                }.padding(.leading, 12).padding(.trailing, 16)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { d in
                    if held == nil { from = Double(value) }
                    let v = max(0, min(100, from + d.translation.width / room * 100)); held = v
                    if Date().timeIntervalSince(said) > 0.1, Int(v.rounded()) != value { said = Date(); set(Int(v.rounded())) }
                }
                .onEnded { _ in if let v = held { set(Int(v.rounded())) }; held = nil })
        }
        .frame(height: 52)
        .accessibilityElement().accessibilityLabel("The PC's volume").accessibilityValue(muted ? "Muted" : "\(value)%").accessibilityIdentifier("volume")
        .accessibilityAdjustableAction { set(max(0, min(100, value + ($0 == .increment ? 5 : -5)))) }
    }
}

/// The PC's picture, small. There is only one picture: whoever shows it last has it.
struct Glass: UIViewRepresentable {
    let player: Player
    final class Pane: UIView {
        var shows: CALayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let l = shows, l.superlayer === layer else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true); l.frame = bounds; CATransaction.commit()
        }
    }
    func makeUIView(context: Context) -> Pane { let v = Pane(); v.isUserInteractionEnabled = false; v.clipsToBounds = true; v.shows = player.layer; v.layer.addSublayer(player.layer); return v }
    func updateUIView(_ v: Pane, context: Context) {}
}

struct Nothing: View {
    let icon: String, text: String
    var body: some View { VStack(spacing: 14) { Image(systemName: icon).font(.system(size: 26)); Text(text).font(.subheadline).multilineTextAlignment(.center) }.foregroundStyle(Look.quiet).padding(40).frame(maxWidth: .infinity) }
}

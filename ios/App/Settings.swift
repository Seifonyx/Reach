import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Model
    @ObservedObject var guardian: Guardian
    @State private var guide = false
    private let speeds = 0.4...2.2
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Title(text: "Settings") { EmptyView() }
                head("When Reach opens", first: true)
                flip("Ask for Face ID", "Whoever holds this iPhone could control your PCs", $guardian.on)
                choice("Start on", model.startsInside ? "The last PC" : "Your PCs") { Picker("Start on", selection: $model.startsInside) { Text("Your PCs").tag(false); Text("The last PC").tag(true) } }
                head("Picture and sound")
                choice("Picture quality", ["Automatic", "Sharp", "Data saver"][min(2, max(0, model.quality))], ["As good as the connection allows", "Always full size, needs a good connection", "Smaller, at most about 11 MB a minute"][min(2, max(0, model.quality))]) { Picker("Picture quality", selection: $model.quality) { Text("Automatic").tag(0); Text("Sharp").tag(1); Text("Data saver").tag(2) } }
                flip("Play the PC's sound here", "While the PC is open", $model.sound)
                flip("Show the speed", "Over the PC's picture", $model.showsNumbers)
                head("Mouse")
                Row(name: "Pointer speed") { Slide(value: $model.pointerSpeed, range: speeds, name: "Pointer speed").frame(width: 150) }.lined()
                Row(name: "Scrolling speed") { Slide(value: $model.wheelSpeed, range: speeds, name: "Scrolling speed").frame(width: 150) }.lined()
                flip("Scroll the other way round", "", $model.wheelTurned)
                Button { guide = true } label: { Row(name: "What the gestures do") { Image(systemName: "chevron.right").font(Look.plain(14)).foregroundStyle(Look.quiet) } }.buttonStyle(Press()).lined()
                head("Shared with your PCs")
                flip("Clipboard", "What you copy on a PC can be pasted here. What a password manager copies stays there.", $model.share)
                head("Versions")
                Row(name: "This iPhone") { value(Model.version) }.lined(model.machines.isEmpty)
                ForEach(model.machines) { Version(machine: $0, last: $0 === model.machines.last) }
            }.frame(maxWidth: 560).frame(maxWidth: .infinity).padding(.bottom, 32)
        }
        .scrollIndicators(.hidden).sheet(isPresented: $guide) { GuideView() }
    }
    private func head(_ s: String, first: Bool = false) -> some View { Text(s).font(Look.plain(15)).foregroundStyle(Look.quiet).accessibilityAddTraits(.isHeader).padding(.horizontal, 20).padding(.top, first ? 0 : 26).padding(.bottom, 2) }
    private func flip(_ n: String, _ note: String, _ on: Binding<Bool>) -> some View { Toggle(isOn: on) { Row(name: n, note: note) }.toggleStyle(Flip()).accessibilityLabel(n).lined() }
    private func value(_ s: String) -> some View { Text(s).font(.system(size: 16)).monospacedDigit().foregroundStyle(Look.quiet) }
    private func choice<P: View>(_ n: String, _ v: String, _ note: String = "", @ViewBuilder _ p: @escaping () -> P) -> some View {
        Menu { p() } label: { Row(name: n, note: note) { HStack(spacing: 6) { value(v); Image(systemName: "chevron.up.chevron.down").font(Look.plain(12)).foregroundStyle(Look.quiet) } } }.buttonStyle(Press()).lined().accessibilityIdentifier(n)
    }
    struct Version: View {
        @ObservedObject var machine: Machine
        let last: Bool
        private var old: Bool { if let v = machine.status?.version, !v.isEmpty { return v.compare("1.1", options: .numeric) == .orderedAscending }; return false }
        var body: some View { Row(name: machine.name, note: old ? "Older than this app. Some things may not work until it is updated there." : "") { Text(machine.status?.version ?? "Not connected").font(.system(size: 16)).monospacedDigit().foregroundStyle(Look.quiet) }.lined(last) }
    }
}

/// What the fingers do.
struct GuideView: View {
    private let pad = [("cursorarrow", "Slide", "Moves the mouse"), ("hand.tap", "Tap", "Clicks where the mouse is"), ("hand.raised.fingers.spread", "Hold, or two fingers", "Right click. So does a tap in the lower right corner."), ("hand.draw", "Tap, then slide", "Drags something along"), ("arrow.up.and.down", "Two fingers", "Scroll. Spread them to zoom the picture.")]
    private let touch = [("hand.tap", "Tap", "Clicks right there"), ("plus.magnifyingglass", "Tap twice", "Zooms in, and back out"), ("hand.point.up.left", "Hold", "Right click. Hold and move to drag."), ("arrow.up.and.down", "Swipe", "Scrolls")]
    private let keys = [("circle.fill", "The red dot", "Moves the mouse while you type. Tap it to click."), ("globe", "The globe", "Your iPhone's own keyboard, for other languages")]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { group("On the trackpad", pad, first: true); group("On the PC's picture", touch); group("On the keyboard", keys) }.plate("What the gestures do").accessibilityIdentifier("guide")
    }
    private func group(_ t: String, _ l: [(String, String, String)], first: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t).font(Look.plain(15)).foregroundStyle(Look.quiet).accessibilityAddTraits(.isHeader).padding(.horizontal, 20).padding(.top, first ? 0 : 20).padding(.bottom, 2)
            ForEach(l, id: \.1) { i in Row(icon: i.0, name: i.1, note: i.2).lined(i.1 == l.last!.1).accessibilityElement(children: .combine) }
        }
    }
}

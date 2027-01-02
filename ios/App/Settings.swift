import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Model
    @ObservedObject var guardian: Guardian
    @State private var asks = false
    init(model: Model) { self.model = model; guardian = model.guardian }
    private var older: Bool { if let v = model.status?.version, !v.isEmpty { return v.compare(Model.version, options: .numeric) == .orderedAscending && v.split(separator: ".").prefix(2) != Model.version.split(separator: ".").prefix(2) }; return false }

    var body: some View {
        Form { Group {
            Section("Picture") {
                Picker("Quality", selection: $model.quality) { Text("Automatic").tag(0); Text("Sharp").tag(1); Text("Data saver").tag(2) }.tint(Look.quiet)
            } footer: { Text(model.quality == 1 ? "Always full size. Needs a good connection." : model.quality == 2 ? "A smaller picture, at most about 11 MB a minute." : "As good as the connection allows. From outside at most 60 MB a minute.") }
            Section("Touch") {
                Picker("One finger", selection: $model.trackpad) { Text("Clicks where you tap").tag(false); Text("Moves the pointer").tag(true) }.tint(Look.quiet)
                if model.trackpad { speed("Pointer speed", $model.pointerSpeed) }
                speed("Scrolling speed", $model.wheelSpeed)
                Toggle("Scroll the other way round", isOn: $model.wheelTurned)
                NavigationLink("What the gestures do") { GuideView(whole: false) }
            }
            Section("Together with the PC") {
                Toggle("Play the PC's sound here", isOn: $model.sound)
                Toggle("Share the clipboard", isOn: $model.share)
            } footer: { Text("What you copy on the PC can be pasted here. What a password manager copies stays on the PC.") }
            Section { Toggle("Ask for Face ID", isOn: $guardian.on) } footer: { Text("Whoever holds this iPhone could control your PC. Reach asks when it opens, and after a minute away.") }
            Section {
                LabeledContent("This app", value: Model.version)
                LabeledContent("On the PC", value: model.status?.version ?? "Not connected")
            } footer: { if older { Text("Reach on the PC is older than this app. Some things may not work until it is updated there.") } }
            Section { Button("Remove this PC", role: .destructive) { asks = true } }
        }.listRowBackground(Look.raised).listRowSeparatorTint(Look.line) }
        .tint(Look.accent).scrollContentBackground(.hidden).background(Look.back.ignoresSafeArea())
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this PC? You'd have to pair again.", isPresented: $asks, titleVisibility: .visible) { Button("Remove", role: .destructive) { model.forget() } }
    }
    private func speed(_ name: String, _ v: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(name); HStack(spacing: 12) { Image(systemName: "tortoise.fill"); Slider(value: v, in: 0.4...2.2).accessibilityLabel(name); Image(systemName: "hare.fill") }.foregroundStyle(Look.quiet) }
    }
}

/// Section with a title and a footer, which SwiftUI only has as a longer form.
extension Section where Parent == Text, Content: View, Footer: View {
    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) { self.init(content: content, header: { Text(title) }, footer: footer) }
}

/// What the fingers do on the PC's screen.
struct GuideView: View {
    var whole = true
    @Environment(\.dismiss) private var dismiss
    private let touch = [("hand.tap", "Tap", "Clicks there. Twice for a double click."), ("hand.point.up.left", "Hold", "Right click. Hold and move to drag."), ("arrow.up.and.down", "Swipe", "Scrolls."),
        ("arrow.up.left.and.arrow.down.right", "Two fingers", "Zoom in and move the picture.")]
    private let pad = [("cursorarrow", "Slide", "Moves the pointer."), ("hand.tap", "Tap", "Clicks where the pointer is. Hold, or use two fingers, for a right click."), ("hand.draw", "Tap, then slide", "Drags."), ("arrow.up.and.down", "Two fingers", "Scroll, or spread them to zoom.")]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if whole { Text("Your fingers on the PC").font(Look.name(24)).foregroundStyle(Look.text).padding(.top, 34) }
                group("Finger", "The PC is clicked where you tap.", touch)
                group("Mouse", "You slide the PC's pointer around. Change over with the arrow at the bottom.", pad)
                if whole { Button { dismiss() } label: { Text("Got it") }.buttonStyle(Main()).accessibilityIdentifier("got it") }
            }.padding(.horizontal, 22).padding(.vertical, 16).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(Look.back.ignoresSafeArea()).tint(Look.accent).preferredColorScheme(.dark)
        .navigationTitle(whole ? "" : "Gestures").navigationBarTitleDisplayMode(.inline)
    }
    private func group(_ title: String, _ note: String, _ l: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(Look.name(17)).foregroundStyle(Look.text); Text(note).font(.subheadline).foregroundStyle(Look.quiet) }
            ForEach(l, id: \.1) { i in
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: i.0).font(.system(size: 18, weight: .medium)).foregroundStyle(Look.text).frame(width: 30, height: 24)
                    VStack(alignment: .leading, spacing: 2) { Text(i.1).font(.body.weight(.medium)); Text(i.2).font(.subheadline).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true) }
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

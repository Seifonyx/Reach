import SwiftUI

@main
struct ReachApp: App {
    @StateObject private var model = Model()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Root(model: model, guardian: model.guardian)
                .preferredColorScheme(.dark)
                .tint(Look.accent)
                .onChange(of: phase) { _, p in model.rest.scene(active: p != .background) }
        }
    }
}

struct Root: View {
    @ObservedObject var model: Model
    @ObservedObject var guardian: Guardian
    @State private var tab = HomeView.Tab.pcs
    var body: some View {
        ZStack {
            Look.back.ignoresSafeArea()
            if !guardian.locked {
                // Both only while one turns into the other: VoiceOver would still reach a page that is merely covered.
                if model.stage != .desk {
                    let far = model.stage == .opening
                    HomeView(model: model, tab: $tab).scaleEffect(far ? 1.14 : 1, anchor: anchor).opacity(far ? 0 : 1).animation(far ? Look.open : nil, value: far).allowsHitTesting(model.stage == .home)
                }
                if model.stage != .home, let m = model.now { DeskView(model: model, machine: m).id(m.id) }
            } else { Cover(guardian: guardian).transition(.opacity) }
            if let t = model.toast, !guardian.locked {
                VStack { Text(t).font(Look.plain(15)).foregroundStyle(Look.ink).multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Look.text, in: RoundedRectangle(cornerRadius: 10)).shadow(color: .black.opacity(0.35), radius: 10, y: 4).padding(.top, 8).padding(.horizontal, 24); Spacer() }
                    .transition(.move(edge: .top).combined(with: .opacity)).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onOpenURL { model.opened($0) }
    }
    /// The page moves away from where the PC stands.
    private var anchor: UnitPoint {
        guard let m = model.now, let s = model.spots[m.id] else { return .center }
        let b = UIScreen.main.bounds; return UnitPoint(x: s.midX / b.width, y: s.midY / b.height)
    }
}

import SwiftUI

@main
struct ReachApp: App {
    @StateObject private var model = Model()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Root(model: model)
                .preferredColorScheme(.dark)
                .tint(Look.accent)
                .onChange(of: phase) { _, p in model.rest.scene(active: p != .background) }
        }
    }
}

struct Root: View {
    @ObservedObject var model: Model
    @ObservedObject var guardian: Guardian
    init(model: Model) { self.model = model; guardian = model.guardian }
    var body: some View {
        ZStack {
            Look.back.ignoresSafeArea()
            if model.pc == nil { PairView(model: model) } else {
                // One of them at a time. Left behind and only hidden, the first page could still be reached by VoiceOver (seen in the
                // tests): SwiftUI's "hidden" doesn't get into a NavigationStack.
                if guardian.locked {} else if !model.open { HomeView(model: model) } else { DeskView(model: model).background(Color.black.ignoresSafeArea()).transition(.opacity) }
                if guardian.locked { Cover(guardian: guardian).transition(.opacity) }
            }
            if let t = model.toast, !guardian.locked {
                VStack { Text(t).font(.system(size: 15, weight: .medium)).foregroundStyle(Look.text).multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Look.key, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line)).padding(.top, 8).padding(.horizontal, 20); Spacer() }
                    .transition(.move(edge: .top).combined(with: .opacity)).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.open)
        .sheet(isPresented: $model.guide) { GuideView() }
        .onOpenURL { model.opened($0) }
    }
}

/// Once: the code from the PC.
struct PairView: View {
    @ObservedObject var model: Model
    @State private var code = ""
    @State private var typing = false
    private var whole: Bool { Code.clean(code).count == 16 }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Pair with your PC").font(Look.name(28)).foregroundStyle(Look.text)
                    Text("Open Reach on the PC, choose Pair an iPhone, and type the code it shows. You do this once, at home or away.")
                        .font(.body).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
                }
                CodeField(code: $code, typing: $typing) { if whole { typing = false; model.pair(code) } }
                    .padding(.horizontal, 16).frame(height: 62)
                    .background(Look.well, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(typing ? Look.accent.opacity(0.7) : Look.line))
                if let p = model.pairProblem { Text(p).font(.subheadline).foregroundStyle(Look.bad).fixedSize(horizontal: false, vertical: true) }
                Button { typing = false; model.pair(code) } label: {
                    HStack(spacing: 10) {
                        if model.pairing { ProgressView().tint(.black) }
                        Text(model.pairing ? "Looking for your PC" : "Pair")
                    }
                }
                .buttonStyle(Main()).disabled(!whole || model.pairing).accessibilityIdentifier("pair")
            }
            .padding(.horizontal, 20).padding(.top, 48).frame(maxWidth: 520)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { typing = true }
    }
}

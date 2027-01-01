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

enum Look {
    static let back = Color(red: 0.071, green: 0.078, blue: 0.094)
    static let raised = Color(red: 0.118, green: 0.129, blue: 0.153)
    static let key = Color(red: 0.169, green: 0.184, blue: 0.216)
    static let line = Color.white.opacity(0.09)
    static let quiet = Color(red: 0.62, green: 0.65, blue: 0.71)
    static let accent = Color(red: 0.49, green: 0.72, blue: 1.0)
    static let bad = Color(red: 1.0, green: 0.56, blue: 0.49)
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
                VStack { Text(t).font(.subheadline.weight(.medium)).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Look.key, in: Capsule()).overlay(Capsule().stroke(Look.line)).padding(.top, 8).padding(.horizontal, 20); Spacer() }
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
                    Text("Pair with your PC").font(.system(size: 32, weight: .bold))
                    Text("Open Reach on the PC, choose Pair an iPhone, and type the code it shows. You do this once, at home or away.")
                        .font(.body).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
                }
                CodeField(code: $code, typing: $typing) { if whole { typing = false; model.pair(code) } }
                    .padding(.horizontal, 16).frame(height: 62)
                    .background(Look.raised, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(typing ? Look.accent.opacity(0.7) : Look.line))
                if let p = model.pairProblem { Text(p).font(.subheadline).foregroundStyle(Look.bad).fixedSize(horizontal: false, vertical: true) }
                Button { typing = false; model.pair(code) } label: {
                    HStack(spacing: 10) {
                        if model.pairing { ProgressView().tint(.black) }
                        Text(model.pairing ? "Looking for your PC" : "Pair").font(.headline)
                    }.frame(maxWidth: .infinity).frame(height: 50)
                }
                .buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(!whole || model.pairing).accessibilityIdentifier("pair")
            }
            .padding(.horizontal, 20).padding(.top, 48).frame(maxWidth: 520)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { typing = true }
    }
}

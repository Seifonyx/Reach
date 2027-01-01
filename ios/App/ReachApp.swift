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
                .onChange(of: phase) { _, p in model.phase(active: p != .background) }
        }
    }
}

enum Look {
    static let back = Color(red: 0.071, green: 0.078, blue: 0.094)
    static let raised = Color(red: 0.118, green: 0.129, blue: 0.153)
    static let line = Color.white.opacity(0.09)
    static let quiet = Color(red: 0.62, green: 0.65, blue: 0.71)
    static let accent = Color(red: 0.49, green: 0.72, blue: 1.0)
    static let bad = Color(red: 1.0, green: 0.56, blue: 0.49)
}

struct Root: View {
    @ObservedObject var model: Model
    var body: some View {
        ZStack {
            Look.back.ignoresSafeArea()
            if model.pc == nil { PairView(model: model) } else if model.open { DeskView(model: model) } else { HomeView(model: model) }
        }
    }
}

/// Between visits: the PC, and the way back in.
struct HomeView: View {
    @ObservedObject var model: Model
    @State private var asks = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Reach").font(.system(size: 34, weight: .bold)).padding(.top, 24)
            Spacer()
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "desktopcomputer").font(.system(size: 30)).foregroundStyle(Look.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.pc?.name ?? "").font(.title2.weight(.semibold))
                    Text(model.ended ?? "Paired with this iPhone").font(.subheadline).foregroundStyle(Look.quiet)
                }
                Button { model.connect() } label: { Text("Connect").font(.headline).frame(maxWidth: .infinity).frame(height: 50) }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black).accessibilityIdentifier("connect")
            }
            .padding(20)
            .background(Look.raised, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Look.line))
            Spacer()
            Button("Remove this PC") { asks = true }.font(.subheadline).foregroundStyle(Look.quiet).frame(maxWidth: .infinity).frame(height: 44)
        }
        .padding(.horizontal, 20).frame(maxWidth: 520)
        .confirmationDialog("Remove this PC? You'd have to pair again.", isPresented: $asks, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { model.forget() }
        }
    }
}

/// Once: the code from the PC.
struct PairView: View {
    @ObservedObject var model: Model
    @State private var code = ""
    @FocusState private var typing: Bool
    private var whole: Bool { Code.clean(code).count == 16 }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Pair with your PC").font(.system(size: 32, weight: .bold))
                    Text("Open Reach on the PC, choose Pair an iPhone, and type the code it shows. Do this once at home, on the same Wi-Fi. After that it works from anywhere.")
                        .font(.body).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
                }
                TextField("", text: $code, prompt: Text("XXXX-XXXX-XXXX-XXXX").foregroundStyle(Color.white.opacity(0.22)))
                    .font(.system(size: 24, weight: .medium, design: .monospaced)).minimumScaleFactor(0.6)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(.asciiCapable)
                    .focused($typing).accessibilityIdentifier("code")
                    .padding(.horizontal, 16).frame(height: 62)
                    .background(Look.raised, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(typing ? Look.accent.opacity(0.7) : Look.line))
                    .onChange(of: code) { _, c in let p = Code.pretty(c); if p != c { code = p } }
                    .onSubmit { if whole { model.pair(code) } }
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

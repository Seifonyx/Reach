import LocalAuthentication
import SwiftUI

/// Face ID (or the iPhone's code) before Reach shows anything: whoever holds the phone would hold the PC too.
final class Guardian: ObservableObject {
    @Published private(set) var locked = false
    @Published private(set) var busy = false
    @Published var on: Bool { didSet { UserDefaults.standard.set(on, forKey: "guard"); if !on { locked = false } } }
    /// The app was open all along, only out of sight: for a minute it may come back without asking.
    private var since: Date?
    var opened: () -> Void = {}

    init() { UserDefaults.standard.register(defaults: ["guard": true]); on = UserDefaults.standard.bool(forKey: "guard") }
    /// A phone without any code can't be asked.
    static var possible: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    func close() {
        guard on, !locked, Guardian.possible else { return }
        locked = true
        // An opened file, a sheet or the keyboard would lie over the lock.
        for case let s as UIWindowScene in UIApplication.shared.connectedScenes { for w in s.windows { w.endEditing(true); if w.rootViewController?.presentedViewController != nil { w.rootViewController?.dismiss(animated: false) } } }
    }
    func left() { if !locked { since = Date() } }
    func back() { if let s = since, Date().timeIntervalSince(s) > 60 { close() }; since = nil; if locked { ask() } }

    /// For the tests: locked for good, as the simulator has no code to ask for.
    private var shown = false
    func demo() { shown = true; locked = true }

    func ask() {
        guard locked, !busy, !shown else { return }
        busy = true
        let c = LAContext()
        c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Reach controls your PC.") { [weak self] ok, e in DispatchQueue.main.async {
            guard let self else { return }
            self.busy = false
            // Without a code on the phone there is nothing to ask for.
            if ok || (e as? LAError)?.code == .passcodeNotSet { withAnimation(.easeOut(duration: 0.2)) { self.locked = false }; self.opened() }
        } }
    }
}

struct Cover: View {
    @ObservedObject var guardian: Guardian
    var body: some View {
        VStack(spacing: 20) {
            Button { guardian.ask() } label: { Image(systemName: "lock.fill").font(.system(size: 30, weight: .medium)).foregroundStyle(Look.accent).frame(width: 92, height: 88) }
                .buttonStyle(Cap(radius: 18)).disabled(guardian.busy).accessibilityLabel("Unlock").accessibilityIdentifier("Unlock")
            Text("Press to unlock").font(.system(size: 15)).foregroundStyle(Look.quiet).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.back.ignoresSafeArea())
        .onAppear { guardian.ask() }
    }
}

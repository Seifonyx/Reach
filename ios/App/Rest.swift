import UIKit

/// Whether anyone can see Reach. iOS keeps an app inside Tandem "in the foreground" behind other apps and after Tandem was left,
/// so Tandem is asked: it says when it is left, and its state file says when another app is in front. Nobody looks: no pictures.
final class Rest {
    static let began = Notification.Name("reach.rest")
    var changed: (Bool) -> Void = { _ in }
    private(set) var resting = false
    private var left = false, hidden = false, inactive = false, ticked = CACurrentMediaTime(), timer: Timer?
    private let file = NSHomeDirectory() + "/.tandem-state"

    init() {
        for name in ["io.github.seifonyx.tandem.left", "io.github.seifonyx.tandem.back"] {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, name, _, _ in
                guard let name = name?.rawValue as String? else { return }
                DispatchQueue.main.async { NotificationCenter.default.post(name: Notification.Name(name), object: nil) }
            }, name as CFString, nil, .deliverImmediately)
            NotificationCenter.default.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] n in self?.tandem(back: n.name.rawValue.hasSuffix("back")) }
        }
        timer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.look() }
    }
    private func tandem(back: Bool) {
        // A paused app hears "left" only when it runs again, and by then it isn't true any more.
        if !back, CACurrentMediaTime() - ticked > 3 { return }
        left = !back; settle()
    }
    private func look() {
        ticked = CACurrentMediaTime()
        var b: [UInt8] = []
        if let f = FileHandle(forReadingAtPath: file) { b = Array((try? f.read(upToCount: TandemState.size)) ?? Data()); try? f.close() }
        hidden = TandemState.hidden(b) ?? false
        settle()
    }
    func scene(active: Bool) { inactive = !active; settle() }
    /// A finger on the screen proves that somebody looks, whatever was said before.
    func touched() { if resting { left = false; hidden = false; inactive = false; settle() } }
    private func settle() {
        let r = left || hidden || inactive
        guard r != resting else { return }
        resting = r
        if r { NotificationCenter.default.post(name: Rest.began, object: nil) }
        changed(r)
    }
}

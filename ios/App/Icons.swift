import SwiftUI

/// The PC's icons, asked for when they come into sight and kept afterwards.
final class Icons: ObservableObject {
    @Published private var got: [String: UIImage] = [:]
    var link: Link? { didSet { asked = []; line = [] } }
    private var asked: Set<String> = [], line: [(String, Ask, [UInt8])] = [], busy = 0
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("icons")
    private func file(_ k: String) -> URL { Icons.folder.appendingPathComponent(Crypt.sha(Array(k.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()) }

    func image(app id: String) -> UIImage? { got[id] }
    func image(window id: UInt32) -> UIImage? { got["w\(id)"] }
    func need(app id: String) {
        if got[id] != nil { return }
        if let d = try? Data(contentsOf: file(id)), let i = UIImage(data: d) { got[id] = i; return }
        want(id, .appIcon, Writer().str(id).bytes)
    }
    func need(window id: UInt32) { if got["w\(id)"] == nil { want("w\(id)", .windowIcon, Writer().u32(id).bytes) } }
    private func want(_ k: String, _ a: Ask, _ b: [UInt8]) { guard link != nil, asked.insert(k).inserted else { return }; line.append((k, a, b)); next() }
    private func next() {
        guard busy < 4, let link, !line.isEmpty else { return }
        let (k, a, b) = line.removeFirst(); busy += 1
        link.ask(a, b, seconds: 20) { [weak self] r in DispatchQueue.main.async {
            guard let self else { return }
            self.busy -= 1
            if r.ok, let i = UIImage(data: Data(r.body)) {
                self.got[k] = i
                if a == .appIcon { try? FileManager.default.createDirectory(at: Icons.folder, withIntermediateDirectories: true); try? Data(r.body).write(to: self.file(k)) }
            }
            self.next()
        } }
        next()
    }
    /// Screenshots: coloured tiles in place of a real PC's icons.
    func demo(_ keys: [String]) {
        for (i, k) in keys.enumerated() {
            let c = UIColor(hue: CGFloat(i * 5 % 12) / 12, saturation: 0.62, brightness: 0.82, alpha: 1)
            got[k] = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96)).image { _ in
                c.setFill(); UIBezierPath(roundedRect: CGRect(x: 4, y: 4, width: 88, height: 88), cornerRadius: 20).fill()
                UIColor.white.withAlphaComponent(0.92).setFill()
                switch i % 3 { case 0: UIBezierPath(ovalIn: CGRect(x: 28, y: 28, width: 40, height: 40)).fill(); case 1: UIBezierPath(roundedRect: CGRect(x: 26, y: 30, width: 44, height: 36), cornerRadius: 6).fill(); default: for y in [30, 44, 58] { UIBezierPath(roundedRect: CGRect(x: 26, y: y, width: y == 58 ? 28 : 44, height: 7), cornerRadius: 3).fill() } }
            }
        }
    }
    func forget() { got = [:] }
    /// The last PC is gone.
    static func forgetAll() { try? FileManager.default.removeItem(at: folder) }
}

struct AppIcon: View {
    @ObservedObject var icons: Icons
    let app: AppItem
    var size = 52.0
    var body: some View {
        Group {
            if let i = icons.image(app: app.id) { Image(uiImage: i).resizable().interpolation(.high).scaledToFit() }
            else { Text(String(app.name.prefix(1))).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(Look.quiet).frame(width: size, height: size).background(Look.key, in: RoundedRectangle(cornerRadius: size * 0.24)) }
        }.frame(width: size, height: size).onAppear { icons.need(app: app.id) }.accessibilityHidden(true)
    }
}
struct WindowIcon: View {
    @ObservedObject var icons: Icons
    let window: WindowItem
    var size = 30.0
    var body: some View {
        Group { if let i = icons.image(window: window.id) { Image(uiImage: i).resizable().interpolation(.high).scaledToFit() } else { Image(systemName: "macwindow").foregroundStyle(Look.quiet) } }
            .frame(width: size, height: size).onAppear { icons.need(window: window.id) }.accessibilityHidden(true)
    }
}

import Foundation

/// Reach's face on Tandem's widget. Tandem draws it from this file; see its docs/apps-inside.md.
struct Widget {
    private var last = Data()
    private static var file: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/TandemWidget.json") }
    mutating func show(_ pc: PC?, _ state: LinkState, _ s: PCStatus?) {
        guard let pc else { return }
        let at = Date().formatted(date: .omitted, time: .shortened)
        var text = state == .connected ? "Online" : "Tap to connect", note = ""
        if state == .connected { if s?.locked == true { text = "Locked" }; if let b = s?.battery { text += ", \(b)%" + (s?.charging == true ? " charging" : "") }; note = "Seen at \(at)" }
        let face: [String: Any] = ["title": pc.name, "text": text, "note": note, "icon": "desktopcomputer", "color": "#2b3a52", "tap": "url:reach://screen",
            "buttons": [["title": "Screen", "icon": "display", "action": "url:reach://screen"], ["title": "Lock", "icon": "lock.fill", "action": "url:reach://lock"]]]
        guard let d = try? JSONSerialization.data(withJSONObject: face, options: .sortedKeys), d != last else { return }
        last = d
        try? FileManager.default.createDirectory(at: Widget.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: Widget.file, options: .atomic)
    }
    static func remove() { try? FileManager.default.removeItem(at: file) }
}

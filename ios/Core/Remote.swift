// What the PC tells about itself, as the phone's pages use it. The layouts are in pc/src: Desk.cs, Apps.cs, Files.cs.
import Foundation

struct PCStatus: Equatable {
    var battery: Int?, charging = false, volume: Int?, muted = false, locked = false
    /// Nobody is signed in on the PC: no files, apps or sound until then.
    var nobody = false
    var version = "", front = ""
    init() {}
    init?(_ b: [UInt8]) {
        var r = Reader(b); let f = r.u8(), p = r.u8(), v = r.u8()
        version = r.str(); front = r.str()
        guard !r.bad else { return nil }
        battery = f & 1 != 0 ? p : nil; charging = f & 2 != 0; muted = f & 4 != 0; locked = f & 8 != 0; nobody = f & 16 != 0; volume = v <= 100 ? v : nil
    }
}

struct AppItem: Equatable, Identifiable, Codable { let id: String, name: String
    static func list(_ b: [UInt8]) -> [AppItem] { var r = Reader(b), l: [AppItem] = []; for _ in 0..<r.u16() { l.append(AppItem(id: r.str(), name: r.str())) }; return r.bad ? [] : l }
}
struct WindowItem: Equatable, Identifiable { let id: UInt32, front: Bool, small: Bool, title: String, app: String
    static func list(_ b: [UInt8]) -> [WindowItem] {
        var r = Reader(b), l: [WindowItem] = []
        for _ in 0..<r.u16() { let i = r.u32(), f = r.u8(); l.append(WindowItem(id: i, front: f & 1 != 0, small: f & 2 != 0, title: r.str(), app: r.str())) }
        return r.bad ? [] : l
    }
}
struct FileItem: Equatable, Identifiable {
    enum Kind: Int { case file, folder, drive }
    let kind: Kind, name: String, path: String, size: Int64, time: UInt32
    var id: String { path }
    static func list(_ b: [UInt8], in folder: String) -> [FileItem] {
        var r = Reader(b), l: [FileItem] = []
        for _ in 0..<r.u16() {
            let k = Kind(rawValue: r.u8()) ?? .file, n = r.str(), p = r.str(), s = r.u64(), t = r.u32()
            l.append(FileItem(kind: k, name: n, path: p.isEmpty ? join(folder, n) : p, size: s, time: t))
        }
        return r.bad ? [] : l
    }
    static func join(_ folder: String, _ name: String) -> String { folder.hasSuffix("\\") ? folder + name : folder + "\\" + name }
    var ending: String { let p = name.split(separator: ".", omittingEmptySubsequences: false); return p.count > 1 ? p.last!.lowercased() : "" }
}

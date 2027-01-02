// Files on their way, one after the other. What was cut off goes on where it stopped once the PC is there again.
import Foundation

final class Transfers {
    enum State: Equatable { case waiting, running, paused, done, failed(String) }
    struct Item: Identifiable, Equatable {
        let id: UInt32, incoming: Bool, name: String, path: String        // path: on the PC, the file or the folder it goes to
        var size: Int64, done: Int64 = 0, state = State.waiting
        /// Here: where a file from the PC lies when it is done, or what is sent.
        var file: URL?
        /// What the PC calls it in the end.
        var saved = ""
        fileprivate var time: UInt32 = 0, token = ""
        var open: Bool { switch state { case .done, .failed: false; default: true } }
    }
    private static let piece = 32 << 10, ahead = 16
    private let folder: URL, q = DispatchQueue(label: "files")
    private var all: [Item] = [], link: Link?, out: FileHandle?, have: Int64 = 0, next: UInt32 = UInt32.random(in: 1...1_000_000), sending = 0
    /// On any thread.
    var changed: ([Item]) -> Void = { _ in }

    /// mark: each PC's unfinished files have their own names. They all end up in one folder.
    private let mark: String
    init(folder: URL, mark: String = "") {
        self.folder = folder; self.mark = mark
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where f.hasPrefix(".part-\(mark)-") { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
    }

    func get(_ f: FileItem) { q.async { [self] in
        if all.contains(where: { $0.incoming && $0.path == f.path && $0.open }) { return }
        next += 1; all.append(Item(id: next, incoming: true, name: f.name, path: f.path, size: f.size)); step()
    } }
    /// The file is this app's own copy and goes away afterwards.
    func put(_ file: URL, name: String, to folder: String) { q.async { [self] in
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        next += 1; var i = Item(id: next, incoming: false, name: name, path: folder, size: size); i.file = file
        i.token = Crypt.random(16).map { String(format: "%02x", $0) }.joined(); all.append(i); step()
    } }
    func cancel(_ id: UInt32) { q.async { [self] in
        guard let n = all.firstIndex(where: { $0.id == id }) else { return }
        if all[n].open { link?.ask(.stop, Writer().u32(id).bytes) }
        clean(all[n]); all.remove(at: n); step()
    } }
    func clear() { q.async { [self] in all.removeAll { !$0.open }; tell() } }
    func again(_ id: UInt32) { q.async { [self] in if let n = all.firstIndex(where: { $0.id == id }), case .failed = all[n].state { all[n].state = .waiting; step() } } }

    /// The PC is there, or not any more.
    func link(_ l: Link?) { q.async { [self] in
        link = l; sending += 1
        for n in all.indices where all[n].state == .running { all[n].state = .paused }
        step()
    } }

    private func part(_ i: Item) -> URL { folder.appendingPathComponent(".part-\(mark)-\(i.id)") }
    private func clean(_ i: Item) { if i.state == .running { try? out?.close(); out = nil; sending += 1 }; if i.incoming { try? FileManager.default.removeItem(at: part(i)) } else if let f = i.file { try? FileManager.default.removeItem(at: f) } }
    private func tell() { changed(all) }
    private func fail(_ id: UInt32, _ why: String) {
        guard let n = all.firstIndex(where: { $0.id == id }), all[n].state == .running else { return }
        try? out?.close(); out = nil; sending += 1
        all[n].state = .failed(why); step()
    }

    private func step() {
        defer { tell() }
        guard let link, !all.contains(where: { $0.state == .running }), let n = all.firstIndex(where: { $0.state == .paused || $0.state == .waiting }) else { return }
        all[n].state = .running
        let i = all[n]
        if i.incoming {
            let p = part(i)
            if !FileManager.default.fileExists(atPath: p.path) { FileManager.default.createFile(atPath: p.path, contents: nil); all[n].done = 0 }
            guard let h = try? FileHandle(forWritingTo: p), let end = try? h.seekToEnd() else { fail(i.id, "This iPhone couldn't save it"); return }
            out = h; have = Int64(end); all[n].done = have; asked = have; answered = false; fresh = false
            link.ask(.get, Writer().u32(i.id).str(i.path).u64(have).u64(i.time == 0 ? 0 : i.size).u32(i.time).bytes) { [self] a in q.async { [self] in
                guard self.link === link, let n = all.firstIndex(where: { $0.id == i.id }), all[n].state == .running else { return }
                guard a.ok else { if a.why != "The connection was lost" { fail(i.id, a.why) }; return }
                var r = Reader(a.body); all[n].size = r.u64(); all[n].time = r.u32(); let from = r.u64(); answered = true
                if from == 0, asked > 0, !fresh { try? h.truncate(atOffset: 0); have = 0; all[n].done = 0 }
                whole(n); tell()
            } }
        } else {
            sending += 1; let turn = sending
            link.ask(.put, Writer().u32(i.id).str(i.path).str(i.name).u64(i.size).str(i.token).bytes) { [self] a in q.async { [self] in
                guard self.link === link, turn == sending else { return }
                guard a.ok else { if a.why != "The connection was lost" { fail(i.id, a.why) }; return }
                var r = Reader(a.body); let from = r.u64()
                guard let f = i.file, let h = try? FileHandle(forReadingFrom: f) else { fail(i.id, "The file isn't there any more"); return }
                try? h.seek(toOffset: UInt64(from)); push(i.id, h, from, link, turn)
            } }
        }
    }
    // Pieces may come before the answer does.
    private var asked: Int64 = 0, answered = false, fresh = false      // fresh: the first piece began anew already

    private func push(_ id: UInt32, _ h: FileHandle, _ from: Int64, _ l: Link, _ turn: Int) {
        guard turn == sending, let n = all.firstIndex(where: { $0.id == id }) else { try? h.close(); return }
        var at = from
        while l.largeWaiting < Self.ahead, at < all[n].size {
            guard let d = try? h.read(upToCount: Self.piece), !d.isEmpty else { try? h.close(); fail(id, "The file couldn't be read"); return }
            guard l.large(Writer(Say.chunk).u32(id).u64(at).raw(Array(d)).bytes) else { try? h.close(); return }
            at += Int64(d.count)
        }
        if at != all[n].done { all[n].done = at; tell() }
        if at >= all[n].size { try? h.close(); return }       // the PC says when it is whole
        q.asyncAfter(deadline: .now() + 0.01) { [self] in push(id, h, at, l, turn) }
    }

    /// From the link: a piece, or how it ended.
    func came(_ kind: UInt8, _ d: [UInt8]) { q.async { [self] in
        var r = Reader(d); let id = r.u32()
        guard let n = all.firstIndex(where: { $0.id == id }), all[n].state == .running else { return }
        if kind == Say.done {
            let ok = r.u8() == 1, text = r.str()
            if !ok { fail(id, text); return }
            all[n].saved = text; all[n].done = all[n].size; clean(all[n]); all[n].file = nil; all[n].state = .done; step(); return
        }
        let at = r.u64(), data = r.rest()
        guard !r.bad, all[n].incoming, let out else { return }
        if at == 0, have > 0 { try? out.truncate(atOffset: 0); have = 0; fresh = true }
        guard at == have else { return }
        do { try out.write(contentsOf: data) } catch { link?.ask(.stop, Writer().u32(id).bytes); fail(id, "There isn't enough room on this iPhone"); return }
        have += Int64(data.count); all[n].done = have
        whole(n); tell()
    } }
    private func whole(_ n: Int) {
        guard answered, have == all[n].size, all[n].state == .running else { return }
        try? out?.close(); out = nil
        let to = Transfers.free(folder, all[n].name)
        do { try FileManager.default.moveItem(at: part(all[n]), to: to) } catch { all[n].state = .failed("This iPhone couldn't save it"); step(); return }
        all[n].file = to; all[n].state = .done; step()
    }
    /// Never over another file.
    static func free(_ folder: URL, _ name: String) -> URL {
        let clean = name.replacingOccurrences(of: "/", with: "_"), n = clean as NSString, e = n.pathExtension
        var to = folder.appendingPathComponent(clean), i = 2
        while FileManager.default.fileExists(atPath: to.path) { to = folder.appendingPathComponent(n.deletingPathExtension + " \(i)" + (e.isEmpty ? "" : "." + e)); i += 1 }
        return to
    }
}

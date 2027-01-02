import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

// Files in both directions: the PC's folders on the deck, what came from the PCs on the first page, and sending.

/// The PC's folders. A tap brings a file here and opens it.
struct FolderPanel: View {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    private struct Place: Equatable { let path: String, name: String }
    @State private var way: [Place] = []
    @State private var items: [FileItem]?
    @State private var problem = ""
    @State private var sends = false
    @State private var wanted: String?
    @State private var shown: URL?
    private var path: String { way.last?.path ?? "" }

    var body: some View {
        VStack(spacing: 10) {
            if let here = way.last {
                Button { way.removeLast(); load() } label: {
                    HStack(spacing: 10) { Image(systemName: "chevron.left").font(Look.plain(15)).foregroundStyle(Look.quiet); Text(here.name).font(Look.name(17)).foregroundStyle(Look.text).lineLimit(1); Spacer() }.padding(.horizontal, 8).frame(height: 36).contentShape(Rectangle())
                }.buttonStyle(Press()).accessibilityLabel("Back from \(here.name)").accessibilityIdentifier("folder back")
            }
            ScrollView {
                VStack(spacing: 0) {
                    if way.isEmpty { ForEach(machine.transfers.reversed()) { TransferRow(machine: machine, item: $0, shown: $shown).lined() } }
                    if let l = items {
                        ForEach(l) { f in Button { tap(f) } label: { FileRow(f: f) }.buttonStyle(Press()).lined(f.id == l.last?.id).accessibilityIdentifier("folder \(f.name)").accessibilityHint(f.kind == .file ? "Brings it to this iPhone and opens it" : "") }
                        if l.isEmpty { Nothing(icon: "folder", text: "This folder is empty.") }
                    } else if problem.isEmpty { ProgressView().tint(Look.text).padding(50) } else { Nothing(icon: "exclamationmark.triangle", text: problem) }
                }.padding(.horizontal, -12)
            }.scrollIndicators(.hidden).id(path)
            HStack(spacing: 8) {
                Button { sends = true } label: { key("square.and.arrow.up", way.isEmpty ? "Send a file" : "Send a file here") }.buttonStyle(Cap()).accessibilityIdentifier("send")
                Button { machine.sendClip() } label: { key("doc.on.clipboard", "Send clipboard") }.buttonStyle(Cap()).accessibilityIdentifier("send clipboard")
            }
        }
        .onAppear(perform: load).quickLookPreview($shown).sending(machine, $sends, to: way.last.map(\.path))
        .onChange(of: machine.transfers) { was, now in
            for i in now where i.state == .done && was.first(where: { $0.id == i.id })?.state != .done { if i.incoming, i.path == wanted { wanted = nil; shown = i.file } else if !i.incoming { load() } }
        }
        .onChange(of: machine.state) { _, s in if s == .connected { load() } }
    }
    private func key(_ icon: String, _ name: String) -> some View { HStack(spacing: 9) { Image(systemName: icon).font(Look.plain(15)); Text(name).font(Look.plain(15)).lineLimit(1).minimumScaleFactor(0.8) }.padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 48) }
    private func tap(_ f: FileItem) {
        if f.kind == .file { wanted = f.path; machine.files.get(f); model.say("Getting \(f.name)") } else { way.append(Place(path: f.path, name: f.name)); load() }
    }
    private func load() {
        let p = path
        if p.isEmpty, !machine.places.isEmpty { items = machine.places } else if items?.first.map({ $0.path.hasPrefix(p) }) != true { items = nil }
        problem = ""
        machine.list(p) { l, why in guard p == path else { return }; if let l { items = l } else if items == nil { problem = why.isEmpty ? "The PC didn't answer." : why } }
    }
}

struct FileRow: View {
    let f: FileItem
    static func icon(_ ending: String) -> String {
        switch ending {
        case "jpg", "jpeg", "png", "gif", "heic", "webp", "bmp", "svg": return "photo"
        case "mp4", "mov", "mkv", "avi", "webm": return "film"
        case "mp3", "wav", "flac", "m4a", "ogg": return "music.note"
        case "zip", "rar", "7z", "gz": return "doc.zipper"
        case "pdf", "doc", "docx", "txt", "md", "rtf": return "doc.text"
        case "xls", "xlsx", "csv": return "tablecells"
        case "exe", "msi": return "app.dashed"
        default: return "doc"
        }
    }
    private var note: String {
        switch f.kind {
        case .folder: return ""
        case .drive: return f.size.formatted(.byteCount(style: .file)) + " free"
        case .file: return f.size.formatted(.byteCount(style: .file))
        }
    }
    var body: some View {
        Row(icon: f.kind == .folder ? "folder" : f.kind == .drive ? "internaldrive" : FileRow.icon(f.ending), name: f.name) { Text(note).font(.system(size: 14)).monospacedDigit().foregroundStyle(Look.quiet).lineLimit(1).layoutPriority(1) }
    }
}

struct TransferRow: View {
    let machine: Machine, item: Transfers.Item
    @Binding var shown: URL?
    private var note: String {
        switch item.state {
        case .waiting: return "Waiting"
        case .running: return (item.incoming ? "Getting it, " : "Sending, ") + item.done.formatted(.byteCount(style: .file)) + (item.size > 0 ? " of " + item.size.formatted(.byteCount(style: .file)) : "")
        case .paused: return "Goes on when the PC is there again"
        case .done: return item.incoming ? "On this iPhone" : "On \(machine.name)"
        case .failed(let w): return w
        }
    }
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.incoming ? "arrow.down" : "arrow.up").font(Look.plain(16)).foregroundStyle(item.state == .done ? Look.good : Look.quiet).frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.saved.isEmpty ? item.name : item.saved).font(.system(size: 16)).foregroundStyle(Look.text).lineLimit(1).truncationMode(.middle)
                if item.state == .running, item.size > 0 { ProgressView(value: Double(item.done), total: Double(max(item.size, item.done))).tint(Look.text) }
                Text(note).font(.system(size: 14)).monospacedDigit().foregroundStyle(Look.quiet).lineLimit(2)
            }
            Spacer(minLength: 0)
            if case .failed = item.state { Button("Retry") { machine.files.again(item.id) }.font(Look.plain(15)).buttonStyle(Press()) }
            Button { machine.files.cancel(item.id) } label: { Image(systemName: "xmark").font(Look.plain(14)).foregroundStyle(Look.quiet).frame(width: 40, height: 40).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityLabel(item.open ? "Cancel" : "Take off the list")
        }.contentShape(Rectangle()).onTapGesture { if item.incoming, item.state == .done { shown = item.file } }
    }
}

// MARK: on the first page

/// What came from the PCs, and what is on its way.
struct ReceivedView: View {
    @ObservedObject var model: Model
    @State private var target: Machine?
    @State private var sends = false
    @State private var shown: URL?
    @State private var drops: URL?
    private var there: [Machine] { model.machines.filter(\.person) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Title(text: "Files") { EmptyView() }
                if let m = there.first {
                    Group {
                        if there.count == 1 { Button { target = m; sends = true } label: { send }.buttonStyle(Cap()) }
                        else { Menu { ForEach(there) { m in Button(m.name) { target = m; sends = true } } } label: { send }.buttonStyle(Cap()) }
                    }.padding(.horizontal, 20).accessibilityIdentifier("send")
                }
                ForEach(model.machines) { OnTheirWay(machine: $0, shown: $shown) }
                if model.inbox.isEmpty { Nothing(icon: "tray", text: "Files you bring over from a PC are kept here. Open a PC and tap Files to get one.").padding(.top, 40) } else {
                    Text("From your PCs").font(Look.plain(15)).foregroundStyle(Look.quiet).accessibilityAddTraits(.isHeader).padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 2)
                    ForEach(model.inbox, id: \.self) { u in line(u).lined(u == model.inbox.last) }
                    Text("They're also in the Files app, under Reach.").font(.system(size: 14)).foregroundStyle(Look.quiet).padding(.horizontal, 20).padding(.top, 16)
                }
            }.frame(maxWidth: 560).frame(maxWidth: .infinity).padding(.bottom, 32)
        }
        .scrollIndicators(.hidden).onAppear { model.received() }.quickLookPreview($shown).background { if let target { Color.clear.sending(target, $sends) } }
        .confirmationDialog("Delete \(drops?.lastPathComponent ?? "")?", isPresented: Binding(get: { drops != nil }, set: { if !$0 { drops = nil } }), titleVisibility: .visible, presenting: drops) { u in Button("Delete", role: .destructive) { withAnimation(Look.ease) { model.drop(u) } } } message: { _ in Text("It goes from this iPhone. The one on the PC stays.") }
    }
    private var send: some View { HStack(spacing: 10) { Image(systemName: "square.and.arrow.up").font(Look.plain(16)); Text("Send photos or files").font(Look.plain(16)) }.foregroundStyle(Look.text).frame(maxWidth: .infinity).frame(height: 50) }
    private func line(_ u: URL) -> some View {
        HStack(spacing: 0) {
            Button { shown = u } label: { Row(icon: FileRow.icon(u.pathExtension.lowercased()), name: u.lastPathComponent, note: note(u)) }.buttonStyle(Press()).accessibilityIdentifier("file \(u.lastPathComponent)")
            Menu { Button("Open", systemImage: "eye") { shown = u }; ShareLink(item: u) { Label("Save or share", systemImage: "square.and.arrow.up") }; Button("Delete", systemImage: "trash", role: .destructive) { drops = u } }
                label: { Image(systemName: "ellipsis").font(Look.plain(16)).foregroundStyle(Look.quiet).frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("More for \(u.lastPathComponent)").padding(.trailing, -12)
        }
    }
    private func note(_ u: URL) -> String {
        let n = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? (model.demo ? 48_200 : nil), pc = model.origin[u.lastPathComponent]
        return [n.map { Int64($0).formatted(.byteCount(style: .file)) }, pc.map { "from \($0)" }].compactMap { $0 }.joined(separator: " ")
    }
    struct OnTheirWay: View {
        @ObservedObject var machine: Machine
        @Binding var shown: URL?
        var body: some View { ForEach(machine.transfers.filter { $0.open || { if case .failed = $0.state { return true }; return false }($0) }) { TransferRow(machine: machine, item: $0, shown: $shown).lined() } }
    }
}

// MARK: sending

extension View {
    /// Photos or files to one PC. to: the folder there; without one it is Downloads.
    func sending(_ m: Machine, _ on: Binding<Bool>, to: String? = nil) -> some View { sheet(isPresented: on) { SendView(machine: m, to: to) } }
}
struct SendView: View {
    @ObservedObject var machine: Machine
    let to: String?
    @State private var photos: [PhotosPickerItem] = []
    @State private var picksPhotos = false
    @State private var picksFiles = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { picksPhotos = true } label: { Row(icon: "photo.on.rectangle", name: "Photos and videos") }.buttonStyle(Press()).lined().accessibilityIdentifier("send photos")
            Button { picksFiles = true } label: { Row(icon: "doc", name: "Files") }.buttonStyle(Press()).lined().accessibilityIdentifier("send files")
            Text("They go to \(folder) on the PC.").font(.system(size: 14)).foregroundStyle(Look.quiet).padding(.horizontal, 20).padding(.top, 12)
        }
        .plate("Send to \(machine.name)")
        .photosPicker(isPresented: $picksPhotos, selection: $photos, maxSelectionCount: 50, preferredItemEncoding: .current)
        .onChange(of: photos) { _, l in guard !l.isEmpty else { return }; photos = []; machine.send(l, to: to ?? machine.inbox); dismiss() }
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in if case .success(let l) = r, !l.isEmpty { machine.send(l, to: to ?? machine.inbox); dismiss() } }
    }
    private var folder: String { (to ?? machine.inbox).split(separator: "\\").last.map(String.init) ?? "Downloads" }
}
extension Machine {
    fileprivate static func own(_ name: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name) }
    func send(_ l: [PhotosPickerItem], to: String) {
        tell(l.count == 1 ? "Getting it ready" : "Getting \(l.count) ready")
        Task { for p in l { if let f = try? await p.loadTransferable(type: Picked.self) { files.put(f.url, name: f.name, to: to) } else { await MainActor.run { tell("iOS didn't hand over one of them") } } } }
    }
    func send(_ l: [URL], to: String) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            for u in l {
                let open = u.startAccessingSecurityScopedResource(); defer { if open { u.stopAccessingSecurityScopedResource() } }
                let c = Machine.own("file")
                do { try FileManager.default.copyItem(at: u, to: c); files.put(c, name: u.lastPathComponent, to: to) } catch { DispatchQueue.main.async { self.tell("\(u.lastPathComponent) couldn't be read") } }
            }
        }
    }
}
struct Picked: Transferable {
    let url: URL, name: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try Picked(copy: $0.file) }
        FileRepresentation(importedContentType: .image) { try Picked(copy: $0.file) }
    }
    init(copy f: URL) throws { name = f.lastPathComponent; url = Machine.own("photo"); try FileManager.default.copyItem(at: f, to: url) }
}

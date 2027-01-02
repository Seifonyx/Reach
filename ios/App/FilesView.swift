import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// The PC's folders. A tap brings a file here and opens it.
struct FilesView: View {
    @ObservedObject var model: Model
    let path: String, title: String
    @State private var items: [FileItem]?
    @State private var problem = ""
    @State private var text = ""
    @State private var photos: [PhotosPickerItem] = []
    @State private var picksPhotos = false
    @State private var picksFiles = false
    @State private var wanted: String?
    @State private var shown: URL?
    private var list: [FileItem] { let l = items ?? []; return text.isEmpty ? l : l.filter { $0.name.localizedCaseInsensitiveContains(text) } }

    var body: some View {
        List {
            if !model.transfers.isEmpty { Section { ForEach(model.transfers.reversed()) { TransferRow(model: model, item: $0, shown: $shown) } } header: { HStack { Text("Transfers"); Spacer(); if model.transfers.contains(where: { !$0.open }) { Button("Clear") { model.files.clear() }.font(.footnote).textCase(nil) } } }.listRowBackground(Look.raised).listRowSeparatorTint(Look.line) }
            Section { ForEach(list) { f in
                if f.kind == .file { Button { wanted = f.path; model.files.get(f) } label: { FileRow(f: f) }.accessibilityHint("Brings it to this iPhone and opens it") }
                else { NavigationLink { FilesView(model: model, path: f.path, title: f.name) } label: { FileRow(f: f) } }
            } }.listRowBackground(Look.raised).listRowSeparatorTint(Look.line)
        }
        .overlay {
            if items == nil { if problem.isEmpty { ProgressView().tint(.white) } else { Nothing(icon: "exclamationmark.triangle", text: problem) } }
            else if list.isEmpty, model.transfers.isEmpty { Nothing(icon: "folder", text: text.isEmpty ? "This folder is empty." : "Nothing here is called that.") }
        }
        .scrollContentBackground(.hidden).background(Look.back.ignoresSafeArea())
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, prompt: "Search this folder")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Menu {
            Button("Photos and videos", systemImage: "photo.on.rectangle") { picksPhotos = true }
            Button("Files", systemImage: "doc") { picksFiles = true }
        } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Send to the PC").accessibilityIdentifier("send") } }
        .photosPicker(isPresented: $picksPhotos, selection: $photos, maxSelectionCount: 50, preferredItemEncoding: .current)
        .onChange(of: photos) { _, l in guard !l.isEmpty else { return }; photos = []; send(l) }
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in if case .success(let l) = r { send(l) } }
        .quickLookPreview($shown)
        .onAppear(perform: load).refreshable { load() }
        .onChange(of: model.transfers) { was, now in
            for i in now where i.state == .done && was.first(where: { $0.id == i.id })?.state != .done { if i.incoming, i.path == wanted { wanted = nil; shown = i.file } else if !i.incoming { load() } }
        }
        .onChange(of: model.state) { _, s in if s == .connected { load() } }
    }

    private func load() { model.list(path) { l, why in if let l { items = l; problem = "" } else if items == nil { problem = why.isEmpty ? "The PC didn't answer" : why } } }

    private static func own(_ name: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name) }
    private func send(_ l: [PhotosPickerItem]) {
        let m = model, to = path
        m.say(l.count == 1 ? "Getting it ready" : "Getting \(l.count) ready")
        Task { for p in l { if let f = try? await p.loadTransferable(type: Picked.self) { m.files.put(f.url, name: f.name, to: to) } else { await MainActor.run { m.say("iOS didn't hand over one of them") } } } }
    }
    private func send(_ l: [URL]) {
        let m = model, to = path
        DispatchQueue.global(qos: .userInitiated).async {
            for u in l {
                let open = u.startAccessingSecurityScopedResource(); defer { if open { u.stopAccessingSecurityScopedResource() } }
                let c = FilesView.own("file")
                do { try FileManager.default.copyItem(at: u, to: c); m.files.put(c, name: u.lastPathComponent, to: to) } catch { DispatchQueue.main.async { m.say("\(u.lastPathComponent) couldn't be read") } }
            }
        }
    }
    struct Picked: Transferable {
        let url: URL, name: String
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { try Picked(copy: $0.file) }
            FileRepresentation(importedContentType: .image) { try Picked(copy: $0.file) }
        }
        init(copy f: URL) throws { name = f.lastPathComponent; url = FilesView.own("photo"); try FileManager.default.copyItem(at: f, to: url) }
    }
}

struct FileRow: View {
    let f: FileItem
    private var icon: String {
        switch f.kind { case .folder: return "folder.fill"; case .drive: return "internaldrive.fill"; case .file: break }
        switch f.ending {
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
        case .file: return f.size.formatted(.byteCount(style: .file)) + (f.time == 0 ? "" : ", " + Date(timeIntervalSince1970: Double(f.time)).formatted(date: .abbreviated, time: .omitted))
        }
    }
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 19)).foregroundStyle(f.kind == .file ? Look.quiet : Look.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) { Text(f.name).foregroundStyle(Look.text).lineLimit(2); if !note.isEmpty { Text(note).font(.caption).foregroundStyle(Look.quiet) } }
            Spacer(minLength: 0)
        }.frame(minHeight: 40).contentShape(Rectangle())
    }
}

struct TransferRow: View {
    @ObservedObject var model: Model
    let item: Transfers.Item
    @Binding var shown: URL?
    private var note: String {
        switch item.state {
        case .waiting: return "Waiting"
        case .running: return (item.incoming ? "Getting it, " : "Sending, ") + item.done.formatted(.byteCount(style: .file)) + (item.size > 0 ? " of " + item.size.formatted(.byteCount(style: .file)) : "")
        case .paused: return "Goes on when the PC is there again"
        case .done: return item.incoming ? "On this iPhone" : "On the PC"
        case .failed(let w): return w
        }
    }
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.incoming ? "arrow.down.circle" : "arrow.up.circle").font(.system(size: 20)).foregroundStyle(item.state == .done ? Look.accent : Look.quiet).frame(width: 28)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.saved.isEmpty ? item.name : item.saved).lineLimit(1)
                if item.state == .running, item.size > 0 { ProgressView(value: Double(item.done), total: Double(max(item.size, item.done))).tint(Look.accent) }
                Text(note).font(.caption.monospacedDigit()).foregroundStyle(Look.quiet)
            }
            Spacer(minLength: 0)
            if case .failed = item.state { Button("Retry") { model.files.again(item.id) }.font(.subheadline) }
            if item.open { Button { model.files.cancel(item.id) } label: { Image(systemName: "xmark").frame(width: 36, height: 36) }.foregroundStyle(Look.quiet).accessibilityLabel("Cancel") }
            else if item.incoming, item.state == .done, let f = item.file { ShareLink(item: f) { Image(systemName: "square.and.arrow.up").frame(width: 36, height: 36) }.accessibilityLabel("Save or share") }
        }
        .buttonStyle(.borderless).contentShape(Rectangle())
        .onTapGesture { if item.incoming, item.state == .done { shown = item.file } }
    }
}

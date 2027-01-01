// Files between the PC and the phone. Each side can stop and go on later: the phone says how much it has, and what the PC
// gets stays beside its place under another name until it is whole.
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace Reach {
  sealed class Files {
    const int Piece = 32 << 10, Ahead = 24;             // so much is on its way at most: 768 KB
    readonly Action<byte[], int> send; readonly string only;
    sealed class Going { public uint Id; public volatile bool Stop; }
    sealed class Coming { public uint Id; public FileStream File; public long Size, At; public string Part, Name, Folder; }
    readonly Dictionary<uint, Going> going = new Dictionary<uint, Going>();
    readonly Dictionary<uint, Coming> coming = new Dictionary<uint, Coming>();
    Semaphore room = new Semaphore(Ahead, 1 << 20);

    public Files(Action<byte[], int> send, string only) { this.send = send; this.only = only; }

    public void Here() { lock (going) room = new Semaphore(Ahead, 1 << 20); }
    public void Credit() { Semaphore s; lock (going) s = room; s.Release(); }
    public void Gone() {
      lock (going) { foreach (var g in going.Values) g.Stop = true; going.Clear(); }
      lock (coming) { foreach (var c in coming.Values) c.File.Dispose(); coming.Clear(); }
    }

    [DllImport("shell32.dll")] static extern int SHGetKnownFolderPath(ref Guid id, int flags, IntPtr token, out IntPtr path);
    public static string Known(string id) {
      var g = new Guid(id); IntPtr p;
      if (SHGetKnownFolderPath(ref g, 0, IntPtr.Zero, out p) != 0) return null;
      try { return Marshal.PtrToStringUni(p); } finally { Marshal.FreeCoTaskMem(p); }
    }
    public static string Downloads { get { return Known("374DE290-123F-4565-9164-39C4925E467B"); } }

    string Real(string p) {
      var f = Path.GetFullPath(p);
      if (only != null && f != only && !f.StartsWith(only + "\\", StringComparison.OrdinalIgnoreCase)) throw new UnauthorizedAccessException();
      return f;
    }
    static uint When(DateTime t) { return t.Year < 1971 || t.Year > 2100 ? 0 : (uint)(t - new DateTime(1970, 1, 1)).TotalSeconds; }

    // u8 kind (0 file, 1 folder, 2 drive), name, path only at the top, u64 size, u32 time
    public byte[] List(string path) {
      var w = new Writer(); var all = new List<byte[]>();
      if (path == "") {
        if (only != null) all.Add(new Writer().U8(1).Str("Test").Str(only).U64(0).U32(0).Done());
        else {
          string[] names = { "Desktop", "B4BFCC3A-DB2C-424C-B029-7FE99A87C641", "Downloads", "374DE290-123F-4565-9164-39C4925E467B", "Documents", "FDD39AD0-238F-46AF-ADB4-6C85480369C7",
            "Pictures", "33E28130-4E1E-4676-835A-98395C3BC3BB", "Videos", "18989B1D-99B5-455B-841C-AB7C74E4DDFC", "Music", "4BD8D571-6D19-48D3-BE97-422220080E43" };
          for (int i = 0; i < names.Length; i += 2) { var p = Known(names[i + 1]); if (p != null && Directory.Exists(p)) all.Add(new Writer().U8(1).Str(names[i]).Str(p).U64(0).U32(0).Done()); }
          foreach (var d in DriveInfo.GetDrives()) try {
            if (!d.IsReady) continue;
            all.Add(new Writer().U8(2).Str((d.VolumeLabel == "" ? "Drive" : d.VolumeLabel) + " (" + d.Name.Substring(0, 2) + ")").Str(d.Name).U64(d.AvailableFreeSpace).U32(0).Done());
          } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
      } else {
        var dir = new DirectoryInfo(Real(path));
        var items = new List<FileSystemInfo>();
        foreach (var x in dir.EnumerateFileSystemInfos()) { if ((x.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0 || x.Name.EndsWith(Half)) continue; items.Add(x); if (items.Count >= 5000) break; }
        items.Sort((a, b) => { bool p = a is DirectoryInfo, q = b is DirectoryInfo; return p != q ? (p ? -1 : 1) : StrCmpLogicalW(a.Name, b.Name); });
        foreach (var x in items) { var f = x as FileInfo; all.Add(new Writer().U8(f == null ? 1 : 0).Str(x.Name).Str("").U64(f == null ? 0 : f.Length).U32(When(x.LastWriteTimeUtc)).Done()); }
      }
      w.U16(all.Count); foreach (var x in all) w.Raw(x);
      return w.Done();
    }
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)] static extern int StrCmpLogicalW(string a, string b);

    // To the phone. u32 number, path, u64 from where on, u64 size and u32 time it had then (0: starts anew)
    public byte[] Get(Reader r) {
      uint id = r.U32(); var path = Real(r.Str()); long at = r.U64(), size = r.U64(); uint time = r.U32();
      if (r.Bad) throw new IOException("The request was cut off");
      var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 16, FileOptions.SequentialScan);
      uint now = When(File.GetLastWriteTimeUtc(path));
      if (at > f.Length || at > 0 && (size != f.Length || time != now)) at = 0;       // it changed meanwhile
      var g = new Going(); g.Id = id; Semaphore s;
      lock (going) { Going old; if (going.TryGetValue(id, out old)) old.Stop = true; going[id] = g; s = room; }
      long all = f.Length;
      var t = new Thread(() => Push(g, f, at, all, s)); t.IsBackground = true; t.Name = "file"; t.Start();
      return new Writer().U64(all).U32(now).U64(at).Done();
    }
    void Push(Going g, FileStream f, long at, long size, Semaphore s) {
      try {
        using (f) {
          f.Position = at; var b = new byte[Piece];
          while (at < size && !g.Stop) {
            while (!s.WaitOne(500)) if (g.Stop) return;
            if (g.Stop) { s.Release(); return; }
            int n = f.Read(b, 0, (int)Math.Min(Piece, size - at));
            if (n <= 0) throw new IOException("The file became shorter");
            send(new Writer(Say.Chunk).U32(g.Id).U64(at).Raw(Bytes.Slice(b, 0, n)).Done(), Way.Bulk);
            at += n;
          }
        }
      } catch (IOException e) { if (!g.Stop) send(new Writer(Say.Done).U32(g.Id).U8(0).Str(e.Message).Done(), Way.Bulk); }
      finally { lock (going) { Going x; if (going.TryGetValue(g.Id, out x) && x == g) going.Remove(g.Id); } }
    }

    const string Half = ".reach-part";
    // From the phone. u32 number, folder ("" is Downloads), name, u64 size, a token that is the same when it goes on later
    public byte[] Put(Reader r) {
      uint id = r.U32(); var folder = r.Str(); var name = Clean(r.Str()); long size = r.U64(); var token = r.Str();
      if (r.Bad || size < 0) throw new IOException("The request was cut off");
      folder = Real(folder == "" ? only ?? Downloads : folder);
      foreach (char c in token) if (!char.IsLetterOrDigit(c)) throw new IOException("The request makes no sense");
      var c0 = new Coming(); c0.Id = id; c0.Size = size; c0.Name = name; c0.Folder = folder; c0.Part = Path.Combine(folder, token + Half);
      lock (coming) { Coming old; if (coming.TryGetValue(id, out old)) { old.File.Dispose(); coming.Remove(id); } }
      try { foreach (var x in Directory.GetFiles(folder, "*" + Half)) if (x != c0.Part && DateTime.UtcNow - File.GetLastWriteTimeUtc(x) > TimeSpan.FromDays(7)) File.Delete(x); } catch (IOException) { }   // nobody came back for those
      long free = long.MaxValue; try { free = new DriveInfo(Path.GetPathRoot(folder)).AvailableFreeSpace; } catch (ArgumentException) { }
      c0.File = new FileStream(c0.Part, FileMode.OpenOrCreate, FileAccess.Write, FileShare.Read);
      c0.At = c0.File.Length; if (c0.At > size) { c0.File.SetLength(0); c0.At = 0; }
      if (size - c0.At > free) { c0.File.Dispose(); File.Delete(c0.Part); throw new IOException("There isn't enough room on that drive"); }
      c0.File.Position = c0.At;
      long at = c0.At;
      if (at == size) ThreadPool.QueueUserWorkItem(_ => Whole(c0)); else lock (coming) coming[id] = c0;
      return new Writer().U64(at).Done();
    }
    public static string Clean(string s) {
      var b = new StringBuilder(); var no = Path.GetInvalidFileNameChars();
      foreach (char c in s ?? "") b.Append(Array.IndexOf(no, c) >= 0 ? '_' : c);
      var n = b.ToString().Trim().TrimEnd('.', ' ');
      if (n.Length > 150) { var e = Path.GetExtension(n); if (e.Length > 20) e = ""; n = n.Substring(0, 150 - e.Length) + e; }
      var stem = n.Split('.')[0].ToUpperInvariant();      // names Windows keeps for devices
      if (stem == "CON" || stem == "PRN" || stem == "AUX" || stem == "NUL" || stem.Length == 4 && (stem.StartsWith("COM") || stem.StartsWith("LPT")) && char.IsDigit(stem[3])) n = "_" + n;
      return n == "" ? "File" : n;
    }
    public void Chunk(Reader r) {
      uint id = r.U32(); long at = r.U64(); var d = r.Rest(); Coming c;
      lock (coming) if (!coming.TryGetValue(id, out c)) return;
      if (r.Bad || at != c.At || at + d.Length > c.Size) return;
      try { c.File.Write(d, 0, d.Length); c.At += d.Length; }
      catch (IOException e) { Fail(c, e.Message); return; }
      catch (ObjectDisposedException) { return; }
      if (c.At == c.Size) { lock (coming) coming.Remove(id); Whole(c); }
    }
    void Fail(Coming c, string why) { lock (coming) coming.Remove(c.Id); try { c.File.Dispose(); File.Delete(c.Part); } catch (IOException) { } send(new Writer(Say.Done).U32(c.Id).U8(0).Str(why).Done(), Way.Sure); }
    void Whole(Coming c) {
      try {
        c.File.Dispose();
        string stem = Path.GetFileNameWithoutExtension(c.Name), ext = Path.GetExtension(c.Name), to = Path.Combine(c.Folder, c.Name);
        for (int i = 2; ; i++) {          // never over another file
          try { File.Move(c.Part, to); break; } catch (IOException) { if (!File.Exists(to) && !Directory.Exists(to) || i > 999) throw; }
          to = Path.Combine(c.Folder, stem + " (" + i + ")" + ext);
        }
        send(new Writer(Say.Done).U32(c.Id).U8(1).Str(Path.GetFileName(to)).Done(), Way.Sure);
      } catch (Exception e) { send(new Writer(Say.Done).U32(c.Id).U8(0).Str(e.Message).Done(), Way.Sure); }
    }
    public void Stop(uint id) {
      lock (going) { Going g; if (going.TryGetValue(id, out g)) { g.Stop = true; going.Remove(id); } }
      Coming c; lock (coming) { if (!coming.TryGetValue(id, out c)) return; coming.Remove(id); }
      try { c.File.Dispose(); File.Delete(c.Part); } catch (IOException) { }
    }
  }
}

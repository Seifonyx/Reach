// What stays on this PC: its key and the paired phones, readable by this Windows user only, and the log.
using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;

namespace Reach {
  sealed class Device { public byte[] Public; public string Name; public DateTime Since; }

  sealed class Store {
    public readonly Key Me;
    readonly string file;
    readonly List<Device> devices = new List<Device>();
    public static string Folder { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".reach"); } }

    public Store(string folder) {
      Directory.CreateDirectory(folder);
      file = Path.Combine(folder, "keys.dat");
      if (File.Exists(file)) {
        // A file that can't be read is an error to show, never a reason to start over and lose the pairings.
        var d = ProtectedData.Unprotect(File.ReadAllBytes(file), null, DataProtectionScope.CurrentUser);
        var r = new Reader(d, 0);
        if (r.U8() != 1) throw new InvalidDataException("keys.dat");
        Me = Key.Load(r.Raw(96));
        int n = r.U16();
        for (int i = 0; i < n; i++) {
          var x = new Device(); x.Public = r.Raw(64); x.Name = r.Str();
          x.Since = new DateTime((long)r.U32() << 32 | r.U32(), DateTimeKind.Utc);
          if (!r.Bad) devices.Add(x);
        }
      } else { Me = Key.Make(); Save(); }
    }

    public List<Device> Devices { get { lock (devices) return new List<Device>(devices); } }
    public Device Find(byte[] pub) { lock (devices) return devices.Find(d => Crypt.Same(d.Public, pub)); }
    public void Add(byte[] pub, string name) {
      lock (devices) {
        devices.RemoveAll(d => Crypt.Same(d.Public, pub));
        var x = new Device(); x.Public = pub; x.Name = name; x.Since = DateTime.UtcNow;
        devices.Add(x);
        Save();
      }
    }
    public void Remove(Device d) { lock (devices) { devices.Remove(d); Save(); } }

    void Save() {
      var w = new Writer().U8(1).Raw(Me.Save()).U16(devices.Count);
      foreach (var d in devices) { long t = d.Since.Ticks; w.Raw(d.Public).Str(d.Name).U32((uint)(t >> 32)).U32((uint)t); }
      var tmp = file + ".new";
      File.WriteAllBytes(tmp, ProtectedData.Protect(w.Done(), null, DataProtectionScope.CurrentUser));
      if (File.Exists(file)) File.Replace(tmp, file, null); else File.Move(tmp, file);
    }
  }

  // Times, numbers and faults. Never what was typed, copied or shown, and no addresses.
  static class Log {
    public static string File = null;
    static readonly object gate = new object();
    public static void Write(string s) {
      lock (gate) {
        var line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff ") + s;
        if (File == null) { Console.WriteLine(line); return; }
        try {
          var f = new FileInfo(File);
          if (f.Exists && f.Length > 2000000) { System.IO.File.Delete(File + ".old"); f.MoveTo(File + ".old"); }
          System.IO.File.AppendAllText(File, line + "\r\n");
        } catch (IOException) { } catch (UnauthorizedAccessException) { }
      }
    }
    public static string Plain(string s) {
      var b = new StringBuilder();
      foreach (char c in s) if (b.Length < 300) b.Append(c < ' ' || c == 127 ? ' ' : c);
      return b.ToString();
    }
  }
}

// The apps of the Start menu and the desktop, and the windows that are open.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace Reach {
  sealed class Apps : IDisposable {
    sealed class App { public string Id, Name; }
    readonly Thread thread; readonly Queue<Action> work = new Queue<Action>(); volatile bool running = true;
    List<App> known = new List<App>(); long knownAt = -1000000;
    static readonly Regex No = new Regex(@"uninstall|readme|read me|\bhelp\b|website|web site|documentation|\bmanual\b|release notes|licen[sc]e|what's new|\bFAQ", RegexOptions.IgnoreCase);

    // Windows' shell wants one thread of its own kind.
    public Apps() { thread = new Thread(Run); thread.SetApartmentState(ApartmentState.STA); thread.IsBackground = true; thread.Name = "apps"; thread.Start(); }
    void Run() { while (running) { Action a = null; lock (work) { if (work.Count == 0) Monitor.Wait(work, 1000); if (work.Count > 0) a = work.Dequeue(); } if (a != null) a(); } }
    T There<T>(Func<T> f) {
      T r = default(T); Exception x = null;
      using (var done = new ManualResetEvent(false)) {
        lock (work) { work.Enqueue(() => { try { r = f(); } catch (Exception e) { x = e; } done.Set(); }); Monitor.Pulse(work); }
        done.WaitOne();
      }
      if (x != null) throw new InvalidOperationException(x.GetType().Name);
      return r;
    }
    public void Dispose() { running = false; lock (work) Monitor.Pulse(work); }

    List<App> Look() {
      if (Clock.Ms - knownAt < 60000) return known;
      var l = new List<App>(); var names = new HashSet<string>(StringComparer.CurrentCultureIgnoreCase);
      dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
      foreach (dynamic i in shell.NameSpace("shell:AppsFolder").Items()) {
        string name = i.Name, path = i.Path;
        if (No.IsMatch(name) || Regex.IsMatch(path, @"^https?:|\.(url|chm|txt|html?|pdf|rtf)$", RegexOptions.IgnoreCase) || !names.Add(name)) continue;
        var a = new App(); a.Id = "a:" + path; a.Name = name; l.Add(a);
      }
      // Games often put themselves only on the desktop.
      foreach (var dir in new[] { Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory) }) {
        if (dir == "" || !Directory.Exists(dir)) continue;
        foreach (var f in Directory.GetFiles(dir)) {
          var e = Path.GetExtension(f).ToLowerInvariant(); var name = Path.GetFileNameWithoutExtension(f);
          if (e != ".lnk" && e != ".url" || No.IsMatch(name) || !names.Add(name)) continue;
          if (e == ".url" && Regex.IsMatch(File.ReadAllText(f), @"^URL=(https?|file):", RegexOptions.Multiline | RegexOptions.IgnoreCase)) continue;
          var a = new App(); a.Id = "d:" + f; a.Name = name; l.Add(a);
        }
      }
      l.Sort((a, b) => string.Compare(a.Name, b.Name, StringComparison.CurrentCultureIgnoreCase));
      known = l; knownAt = Clock.Ms;
      return l;
    }
    public byte[] List() {
      var l = There(Look); var w = new Writer().U16(l.Count);
      foreach (var a in l) w.Str(a.Id).Str(a.Name);
      return w.Done();
    }
    public int Count { get { return There(Look).Count; } }

    public byte[] Icon(string id) {
      return There(() => {
        if (!Look().Exists(a => a.Id == id)) return null;
        return Shell.Picture(id.StartsWith("a:") ? "shell:AppsFolder\\" + id.Substring(2) : id.Substring(2), 96);
      });
    }
    public bool Start(string id) {
      return There(() => {
        if (!Look().Exists(a => a.Id == id)) return false;
        var i = id.StartsWith("a:") ? new ProcessStartInfo("explorer.exe", "\"shell:AppsFolder\\" + id.Substring(2) + "\"") : new ProcessStartInfo(id.Substring(2));
        i.UseShellExecute = true;
        using (var p = Process.Start(i)) { }
        return true;
      });
    }
  }

  static class Shell {
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IImages { [PreserveSig] int GetImage(long size, int flags, out IntPtr bitmap); }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)] static extern void SHCreateItemFromParsingName(string name, IntPtr ctx, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out object o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
    [DllImport("gdi32.dll")] static extern int GetDIBits(IntPtr dc, IntPtr bmp, int start, int lines, byte[] bits, byte[] info, int usage);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);

    // The icon as PNG, with its see-through parts.
    public static byte[] Picture(string name, int size) {
      object o; var iid = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"); IntPtr h;
      SHCreateItemFromParsingName(name, IntPtr.Zero, ref iid, out o);
      int hr = ((IImages)o).GetImage((long)size << 32 | (uint)size, 4, out h);
      Marshal.ReleaseComObject(o);
      if (hr < 0) return null;
      try {
        var info = new byte[1100]; info[0] = 40;
        var dc = GetDC(IntPtr.Zero);
        try {
          if (GetDIBits(dc, h, 0, 0, null, info, 0) == 0) return null;
          int w = BitConverter.ToInt32(info, 4), t = Math.Abs(BitConverter.ToInt32(info, 8));
          if (w <= 0 || t <= 0 || w > 1024 || t > 1024) return null;
          Buffer.BlockCopy(BitConverter.GetBytes(-t), 0, info, 8, 4); info[14] = 32; info[15] = 0; for (int i = 16; i < 40; i++) info[i] = 0;
          var px = new byte[w * t * 4];
          if (GetDIBits(dc, h, 0, t, px, info, 0) == 0) return null;
          bool any = false; for (int i = 3; i < px.Length && !any; i += 4) any = px[i] != 0;
          if (!any) for (int i = 3; i < px.Length; i += 4) px[i] = 255;
          using (var b = new Bitmap(w, t, PixelFormat.Format32bppPArgb)) {
            var d = b.LockBits(new Rectangle(0, 0, w, t), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
            for (int y = 0; y < t; y++) Marshal.Copy(px, y * w * 4, d.Scan0 + y * d.Stride, w * 4);
            b.UnlockBits(d);
            return Png(b);
          }
        } finally { ReleaseDC(IntPtr.Zero, dc); }
      } finally { DeleteObject(h); }
    }
    public static byte[] Png(Image b) { using (var m = new MemoryStream()) { b.Save(m, ImageFormat.Png); return m.ToArray(); } }
  }

  static class Windows_ {
    delegate bool Each(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, int c);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] static extern void SwitchToThisWindow(IntPtr h, bool alt);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int c);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(int a, int b, bool on);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, int m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, int m, IntPtr w, IntPtr l, int f, int ms, out IntPtr r);
    [DllImport("user32.dll", EntryPoint = "GetClassLongPtrW")] static extern IntPtr GetClassLongPtr(IntPtr h, int i);
    [DllImport("kernel32.dll")] static extern int GetCurrentThreadId();
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(int a, bool i, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int f, StringBuilder b, ref int n);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int n);

    static string Title(IntPtr h) { var b = new StringBuilder(300); GetWindowText(h, b, 300); return b.ToString(); }
    // The windows Alt+Tab shows.
    static bool Counts(IntPtr h) {
      if (!IsWindowVisible(h)) return false;
      int x = GetWindowLong(h, -20), cloak;
      if ((x & 0x80) != 0 || (x & 0x08000000) != 0 || GetWindow(h, 4) != IntPtr.Zero && (x & 0x40000) == 0) return false;
      if (DwmGetWindowAttribute(h, 14, out cloak, 4) == 0 && cloak != 0) return false;
      return Title(h) != "";
    }
    static List<IntPtr> All() { var l = new List<IntPtr>(); EnumWindows((h, p) => { if (Counts(h)) l.Add(h); return true; }, IntPtr.Zero); return l; }
    static string Image_(IntPtr h) {
      int pid; GetWindowThreadProcessId(h, out pid);
      var p = OpenProcess(0x1000, false, pid); if (p == IntPtr.Zero) return null;
      try { var b = new StringBuilder(1000); int n = b.Capacity; return QueryFullProcessImageName(p, 0, b, ref n) ? b.ToString() : null; } finally { CloseHandle(p); }
    }
    static string App(IntPtr h) {
      var f = Image_(h); if (f == null) return "";
      if (f.EndsWith("ApplicationFrameHost.exe", StringComparison.OrdinalIgnoreCase)) return "";
      try { var d = FileVersionInfo.GetVersionInfo(f).FileDescription; if (!string.IsNullOrWhiteSpace(d)) return d.Trim(); } catch (FileNotFoundException) { }
      return Path.GetFileNameWithoutExtension(f);
    }
    // u32 window, u8 (1 in front, 2 minimized), title, app
    public static byte[] List() {
      var l = All(); var front = GetForegroundWindow(); var w = new Writer().U16(l.Count);
      foreach (var h in l) w.U32((uint)h.ToInt64()).U8((h == front ? 1 : 0) | (IsIconic(h) ? 2 : 0)).Str(Title(h)).Str(App(h));
      return w.Done();
    }
    public static string Front() { var h = GetForegroundWindow(); return h != IntPtr.Zero && Counts(h) ? Title(h) : ""; }

    public static byte[] Icon(uint id) {
      var h = (IntPtr)id; if (!IsWindow(h)) return null;
      IntPtr i = IntPtr.Zero;
      foreach (int k in new[] { 1, 2, 0 }) { if (SendMessageTimeout(h, 0x7f, (IntPtr)k, IntPtr.Zero, 2, 200, out i) == IntPtr.Zero) i = IntPtr.Zero; if (i != IntPtr.Zero) break; }
      if (i == IntPtr.Zero) i = GetClassLongPtr(h, -14);
      if (i != IntPtr.Zero) try { using (var c = System.Drawing.Icon.FromHandle(i)) using (var b = c.ToBitmap()) return Shell.Png(b); } catch (ArgumentException) { } catch (ExternalException) { }
      var f = Image_(h); if (f == null) return null;
      try { using (var c = System.Drawing.Icon.ExtractAssociatedIcon(f)) using (var b = c.ToBitmap()) return Shell.Png(b); } catch (Exception) { return null; }
    }

    // Windows lets only the program in front put another one there, so this goes through the one in front.
    public static bool Show(uint id) {
      Input.Follow();
      var h = (IntPtr)id; if (!IsWindow(h)) return false;
      if (IsIconic(h)) ShowWindowAsync(h, 9);
      int pid, me = GetCurrentThreadId(), other = GetWindowThreadProcessId(GetForegroundWindow(), out pid);
      bool tied = other != 0 && other != me && AttachThreadInput(me, other, true);
      BringWindowToTop(h); SetForegroundWindow(h);
      if (tied) AttachThreadInput(me, other, false);
      if (GetForegroundWindow() != h) SwitchToThisWindow(h, true);
      return true;
    }
    public static bool Close(uint id) { Input.Follow(); var h = (IntPtr)id; return IsWindow(h) && PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero); }

    // For a program of the person the sign-in and lock screen is out of reach: that is how it shows.
    public static bool Locked() { return Input.Desktop() == null; }
  }
}

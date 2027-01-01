// What the phone can do besides the screen: files, apps, windows, clipboard, sound, volume. It runs with the rights of the
// person who is signed in, never with more, also when the rest of Reach runs as a part of Windows.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace Reach {
  static class Way { public const int Sure = 0, Bulk = 1, Loose = 2; }

  interface IDesk {
    bool There { get; }            // false while nobody is signed in
    void From(byte[] message);     // a message of the phone
    void Phone(bool on);
    void Credit();                 // one large message has arrived at the phone
  }

  sealed class Desk : IDesk, IDisposable {
    readonly Action<byte[], int> send;
    readonly Files files; readonly Apps apps; readonly Clip clip; readonly Sound sound;
    readonly bool safe;
    readonly Timer timer;
    volatile bool on; bool share, hear;
    public bool There { get { return true; } }

    // safe: tests. Only one folder can be seen, and nothing on this PC changes.
    public Desk(Action<byte[], int> send, string only = null) {
      this.send = send; safe = only != null;
      files = new Files(send, only);
      apps = new Apps();
      if (!safe) { clip = new Clip((m, w) => { if (on && share) send(m, w); }); }
      sound = new Sound(m => send(m, Way.Loose), safe);
      timer = new Timer(_ => { if (on) Status(false); }, null, 2000, 2000);
    }

    public void Phone(bool now) {
      on = now;
      if (!now) { share = hear = false; sound.Set(0); files.Gone(); } else { files.Gone(); files.Here(); Status(true); }
    }
    public void Credit() { files.Credit(); }

    void Answer(int id, byte[] body, int way = Way.Sure) { send(Bytes.Join(new Writer(Say.Answer).U16(id).U8(0).Done(), body), way); }
    void No(int id, string why) { send(new Writer(Say.Answer).U16(id).U8(1).Str(why).Done(), Way.Sure); }

    public void From(byte[] m) {
      var r = new Reader(m, 1);
      switch (m[0]) {
        case Say.Wish: { int f = r.U8(); hear = (f & 1) != 0; share = (f & 2) != 0; sound.Set(!hear ? 0 : (f & 4) != 0 ? 2 : 1); break; }
        case Say.Clip: if (clip != null) clip.Put(r.U8(), r.Rest()); break;
        case Say.Chunk: files.Chunk(r); break;
        case Say.Ask: {
          int id = r.U16(), what = r.U8();
          ThreadPool.QueueUserWorkItem(_ => {
            try { Ask(id, what, r); }
            catch (UnauthorizedAccessException) { No(id, "Windows doesn't allow that"); }
            catch (System.IO.DirectoryNotFoundException) { No(id, "That folder isn't there any more"); }
            catch (System.IO.FileNotFoundException) { No(id, "That file isn't there any more"); }
            catch (System.IO.IOException e) { No(id, e.Message); }
            catch (Exception e) { Log.Write("request " + what + ": " + e.GetType().Name); No(id, "The PC couldn't do that"); }
          });
          break;
        }
      }
    }

    void Ask(int id, int what, Reader r) {
      switch (what) {
        case Ask_.Volume: { int v = r.U8(), mute = r.U8(); if (!safe) { if (v <= 100) Volume.Set(v); if (mute < 2) Volume.Mute(mute == 1); } Answer(id, new byte[0]); Status(true); break; }
        case Ask_.Power: {
          int p = r.U8(); string why = null;
          if (safe || Power.Do(p, out why)) Answer(id, new byte[0]); else No(id, why);
          break;
        }
        case Ask_.Apps: Answer(id, apps.List(), Way.Bulk); break;
        case Ask_.AppIcon: { var i = apps.Icon(r.Str()); if (i == null) No(id, ""); else Answer(id, i, Way.Bulk); break; }
        case Ask_.AppStart: { string n = r.Str(); if (safe || apps.Start(n)) Answer(id, new byte[0]); else No(id, "That app isn't on the PC any more"); break; }
        case Ask_.Windows: Answer(id, Windows_.List()); break;
        case Ask_.WindowIcon: { var i = Windows_.Icon(r.U32()); if (i == null) No(id, ""); else Answer(id, i, Way.Bulk); break; }
        case Ask_.WindowShow: case Ask_.WindowClose: Answer(id, new byte[0]); break;
        case Ask_.Files: Answer(id, files.List(r.Str()), Way.Bulk); break;
        case Ask_.Get: Answer(id, files.Get(r)); break;
        case Ask_.Stop: files.Stop(r.U32()); Answer(id, new byte[0]); break;
        case Ask_.Put: Answer(id, files.Put(r)); break;
        case Ask_.Clip: if (clip != null) clip.Get((m, w) => send(m, w), () => No(id, "The PC's clipboard has no text or picture"), () => Answer(id, new byte[0])); else No(id, "Nothing there"); break;
        case Ask_.Status: Status(true); Answer(id, new byte[0]); break;
        default: No(id, "This PC's Reach is older than the phone's"); break;
      }
    }

    // What the phone's first page shows. Sent when it changed.
    byte[] said;
    void Status(bool anyway) {
      try {
        var p = new PowerState(); GetSystemPowerStatus(out p);
        bool muted = false; int volume = 255;
        if (!safe) volume = Volume.Get(out muted);
        bool battery = (p.Flag & 128) == 0 && p.Percent <= 100;
        var m = new Writer(Say.Status).U8((battery ? 1 : 0) | (p.Line == 1 ? 2 : 0) | (muted ? 4 : 0) | (Windows_.Locked() ? 8 : 0)).U8(battery ? p.Percent : 0).U8(volume)
          .Str(Program_.Version).Str(safe ? "Test" : Windows_.Front()).Done();
        lock (files) { if (!anyway && said != null && Crypt.Same(said, m)) return; said = m; }
        send(m, Way.Sure);
      } catch (Exception e) { if (anyway) Log.Write("status: " + e.GetType().Name); }
    }
    [StructLayout(LayoutKind.Sequential)] struct PowerState { public byte Line, Flag, Percent, Saver; public int Left, Full; }
    [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out PowerState p);

    public void Dispose() { on = false; timer.Dispose(); sound.Dispose(); files.Gone(); if (clip != null) clip.Dispose(); apps.Dispose(); }
  }

  static class Program_ { public const string Version = "1.0.0"; }

  static class Power {
    [DllImport("user32.dll")] static extern bool LockWorkStation();
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, int m, IntPtr w, IntPtr l);
    [DllImport("powrprof.dll", SetLastError = true)] static extern bool SetSuspendState(bool hibernate, bool force, bool noWake);
    [DllImport("powrprof.dll")] static extern int CallNtPowerInformation(int level, IntPtr i, int il, byte[] o, int ol);
    // Laptops like the owner's have no old kind of sleep: for them "sleep" is the screen going off with nobody keeping the PC awake.
    static bool Modern() { var b = new byte[76]; return CallNtPowerInformation(4, IntPtr.Zero, 0, b, b.Length) == 0 && b[20] != 0; }
    static void ScreenOff() { PostMessage((IntPtr)0xffff, 0x112, (IntPtr)0xf170, (IntPtr)2); }

    public static Action BeforeSleep = null;      // nobody may hold the PC awake then
    public static bool Do(int what, out string why) {
      why = null;
      if (what == Power_.Lock) { if (LockWorkStation()) return true; why = "Windows didn't lock the PC"; return false; }
      if (what == Power_.ScreenOff) { StayAwake(); Input.Follow(); ScreenOff(); return true; }
      if (what == Power_.Sleep) {
        var b = BeforeSleep; if (b != null) b();
        lock (gate) { if (awake != null) { stop.Set(); awake = null; } }
        Thread.Sleep(300);
        if (Modern()) { Input.Follow(); ScreenOff(); return true; }
        if (SetSuspendState(false, false, false)) return true;
        why = "Windows didn't go to sleep"; return false;
      }
      if (what == Power_.Restart || what == Power_.ShutDown) {
        var i = new ProcessStartInfo(Environment.SystemDirectory + "\\shutdown.exe", (what == Power_.Restart ? "/r" : "/s /hybrid") + " /t 0");
        i.UseShellExecute = false; i.CreateNoWindow = true;
        using (var p = Process.Start(i)) { p.WaitForExit(5000); if (p.HasExited && p.ExitCode == 0) return true; }
        why = "Windows didn't take it"; return false;
      }
      why = "Unknown"; return false;
    }

    // With its screen off such a laptop would fall asleep, and then nobody could reach it. Held until the next "sleep".
    static readonly object gate = new object(); static Thread awake; static ManualResetEvent stop;
    public static void StayAwake() {
      lock (gate) {
        if (awake != null) return;
        var s = stop = new ManualResetEvent(false);
        awake = new Thread(() => { Api.SetThreadExecutionState(0x80000001); s.WaitOne(); Api.SetThreadExecutionState(0x80000000); });
        awake.IsBackground = true; awake.Name = "awake"; awake.Start();
      }
    }
  }
}

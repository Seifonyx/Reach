// What the window shows and can do, whether Reach itself runs in this program or as a part of Windows, and the line between the two.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;

namespace Reach {
  interface IReach : IDisposable {
    bool Service { get; }
    bool There { get; }                  // false while the line to the service is down
    string Connected { get; } string Code { get; } int Seconds { get; } bool Listening { get; } bool Off { get; }
    List<Device> Phones { get; } List<Visit> History { get; }
    event Action Changed;
    void Pair(); void StopPairing(); void Disconnect(); void Forget(Device d); void Switch(bool on);
  }

  // Everything in this program.
  sealed class Core : IReach {
    readonly Store store; public readonly Host Host; readonly Meet meet; readonly Desk desk; readonly string offFile;
    public event Action Changed;
    public Core(Store store, string folder, bool withDesk) {
      this.store = store; offFile = Path.Combine(folder, "off");
      Host = new Host(store, Host.Port);
      if (File.Exists(offFile)) Host.Off = true;
      Host.Ended = store.Visited;
      if (withDesk) Host.Desk = desk = new Desk(Host.ToPhone);
      meet = new Meet(Host, store);
      Host.Changed += meet.Look; Host.Changed += Raise; meet.Changed = Raise;
    }
    void Raise() { var c = Changed; if (c != null) c(); }
    public bool Service { get { return false; } }
    public bool There { get { return true; } }
    public string Connected { get { return Host.Connected; } }
    public string Code { get { return Host.PairingCode; } }
    public int Seconds { get { return Host.PairingSeconds; } }
    public bool Listening { get { return meet.Listening; } }
    public bool Off { get { return Host.Off; } }
    public List<Device> Phones { get { return store.Devices; } }
    public List<Visit> History { get { return store.History; } }
    public void Pair() { if (!Host.Off) Host.StartPairing(); }
    public void StopPairing() { Host.StopPairing(); }
    public void Disconnect() { Host.Disconnect(); }
    public void Forget(Device d) { var x = store.Find(d.Public); if (x != null) Host.Forget(x); }
    public void Switch(bool on) {
      Log.Write(on ? "turned on" : "turned off");
      try { if (on) File.Delete(offFile); else File.WriteAllText(offFile, ""); } catch (IOException) { }
      Host.Off = !on;
    }
    public void Dispose() { meet.Dispose(); Host.Dispose(); if (desk != null) desk.Dispose(); }
  }

  // Whole messages through a pipe, written by a thread of their own so nobody waits for the other side.
  sealed class Line : IDisposable {
    readonly PipeStream s; readonly Queue<byte[]> queue = new Queue<byte[]>(); volatile bool open = true;
    public readonly Action<byte, byte[]> Got;
    public bool Open { get { return open; } }
    public Line(PipeStream s, Action<byte, byte[]> got) { this.s = s; Got = got; var t = new Thread(Write); t.IsBackground = true; t.Name = "line"; t.Start(); }
    public void Send(byte kind, byte[] d) { lock (queue) { queue.Enqueue(Bytes.Join(new Writer().U32((uint)d.Length + 1).U8(kind).Done(), d)); Monitor.Pulse(queue); } }
    void Write() {
      try {
        while (open) {
          byte[] m; lock (queue) { while (queue.Count == 0 && open) Monitor.Wait(queue, 1000); if (!open) return; m = queue.Dequeue(); }
          s.Write(m, 0, m.Length);
        }
      } catch (IOException) { Dispose(); } catch (ObjectDisposedException) { Dispose(); } catch (InvalidOperationException) { Dispose(); }
    }
    bool Whole(byte[] b) { for (int at = 0; at < b.Length; ) { int n = s.Read(b, at, b.Length - at); if (n <= 0) return false; at += n; } return true; }
    public void Read() {          // until it ends
      try {
        var h = new byte[4];
        while (open && Whole(h)) {
          uint n = new Reader(h, 0).U32(); if (n < 1 || n > 16 << 20) break;
          var d = new byte[n]; if (!Whole(d)) break;
          Got(d[0], Bytes.Slice(d, 1, (int)n - 1));
        }
      } catch (IOException) { } catch (ObjectDisposedException) { } catch (InvalidOperationException) { }
      Dispose();
    }
    public void Dispose() { open = false; lock (queue) Monitor.PulseAll(queue); s.Dispose(); }
  }

  static class L { public const byte State = 1, Message = 2, Credit = 3, Phone = 4, ToPhone = 10, Pair = 20, StopPair = 21, Disconnect = 22, Forget = 23, Switch = 24; public const string Pipe = "Reach.Desk"; }

  // In the service's part: what the person's part asks for, and the phone's wishes handed on to it.
  sealed class Server : IDesk, IDisposable {
    readonly Core core; volatile Line line; volatile bool running = true, phone; readonly Timer second;
    readonly int session;
    [DllImport("kernel32.dll")] static extern bool GetNamedPipeClientProcessId(IntPtr p, out int pid);
    public Server(Core core, int session) {
      this.core = core; this.session = session;
      core.Host.Desk = this; core.Changed += Tell;
      second = new Timer(_ => { if (core.Code != null) Tell(); }, null, 1000, 1000);
      var t = new Thread(Run); t.IsBackground = true; t.Name = "person"; t.Start();
    }
    public bool There { get { return line != null; } }
    public void From(byte[] m) { var l = line; if (l != null) l.Send(L.Message, m); }
    public void Phone(bool on) { phone = on; var l = line; if (l != null) l.Send(L.Phone, new[] { (byte)(on ? 1 : 0) }); else if (on) core.Host.Nobody(); }
    public void Credit() { var l = line; if (l != null) l.Send(L.Credit, new byte[0]); }

    void Tell() {
      var l = line; if (l == null) return;
      var w = new Writer().U8((core.Connected != null ? 1 : 0) | (core.Listening ? 2 : 0) | (core.Off ? 4 : 0)).Str(core.Connected ?? "").Str(core.Code ?? "").U16(core.Seconds);
      var p = core.Phones; w.U16(p.Count); foreach (var d in p) w.Raw(d.Public).Str(d.Name).U64(d.Since.Ticks);
      var h = core.History; w.U16(h.Count); foreach (var v in h) w.Str(v.Name).U8(v.Far ? 1 : 0).U64(v.Since.Ticks).I32(v.Seconds);
      l.Send(L.State, w.Done());
    }

    void Run() {
      var who = new PipeSecurity();
      who.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null), PipeAccessRights.FullControl, AccessControlType.Deny));
      who.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), PipeAccessRights.FullControl, AccessControlType.Allow));
      who.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.InteractiveSid, null), PipeAccessRights.ReadWrite, AccessControlType.Allow));
      string told = null;
      while (running) {
        try {
          using (var s = new NamedPipeServerStream(L.Pipe, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 1 << 18, 1 << 18, who)) {
            var a = s.BeginWaitForConnection(null, null);
            while (!a.AsyncWaitHandle.WaitOne(500)) if (!running) return;
            s.EndWaitForConnection(a);
            if (!Mine(s)) { Log.Write("another program knocked and was sent away"); continue; }
            var l = new Line(s, Got); line = l;
            Tell(); core.Host.Somebody(); if (phone) l.Send(L.Phone, new byte[] { 1 });
            l.Read();
            line = null;
            if (phone) core.Host.Nobody();
          }
        } catch (Exception e) { line = null; if (told != e.Message) { told = e.Message; Log.Write("line to the person's part: " + e.Message); } Thread.Sleep(1000); }
      }
    }
    // Only Reach itself, from its own folder that only administrators can change, in the session on this screen.
    bool Mine(NamedPipeServerStream s) {
      int pid; if (!GetNamedPipeClientProcessId(s.SafePipeHandle.DangerousGetHandle(), out pid)) return false;
      try { using (var p = System.Diagnostics.Process.GetProcessById(pid)) return p.SessionId == session && string.Equals(Launch.PathOf(pid), System.Reflection.Assembly.GetExecutingAssembly().Location, StringComparison.OrdinalIgnoreCase); }
      catch (ArgumentException) { return false; }
    }

    void Got(byte kind, byte[] d) {
      switch (kind) {
        case L.ToPhone: if (d.Length > 1) core.Host.ToPhone(Bytes.Slice(d, 1, d.Length - 1), d[0]); break;
        case L.Pair: core.Pair(); break;
        case L.StopPair: core.StopPairing(); break;
        case L.Disconnect: core.Disconnect(); break;
        case L.Forget: { var x = new Device(); x.Public = d; if (d.Length == 64) core.Forget(x); break; }
        case L.Switch: core.Switch(d.Length == 1 && d[0] == 1); break;
      }
    }
    public void Dispose() { running = false; second.Dispose(); var l = line; if (l != null) l.Dispose(); }
  }

  // In the person's part: the same as Core, but the service does it.
  sealed class Remote : IReach {
    volatile Line line; volatile bool running = true; readonly Desk desk;
    string connected, code; int seconds; bool listening, off; List<Device> phones = new List<Device>(); List<Visit> history = new List<Visit>();
    readonly object gate = new object();
    public event Action Changed;
    public Remote() {
      desk = new Desk((m, way) => { var l = line; if (l != null) l.Send(L.ToPhone, Bytes.Join(new[] { (byte)way }, m)); });
      var t = new Thread(Run); t.IsBackground = true; t.Name = "service"; t.Start();
    }
    void Raise() { var c = Changed; if (c != null) c(); }
    void Run() {
      while (running) {
        try {
          using (var s = new NamedPipeClientStream(".", L.Pipe, PipeDirection.InOut, PipeOptions.Asynchronous)) {
            s.Connect(2000);
            var l = new Line(s, Got); line = l; Raise();
            l.Read();
          }
        } catch (TimeoutException) { } catch (IOException) { } catch (UnauthorizedAccessException) { } catch (Win32Exception) { }
        line = null; desk.Phone(false); lock (gate) { connected = null; code = null; }
        Raise(); Thread.Sleep(500);
      }
    }
    void Got(byte kind, byte[] d) {
      if (kind == L.Message) desk.From(d);
      else if (kind == L.Credit) desk.Credit();
      else if (kind == L.Phone) desk.Phone(d[0] == 1);
      else if (kind == L.State) {
        var r = new Reader(d, 0); int f = r.U8(); string a = r.Str(), b = r.Str(); int s = r.U16();
        var p = new List<Device>(); for (int n = r.U16(); n > 0 && !r.Bad; n--) { var x = new Device(); x.Public = r.Raw(64); x.Name = r.Str(); x.Since = new DateTime(r.U64(), DateTimeKind.Utc); p.Add(x); }
        var h = new List<Visit>(); for (int n = r.U16(); n > 0 && !r.Bad; n--) { var x = new Visit(); x.Name = r.Str(); x.Far = r.U8() == 1; x.Since = new DateTime(r.U64(), DateTimeKind.Utc); x.Seconds = r.I32(); h.Add(x); }
        if (r.Bad) return;
        lock (gate) { connected = (f & 1) != 0 ? a : null; listening = (f & 2) != 0; off = (f & 4) != 0; code = b == "" ? null : b; seconds = s; phones = p; history = h; }
        Raise();
      }
    }
    void Ask(byte kind, params byte[] d) { var l = line; if (l != null) l.Send(kind, d); }
    public bool Service { get { return true; } }
    public bool There { get { return line != null; } }
    public string Connected { get { lock (gate) return connected; } }
    public string Code { get { lock (gate) return code; } }
    public int Seconds { get { lock (gate) return seconds; } }
    public bool Listening { get { lock (gate) return listening; } }
    public bool Off { get { lock (gate) return off; } }
    public List<Device> Phones { get { lock (gate) return phones; } }
    public List<Visit> History { get { lock (gate) return history; } }
    public void Pair() { Ask(L.Pair); }
    public void StopPairing() { Ask(L.StopPair); }
    public void Disconnect() { Ask(L.Disconnect); }
    public void Forget(Device d) { Ask(L.Forget, d.Public); }
    public void Switch(bool on) { Ask(L.Switch, (byte)(on ? 1 : 0)); }
    public void Dispose() { running = false; var l = line; if (l != null) l.Dispose(); desk.Dispose(); }
  }
}

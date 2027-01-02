// The PC's end of the line: one UDP socket, the paired phones, and the one that is connected.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

namespace Reach {
  static class Clock {
    static readonly long start = Stopwatch.GetTimestamp();
    public static long Ms { get { return From(Stopwatch.GetTimestamp()); } }
    public static long From(long qpc) { return 100000 + (qpc - start) * 1000 / Stopwatch.Frequency; }
  }

  // One connected phone.
  sealed class Session : IDisposable {
    public uint MyId, PhoneId;
    public Device Phone;
    public EndPoint Where;
    public Gcm Tx, Rx;
    public readonly Replay Seen = new Replay();
    public Reliable Sure, Bulk; public int Ver = 1, Credits; public bool Sound, Share; public byte[] Wish;
    public long Heard = Clock.Ms, Began = Clock.Ms;
    public bool Live, Far;
    public long Reported = Clock.Ms, ReportedSent;
    public readonly Pace Pace = new Pace();
    public int Rtt = -1, Least = 9999;
    long number;
    public long Sent;
    public ulong NextNumber() { return (ulong)Interlocked.Increment(ref number); }
    public void Dispose() { Tx.Dispose(); Rx.Dispose(); }
  }

  sealed class Host : IDisposable {
    public const int Port = 47800;
    readonly Store store;
    readonly Socket socket;
    readonly object gate = new object();
    readonly Dictionary<uint, Session> pending = new Dictionary<uint, Session>();
    Session live;
    Video video;
    volatile bool running = true;
    readonly Input input = new Input(); public Input Input_ { get { return input; } }
    Air air;

    // pairing
    string code; long codeUntil;
    byte[] lastPair, lastPairAnswer; long lastPairAt;
    byte[] lastHello, lastWelcome; long lastHelloAt;
    public event Action Changed;
    public IDesk Desk = null;              // the part that works with the signed-in person's rights: files, apps, clipboard, sound
    public Action<string, bool, DateTime, int> Ended = null;      // for the list of connections: who, from outside, since, seconds
    bool off;
    public bool Off { get { return off; } set { off = value; if (value) { StopPairing(); Disconnect(); } Raise(); } }
    public bool Synthetic = false;         // tests: a made picture in place of the screen, and no input
    public Action<byte[]> Heard = null;    // tests: every message from the phone

    public Host(Store store, int port) : this(store, port, IPAddress.Any) { }
    // Tests listen on this PC only (loopback): anything else makes Windows ask about its firewall.
    public Host(Store store, int port, IPAddress on) {
      this.store = store;
      socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
      socket.IOControl(-1744830452, new byte[4], null);   // a phone that went away must not break receiving
      socket.ReceiveBufferSize = 1 << 20; socket.SendBufferSize = 4 << 20;
      socket.Bind(new IPEndPoint(on, port));
      var r = new Thread(Receive); r.IsBackground = true; r.Priority = ThreadPriority.AboveNormal; r.Name = "receive"; r.Start();
      var t = new Thread(Tick); t.IsBackground = true; t.Name = "tick"; t.Start();
      Log.Write("ready on port " + port + ", " + store.Devices.Count + " paired");
    }

    public string Connected { get { var s = live; return s == null ? null : s.Phone.Name; } }
    public string PairingCode { get { lock (gate) return code != null && Clock.Ms < codeUntil ? code : null; } }
    public int PairingSeconds { get { lock (gate) return code == null ? 0 : (int)Math.Max(0, (codeUntil - Clock.Ms) / 1000); } }

    public string StartPairing() {
      lock (gate) { code = Code.Make(); codeUntil = Clock.Ms + 300000; lastPair = null; }
      Log.Write("pairing: a code is shown");
      Raise();
      return code;
    }
    public void StopPairing() { lock (gate) code = null; Raise(); }

    void Raise() { var c = Changed; if (c != null) c(); }

    // Opens the way through a firewall or router from this side.
    public void Punch(EndPoint to) { try { socket.SendTo(new byte[1], to); } catch (SocketException) { } }

    void Receive() {
      var buf = new byte[2048];
      while (running) {
        EndPoint from = new IPEndPoint(IPAddress.Any, 0);
        int n;
        try { n = socket.ReceiveFrom(buf, ref from); } catch (SocketException) { if (running) Thread.Sleep(5); continue; } catch (ObjectDisposedException) { return; }
        if (n < 2) continue;
        try {
          if (Stun.Is(buf, n)) { OnSeen(buf, n); continue; }
          if (buf[0] == Kind.Data) OnData(buf, n, from);
          else if (buf[0] == Kind.Hello) OnHello(Bytes.Slice(buf, 0, n), from);
          else if (buf[0] == Kind.Pair) OnPair(Bytes.Slice(buf, 0, n), from);
        } catch (Exception e) { Log.Write("packet: " + e.GetType().Name); }
      }
    }

    // Which address and port the outside sees this socket under. True first: a different one for everybody.
    readonly List<byte[]> asked = new List<byte[]>(); readonly List<IPEndPoint> seenAs = new List<IPEndPoint>();
    void OnSeen(byte[] b, int n) {
      var id = Bytes.Slice(b, 8, 12); var me = Stun.Read(b, n);
      lock (asked) { int i = asked.FindIndex(x => Crypt.Same(x, id)); if (i < 0 || me == null) return; asked.RemoveAt(i); seenAs.Add(me); }
    }
    readonly object asking = new object();
    public KeyValuePair<bool, List<IPEndPoint>> Outside() {
      var all = new List<IPEndPoint>();
      lock (asking) {
        lock (asked) { asked.Clear(); seenAs.Clear(); }
        for (int round = 0, n = 0; round < 3 && n < 2; round++) {
          foreach (var x in Stun.Servers) try {
            var p = x.Split(':');
            foreach (var a in Dns.GetHostAddresses(p[0])) if (a.AddressFamily == AddressFamily.InterNetwork) {
              var q = Stun.Ask(); lock (asked) asked.Add(Bytes.Slice(q, 8, 12));
              Raw(q, new IPEndPoint(a, int.Parse(p[1]))); break;
            }
          } catch (SocketException) { }
          for (int i = 0; i < 12 && n < 2; i++) { Thread.Sleep(50); lock (asked) n = seenAs.Count; }
        }
        lock (asked) foreach (var x in seenAs) if (!all.Contains(x)) all.Add(x);
      }
      return new KeyValuePair<bool, List<IPEndPoint>>(all.Count > 1, all);
    }
    long greeted;
    public long Greeted { get { return Interlocked.Read(ref greeted); } }   // counts greetings of paired phones

    void Raw(byte[] p, EndPoint to) { try { socket.SendTo(p, to); } catch (SocketException) { } catch (ObjectDisposedException) { } }

    void OnPair(byte[] p, EndPoint from) {
      if (off) return;
      byte[] answer = null; string paired = null;
      lock (gate) {
        long now = Clock.Ms;
        if (lastPair != null && Crypt.Same(lastPair, p) && now - lastPairAt < 60000) answer = lastPairAnswer;
        else if (code != null && now < codeUntil) {
          answer = Answer.Pair(Code.Secret(code), p, d => {
            var r = new Reader(d, 0);
            var pub = r.Raw(64); var name = Clean(r.Str());
            if (r.Bad) return null;
            store.Add(pub, name);
            paired = name;
            return new Writer().Raw(store.Me.Public).Str(Environment.MachineName).Done();
          });
          if (answer != null) { code = null; lastPair = p; lastPairAnswer = answer; lastPairAt = now; }
        }
      }
      if (answer != null) { Raw(answer, from); Interlocked.Increment(ref greeted); }
      if (paired != null) { Log.Write("paired with a phone"); Raise(); }
    }

    static string Clean(string s) {
      var b = new StringBuilder();
      foreach (char c in s ?? "") if (!char.IsControl(c) && b.Length < 40) b.Append(c);
      return b.Length == 0 ? "iPhone" : b.ToString();
    }

    void OnHello(byte[] p, EndPoint from) {
      if (off) return;
      lock (gate) {
        long now = Clock.Ms;
        if (lastHello != null && Crypt.Same(lastHello, p) && now - lastHelloAt < 5000) { Raw(lastWelcome, from); return; }
        var s = new Session();
        byte[][] keys;
        var answer = Answer.Open(store.Me, p, k => store.Find(k) != null, (k, d) => {
          var r = new Reader(d, 0);
          int ver = r.U8(); s.PhoneId = r.U32();
          if (r.Bad || ver < 1) return null;
          s.Ver = Math.Min(2, ver);
          s.Phone = store.Find(k);
          if (s.Phone == shut && now < shutUntil) return null;
          do s.MyId = BitConverter.ToUInt32(Crypt.Random(4), 0); while (s.MyId == 0 || pending.ContainsKey(s.MyId));
          return new Writer().U8(s.Ver).U32(s.MyId).Str(Environment.MachineName).Done();
        }, out keys);
        if (answer == null) return;
        s.Rx = new Gcm(keys[0]); s.Tx = new Gcm(keys[1]); s.Where = from;
        // Nothing that is connected ends here: a recorded greeting may be all this is. The first sealed packet decides.
        if (pending.Count >= 8) { uint old = 0; long t = long.MaxValue; foreach (var x in pending) if (x.Value.Began < t) { t = x.Value.Began; old = x.Key; } pending[old].Dispose(); pending.Remove(old); }
        pending[s.MyId] = s;
        lastHello = p; lastWelcome = answer; lastHelloAt = now;
        Raw(answer, from);
        Interlocked.Increment(ref greeted);
      }
    }

    void OnData(byte[] b, int n, EndPoint from) {
      if (n < 13 + 16 + 1) return;
      var r = new Reader(b, 1);
      uint id = r.U32();
      ulong num = (ulong)r.U32() << 32 | r.U32();
      Session s = live;
      if (s == null || s.MyId != id) lock (gate) if (!pending.TryGetValue(id, out s)) return;
      var d = s.Rx.Open(num, b, 13, n, null);
      if (d == null || d.Length == 0 || !s.Seen.Take(num)) return;
      s.Heard = Clock.Ms;
      if (num == s.Seen.Top && !from.Equals(s.Where)) s.Where = from;     // the phone went from Wi-Fi to mobile data
      if (!s.Live) Begin(s);
      Inside(s, d);
    }

    void Begin(Session s) {
      Session old;
      lock (gate) { old = live; pending.Remove(s.MyId); s.Live = true; live = s; }
      if (old != null) End(old, "another connection took over");
      s.Sure = new Reliable(m => Send(s, m), m => Message(s, m));
      s.Bulk = new Reliable(m => Send(s, m), m => Message(s, m), true);
      Log.Write("connected: " + Kind4(s.Where));
      s.Far = Kind4(s.Where) != "over the home network";
      if (s.Far) { s.Pace.Bits = 4000000; s.Pace.Top = 8000000; }     // nobody knows the line yet, and mobile data costs
      else {
        s.Pace.Least = Pace.Home;
        if (!Synthetic) ThreadPool.QueueUserWorkItem(_ => { var a = new Air(socket, s.Where); Air b; lock (gate) { b = air; air = a; if (live != s) { b = a; air = null; } } if (b != null) b.Dispose(); if (a.Done != "") Log.Write("Wi-Fi" + a.Done); });
      }
      Api.timeBeginPeriod(1);
      video = new Video(this, s, Synthetic);
      video.Start();
      var k = Desk; if (k != null) k.Phone(true);
      Raise();
    }

    // Where a phone is, without writing its address down.
    static string Kind4(EndPoint e) {
      var a = ((IPEndPoint)e).Address.GetAddressBytes();
      bool home = a[0] == 10 || a[0] == 127 || a[0] == 192 && a[1] == 168 || a[0] == 172 && (a[1] & 0xf0) == 16;
      return home ? "over the home network" : "from outside";
    }

    // Said three times, and the same phone stays out for 10 s: one lost packet must not let it come straight back.
    public void Disconnect() {
      var s = live;
      if (s == null) return;
      lock (gate) { shut = s.Phone; shutUntil = Clock.Ms + 10000; lastHello = null; }
      Tell(s, new[] { Say.PcBye });
      for (int i = 1; i < 3; i++) s.Sure.Tick(Clock.Ms + 5000 * i);
      End(s, "ended on the PC");
    }
    Device shut; long shutUntil;

    void End(Session s, string why) {
      lock (gate) { if (live == s) live = null; else if (!s.Live) return; s.Live = false; }
      var v = video;
      if (v != null && v.Session == s) { video = null; v.Stop(); }
      var k = Desk; if (k != null && live == null) k.Phone(false);
      var e = Ended; if (e != null) e(s.Phone.Name, s.Far, DateTime.UtcNow.AddMilliseconds(s.Began - Clock.Ms), (int)((Clock.Ms - s.Began) / 1000));
      if (!Synthetic) input.ReleaseAll();
      Air gone = null; lock (gate) if (live == null) { gone = air; air = null; } if (gone != null) gone.Dispose();
      s.Dispose();
      Api.timeEndPeriod(1);
      Log.Write("disconnected after " + (Clock.Ms - s.Began) / 1000 + " s: " + why);
      Raise();
    }

    public void Send(Session s, byte[] plain) {
      ulong num = s.NextNumber();
      var head = new Writer(Kind.Data).U32(s.PhoneId).U32((uint)(num >> 32)).U32((uint)num).Done();
      byte[] p;
      try { p = s.Tx.Seal(num, head, plain, plain.Length); } catch (System.Security.Cryptography.CryptographicException) { return; }
      s.Sent += p.Length;
      Raw(p, s.Where);
    }

    public void Tell(Session s, byte[] m) { s.Sure.Send(m, Clock.Ms); }

    // From the desk to the phone. Bulk is for what is large: each one is paid back with a credit when it has arrived.
    public void ToPhone(byte[] m, int way) {
      var s = live;
      if (s == null || s.Bulk == null || m.Length == 0) return;
      // Sound that would come too late to be played only stands in the way of what comes after it.
      if (way == Way.Loose) { var v = video; if (s.Sound && (v == null || v.Waits(Clock.Ms) < 250)) Send(s, m); }
      else if (way == Way.Sure) s.Sure.Send(m, Clock.Ms);
      else { if (m[0] == Say.Chunk) Interlocked.Increment(ref s.Credits); s.Bulk.Send(m, Clock.Ms); }
    }
    // The signed-in person's part came or went: what the phone may not know otherwise.
    public void Somebody() { var s = live; var k = Desk; if (s != null && k != null) ThreadPool.QueueUserWorkItem(_ => { Thread.Sleep(300); if (s.Wish != null) k.From(s.Wish); }); }
    public void Nobody() { var s = live; if (s != null && s.Sure != null) Tell(s, new Writer(Say.Status).U8(16).U8(0).U8(255).Str(Program_.Version).Str("").Done()); }
    void Answer_(Session s, int id, byte status, string text) { Tell(s, new Writer(Say.Answer).U16(id).U8(status).Str(text).Done()); }

    void Tick() {
      long ping = 0;
      while (running) {
        Thread.Sleep(10);
        var s = live;
        long now = Clock.Ms;
        if (s == null || s.Sure == null) continue;
        try {
          s.Sure.Tick(now); s.Bulk.Tick(now);
          var k = Desk;
          if (k != null) while (s.Credits > 0 && s.Credits > s.Bulk.Messages) { Interlocked.Decrement(ref s.Credits); k.Credit(); }
          if (now - ping > 500) { ping = now; Send(s, new Writer(In.Ping).U32((uint)now).Done()); }
          if (now - s.Heard > 8000) End(s, "nothing heard for 8 s");
        } catch (Exception e) { Log.Write("tick: " + e.GetType().Name); }
      }
    }

    void Inside(Session s, byte[] d) {
      var r = new Reader(d, 1);
      long now = Clock.Ms;
      switch (d[0]) {
        case In.Ping: Send(s, new Writer(In.Pong).U32(r.U32()).U32((uint)now).Done()); break;
        case In.Pong: {
          int rtt = (int)((uint)now - r.U32());
          if (rtt >= 0 && rtt < 5000) { s.Rtt = s.Rtt < 0 ? rtt : (s.Rtt * 7 + rtt) / 8; s.Bulk.Rtt = s.Rtt; s.Sure.Rtt = Math.Min(s.Rtt, s.Least + 60); if (rtt < s.Least) s.Least = s.Bulk.Least = rtt; }
          break;
        }
        case In.Part: s.Sure.OnPart(d); break;
        case In.PartAck: s.Sure.OnAck(r, now); break;
        case In.Bulk: s.Bulk.OnPart(d); break;
        case In.BulkAck: s.Bulk.OnAck(r, now); break;
        case In.VideoMissing: { var v = video; if (v != null) v.Again(r); break; }
        case In.Seen: { var v = video; uint f = r.U32(); if (!r.Bad && v != null) v.Seen(f); break; }
        case In.Pointer: if (!Synthetic) input.Move(r); break;
        case In.Report: {
          int lost = r.U8(), queue = r.U16(); { var v = video; if (r.Left >= 4 && v != null) v.Seen(r.U32()); }
          long used = (s.Sent - s.ReportedSent) * 8000 / Math.Max(1, now - s.Reported); s.ReportedSent = s.Sent; s.Reported = now;
          if (!r.Bad && s.Pace.Report(lost, queue, now, used)) { var v = video; if (v != null) v.SetBits(s.Pace.Bits); }
          break;
        }
      }
    }

    void Message(Session s, byte[] m) {
      if (Heard != null) Heard(m);
      var r = new Reader(m, 1);
      var v = video;
      switch (m[0]) {
        case Say.Button: if (!Synthetic) input.Button(r); break;
        case Say.Wheel: if (!Synthetic) input.Wheel(r.I16(), r.I16()); break;
        case Say.KeyPress: if (!Synthetic) input.Key(r.U16(), r.U8() != 0); break;
        case Say.Text: if (!Synthetic) input.Text(Encoding.UTF8.GetString(r.Rest())); break;
        case Say.Want: { int w = r.U16(), h = r.U16(), f = r.U8(); int on = r.U8(); if (!r.Bad && v != null) { Look(s, r.U8()); v.Want(w, h, f, on != 0, on == 2); } break; }
        case Say.Wish: { int f = r.U8(); s.Sound = (f & 1) != 0; s.Share = (f & 2) != 0; s.Wish = m; var k = Desk; if (k != null) k.From(m); break; }
        case Say.Ask: Asked(s, m, r); break;
        case Say.Clip: case Say.Chunk: { var k = Desk; if (k != null) k.From(m); break; }
        case Say.NeedKey: if (v != null) v.NeedKey(); break;
        case Say.Stats: Log.Write("phone: " + Log.Plain(Encoding.UTF8.GetString(r.Rest()))); break;
        case Say.Bye: End(s, "ended on the phone"); break;
      }
    }

    // 0 by itself, 1 sharp, 2 saves data
    void Look(Session s, int q) {
      if (q == s.Pace.Kind) return;
      s.Pace.Kind = q;
      s.Pace.Top = q == 2 ? 1500000 : s.Far ? q == 1 ? 16000000 : 8000000 : Pace.Max;
      s.Pace.Least = q == 1 || q == 0 && !s.Far ? Pace.Home : Pace.Min;
      s.Pace.Bits = q == 2 ? 1200000 : Math.Max(s.Pace.Bits, 4000000);
      var v = video; if (v != null) { v.SetBits(s.Pace.Bits); v.Kind = q; }
    }

    void Asked(Session s, byte[] m, Reader r) {
      int id = r.U16(), what = r.U8();
      if (r.Bad) return;
      if (!Synthetic) {
        // These need this program's own rights, which may be more than the person's.
        if (what == Ask_.WindowShow || what == Ask_.WindowClose) {
          bool ok = what == Ask_.WindowShow ? Windows_.Show(r.U32()) : Windows_.Close(r.U32());
          Answer_(s, id, (byte)(ok ? 0 : 1), ok ? "" : "That window is gone"); return;
        }
        if (what == Ask_.Power) {
          int p = r.U8(); string why = null;
          if (p == Power_.Sleep || p == Power_.Restart || p == Power_.ShutDown) {
            Answer_(s, id, 0, "");
            Log.Write("the phone asked for: " + (p == Power_.Sleep ? "sleep" : p == Power_.Restart ? "restart" : "shut down"));
            ThreadPool.QueueUserWorkItem(_ => { Thread.Sleep(600); if (!Power.Do(p, out why)) Log.Write("that didn't work: " + why); });
            return;
          }
          if (p == Power_.ScreenOff) Power.StayAwake();
        }
      }
      var k = Desk;
      if (k != null && k.There) k.From(m);
      else { Answer_(s, id, 2, "Nobody is signed in on the PC"); if (what == Ask_.Status) Nobody(); }
    }

    // Forgets a phone. If it is the one connected, it is out at once.
    public void Forget(Device d) {
      store.Remove(d);
      var s = live;
      if (s != null && s.Phone == d) Disconnect();
      lock (gate) { lastHello = null; foreach (var p in new List<Session>(pending.Values)) if (p.Phone == d) { p.Dispose(); pending.Remove(p.MyId); } }
      Log.Write("a phone was removed");
      Raise();
    }

    public void Dispose() {
      Disconnect();
      running = false;
      socket.Close();
    }
  }
}

// Away from home: how a paired phone and this PC find each other. Each asks an outside server which address and port it is
// seen under, they swap those through a free message service, and then both send first, so both routers let the other in.
// The service gets sealed text at a place only these two can work out. Pictures and input never go through it.
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace Reach {
  // What both sides work out from their lasting keys: where messages are left and what they are sealed with.
  sealed class Place {
    public readonly string Call, Reply; readonly byte[] key;
    public Place(byte[] shared) {
      Call = "reach" + Hex(Crypt.Hmac(shared, Encoding.ASCII.GetBytes("Reach call place")));
      Reply = "reach" + Hex(Crypt.Hmac(shared, Encoding.ASCII.GetBytes("Reach answer place")));
      key = Crypt.Hmac(shared, Encoding.ASCII.GetBytes("Reach meeting key"));
    }
    static string Hex(byte[] b) { return BitConverter.ToString(b, 0, 16).Replace("-", "").ToLowerInvariant(); }
    public string Seal(byte[] d) {
      var salt = Crypt.Random(16);
      using (var g = new Gcm(Crypt.Hmac(key, salt))) return Convert.ToBase64String(Bytes.Join(salt, g.Seal(0, new byte[0], d, d.Length)));
    }
    public byte[] Open(string s) {
      byte[] b; try { b = Convert.FromBase64String(s); } catch (FormatException) { return null; }
      if (b.Length < 33) return null;
      using (var g = new Gcm(Crypt.Hmac(key, Bytes.Slice(b, 0, 16)))) return g.Open(0, b, 16, b.Length, new byte[0]);
    }
  }

  // "Here I am": when, which call, whether this side gets a new door for everyone it talks to, and its addresses.
  sealed class Card {
    public int Type; public uint Time, Call; public bool Hard; public List<IPEndPoint> At = new List<IPEndPoint>();
    public static uint Seconds { get { return (uint)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds; } }
    public byte[] Write() {
      var w = new Writer((byte)Type).U32(Time).U32(Call).U8(Hard ? 1 : 0).U8(At.Count);
      foreach (var a in At) w.Raw(a.Address.GetAddressBytes()).U16(a.Port);
      return w.Done();
    }
    public static Card Read(byte[] b) {
      if (b == null) return null;
      var r = new Reader(b, 0); var c = new Card();
      c.Type = r.U8(); c.Time = r.U32(); c.Call = r.U32(); c.Hard = r.U8() == 1; int n = r.U8();
      for (int i = 0; i < n && i < 8; i++) { var ip = r.Raw(4); int p = r.U16(); if (!r.Bad && p > 0) c.At.Add(new IPEndPoint(new IPAddress(ip), p)); }
      return r.Bad ? null : c;
    }
  }

  // "Which address do you see?" (STUN, RFC 8489)
  static class Stun {
    public static readonly string[] Servers = { "stun.l.google.com:19302", "stun.cloudflare.com:3478", "stun.nextcloud.com:3478" };
    public static byte[] Ask() { return Bytes.Join(new byte[] { 0, 1, 0, 0, 0x21, 0x12, 0xa4, 0x42 }, Crypt.Random(12)); }
    public static bool Is(byte[] b, int n) { return n >= 20 && b[0] == 1 && b[1] == 1 && b[4] == 0x21 && b[5] == 0x12 && b[6] == 0xa4 && b[7] == 0x42; }
    public static IPEndPoint Read(byte[] b, int n) {
      for (int i = 20; i + 4 <= n; ) {
        int t = b[i] << 8 | b[i + 1], l = b[i + 2] << 8 | b[i + 3];
        if (t == 0x20 && l >= 8 && i + 12 <= n && b[i + 5] == 1)
          return new IPEndPoint(new IPAddress(new[] { (byte)(b[i + 8] ^ 0x21), (byte)(b[i + 9] ^ 0x12), (byte)(b[i + 10] ^ 0xa4), (byte)(b[i + 11] ^ 0x42) }), (b[i + 6] << 8 | b[i + 7]) ^ 0x2112);
        i += 4 + (l + 3) / 4 * 4;
      }
      return null;
    }
  }

  sealed class Meet : IDisposable {
    public static readonly string[] Services = { "https://ntfy.sh/", "https://ntfy.adminforge.de/" };
    readonly Host host; readonly Store store;
    volatile bool running = true; int listening; readonly Timer moved;
    readonly Dictionary<string, KeyValuePair<Device, Place>> places = new Dictionary<string, KeyValuePair<Device, Place>>();
    readonly Dictionary<uint, long> calls = new Dictionary<uint, long>();
    readonly HttpWebRequest[] open = new HttpWebRequest[Services.Length];
    int version;
    public Action Changed = null;
    void Tell() { var c = Changed; if (c != null) c(); }
    public bool Listening { get { return Thread.VolatileRead(ref listening) > 0; } }

    public Meet(Host host, Store store) {
      this.host = host; this.store = store;
      ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288;
      ServicePointManager.DefaultConnectionLimit = 20; ServicePointManager.Expect100Continue = false;
      Renew();
      // Another network, or awake again: the old lines are dead, though nobody says so.
      moved = new Timer(_ => Renew(), null, -1, -1);
      NetworkChange.NetworkAddressChanged += Moved;
      for (int i = 0; i < Services.Length; i++) { int n = i; var t = new Thread(() => Listen(n)); t.IsBackground = true; t.Name = "meet"; t.Start(); }
    }

    void Moved(object o, EventArgs e) { if (running) moved.Change(2000, -1); }

    // Phones were added or removed, or a code is shown or gone.
    int phones; string code;
    public void Look() {
      int n = store.Devices.Count; var c = host.PairingCode;
      lock (places) { if (n == phones && c == code) return; }
      Renew();
    }
    public void Renew() {
      lock (places) {
        places.Clear();
        foreach (var d in store.Devices) { var p = new Place(store.Me.Agree(d.Public)); places[p.Call] = new KeyValuePair<Device, Place>(d, p); }
        // While a code is shown, whoever knows it can also come from outside. It is 80 random bits, for 5 minutes, once.
        phones = store.Devices.Count; code = host.PairingCode;
        if (code != null) { var p = new Place(Code.Secret(code)); places[p.Call] = new KeyValuePair<Device, Place>(null, p); }
        version++;
        foreach (var r in open) if (r != null) try { r.Abort(); } catch (WebException) { }
      }
    }

    void Listen(int n) {
      int wait = 2;
      while (running) {
        string topics; int v; HttpWebRequest q = null; bool on = false; long began = Clock.Ms;
        lock (places) { topics = string.Join(",", places.Keys); v = version; }
        if (topics == "") { Thread.Sleep(1000); continue; }
        try {
          q = (HttpWebRequest)WebRequest.Create(Services[n] + topics + "/json");
          q.Timeout = 15000; q.ReadWriteTimeout = 130000; q.UserAgent = "reach"; q.KeepAlive = false;
          lock (places) { if (v != version) continue; open[n] = q; }
          using (var a = q.GetResponse()) using (var s = new StreamReader(a.GetResponseStream())) {
            on = true; Interlocked.Increment(ref listening); Tell();
            string line;
            while (running && (line = s.ReadLine()) != null) Line(line);
          }
        } catch (WebException) { } catch (IOException) { } catch (ObjectDisposedException) { }
        finally { if (on) { Interlocked.Decrement(ref listening); if (running) Tell(); } lock (places) if (open[n] == q) open[n] = null; }
        // A line that held for a while is taken up again at once, one that doesn't come up less and less often.
        bool renewed; lock (places) renewed = v != version;
        if (renewed) continue;
        wait = Clock.Ms - began > 60000 ? 2 : Math.Min(60, wait * 2);
        for (int i = 0; i < wait * 4 && running; i++) { Thread.Sleep(250); lock (places) if (v != version) break; }
      }
    }

    static string Field(string line, string name) { var m = Regex.Match(line, "\"" + name + "\":\"([^\"\\\\]*)\""); return m.Success ? m.Groups[1].Value : null; }

    void Line(string line) {
      if (line.Length > 6000 || Field(line, "event") != "message") return;
      KeyValuePair<Device, Place> p; string topic = Field(line, "topic"), text = Field(line, "message");
      if (topic == null || text == null) return;
      lock (places) if (!places.TryGetValue(topic, out p)) return;
      if (p.Key == null && host.PairingCode == null) return;       // that code is over
      var c = Card.Read(p.Value.Open(text));
      if (c == null || c.Type != 1 || Math.Abs((long)c.Time - Card.Seconds) > 900) return;
      long now = Clock.Ms;
      lock (calls) {          // both services bring the same call
        foreach (var k in new List<uint>(calls.Keys)) if (now - calls[k] > 2000000) calls.Remove(k);
        if (calls.ContainsKey(c.Call)) return;
        calls[c.Call] = now;
      }
      ThreadPool.QueueUserWorkItem(_ => { try { Meet_(p.Value, c, p.Key == null); } catch (Exception e) { Log.Write("meeting: " + e.GetType().Name); } });
    }

    void Meet_(Place p, Card c, bool pairing) {
      var me = host.Outside();
      var a = new Card(); a.Type = 2; a.Time = Card.Seconds; a.Call = c.Call; a.Hard = me.Key; a.At.AddRange(me.Value); a.At.AddRange(Home());
      Log.Write((pairing ? "a phone with the code calls from outside" : "a paired phone calls from outside") + (c.Hard ? " (its network gives it a new door each time)" : "") + (me.Value.Count == 0 ? ", but this PC can't see its own address" : ""));
      var text = p.Seal(a.Write());
      foreach (var s in Services) { var url = s + p.Reply; ThreadPool.QueueUserWorkItem(_ => Post(url, text)); }
      // Both routers open when their own side sent first. 14 s, until the phone is in.
      long end = Clock.Ms + 14000, before = host.Greeted; var rnd = new Random(); int guesses = 0;
      while (Clock.Ms < end && running) {
        if (host.Greeted != before) { Thread.Sleep(1500); return; }
        foreach (var x in c.At) host.Punch(x);
        // A phone whose door nobody knows has many open at once: some hundred guesses find one.
        if (c.Hard && guesses < 2000) for (int i = 0; i < 40; i++, guesses++) if (c.At.Count > 0) host.Punch(new IPEndPoint(c.At[i % c.At.Count].Address, rnd.Next(1024, 65536)));
        Thread.Sleep(200);
      }
      if (host.Greeted == before) Log.Write("no direct way to the phone was found");
    }

    static List<IPEndPoint> Home() {
      var r = new List<IPEndPoint>();
      foreach (var n in NetworkInterface.GetAllNetworkInterfaces()) {
        if (n.OperationalStatus != OperationalStatus.Up || n.GetIPProperties().GatewayAddresses.Count == 0) continue;
        foreach (var u in n.GetIPProperties().UnicastAddresses) if (u.Address.AddressFamily == AddressFamily.InterNetwork && r.Count < 3) r.Add(new IPEndPoint(u.Address, host_port));
      }
      return r;
    }
    const int host_port = Host.Port;

    static void Post(string url, string text) {
      try {
        var q = (HttpWebRequest)WebRequest.Create(url);
        q.Method = "POST"; q.Timeout = 8000; q.UserAgent = "reach"; q.Headers["Cache"] = "no"; q.Headers["Firebase"] = "no";
        var b = Encoding.ASCII.GetBytes(text); q.ContentLength = b.Length;
        using (var s = q.GetRequestStream()) s.Write(b, 0, b.Length);
        q.GetResponse().Close();
      } catch (WebException) { Log.Write("one of the two message services didn't take the answer"); } catch (IOException) { }
    }

    public void Dispose() { running = false; NetworkChange.NetworkAddressChanged -= Moved; moved.Dispose(); lock (places) { version++; foreach (var r in open) if (r != null) try { r.Abort(); } catch (WebException) { } } }
  }
}

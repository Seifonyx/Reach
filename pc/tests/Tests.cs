// Tests of the PC's part that need no phone, and the tool the phone's code is tried against.
//   tests.exe                     all checks
//   tests.exe bench [real]        capture, convert and encode for 4 s: speed and delay. "real" takes the screen
//                                 (only numbers come out, no picture is kept)
//   tests.exe sample <file>       the made picture as H.264, for the phone's decoder tests
//   tests.exe serve <code file>   the real host with a made picture and no input, for ios/Core's tool
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;

namespace Reach {
  static class Tests {
    static int right, all;
    static void Check(string what, bool ok) { all++; if (ok) right++; else Console.WriteLine("WRONG: " + what); }
    static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant(); }
    static byte[] Un(string s) { var r = new byte[s.Length / 2]; for (int i = 0; i < r.Length; i++) r[i] = Convert.ToByte(s.Substring(i * 2, 2), 16); return r; }

    static int Main(string[] a) {
      Api.SetProcessDpiAwarenessContext((IntPtr)(-4));
      if (a.Length > 0 && a[0] == "bench") return Bench(a.Length > 1 && a[1] == "real", null, 4000);
      if (a.Length > 1 && a[0] == "sample") return Bench(false, a[1], 2500);
      if (a.Length > 0 && a[0] == "input") return Pointer();
      if (a.Length > 1 && a[0] == "serve") return Serve(a[1], a.Length > 2);
      Crypto(); Wires(); Reliables(); Paces(); Codes(); Stores(); Shakes(); Cursors(); Meets();
      Console.WriteLine("PC checks: " + right + " of " + all + " right -- " + (right == all ? "PASS" : "FAIL"));
      return right == all ? 0 : 1;
    }

    static void Crypto() {
      // NIST's GCM test case 16 (256 bit key, with readable data)
      var g = new Gcm(Un("feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308"));
      var s = g.Seal(7, Un("aabbcc"), Un("00112233"), 4);
      Check("sealed size", s.Length == 3 + 4 + 16);
      Check("opens", Hex(g.Open(7, s, 3, s.Length, null) ?? new byte[0]) == "00112233");
      Check("another number doesn't open", g.Open(8, s, 3, s.Length, null) == null);
      s[0] ^= 1; Check("a changed head doesn't open", g.Open(7, s, 3, s.Length, null) == null); s[0] ^= 1;
      s[4] ^= 1; Check("changed data doesn't open", g.Open(7, s, 3, s.Length, null) == null);
      var zero = new Gcm(new byte[32]);      // NIST's case 13 and 14: nonce 0
      Check("GCM of nothing", Hex(zero.Seal(0, new byte[0], new byte[0], 0)) == "530f8afbc74536b9a963b4f1c4cb738b");
      Check("GCM of zeros", Hex(zero.Seal(0, new byte[0], new byte[16], 16)) == "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919");
      Check("HMAC (RFC 4231, 2)", Hex(Crypt.Hmac(Encoding.ASCII.GetBytes("Jefe"), Encoding.ASCII.GetBytes("what do ya want for nothing?"))) == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");
      Key x = Key.Make(), y = Key.Load(Key.Make().Save());
      Check("both sides agree", Crypt.Same(x.Agree(y.Public), y.Agree(x.Public)));
      bool threw = false; try { x.Agree(new byte[64]); } catch (System.Security.Cryptography.CryptographicException) { threw = true; }
      Check("a key that isn't one is refused", threw);
      var off = (byte[])y.Public.Clone(); off[63] ^= 1; threw = false;
      try { x.Agree(off); } catch (System.Security.Cryptography.CryptographicException) { threw = true; }
      Check("a point beside the curve is refused", threw);
    }

    static void Wires() {
      var b = new Writer(9).U16(65535).U32(0xdeadbeef).I32(-5).Str("جوه Reach").Done();
      var r = new Reader(b, 1);
      Check("numbers come back", r.U16() == 65535 && r.U32() == 0xdeadbeef && r.I32() == -5 && r.Str() == "جوه Reach" && !r.Bad && r.Left == 0);
      r.U32(); Check("reading past the end is noticed", r.Bad);
      var p = new Replay();
      Check("first", p.Take(5)); Check("same again", !p.Take(5)); Check("older, new", p.Take(3)); Check("older again", !p.Take(3));
      Check("far ahead", p.Take(9000)); Check("too old", !p.Take(5)); Check("just inside", p.Take(9000 - 2047)); Check("just outside", !p.Take(9000 - 2048));
      Check("old mark is gone", p.Take(8990) && !p.Take(8990) && p.Take(9100) && p.Take(9099));
    }

    static void Reliables() {
      var rnd = new Random(4);
      Reliable a = null, b = null; var ab = new List<byte[]>(); var ba = new List<byte[]>(); var got = new List<byte[]>();
      a = new Reliable(ab.Add, m => { }); b = new Reliable(ba.Add, got.Add);
      var sent = new List<byte[]>();
      for (int i = 0; i < 60; i++) { var m = new byte[1 + rnd.Next(i % 10 == 0 ? 60000 : 300)]; rnd.NextBytes(m); sent.Add(m); a.Send(m, 0); }
      long now = 0; int rounds = 0;
      for (; rounds < 4000 && a.Waiting > 0; rounds++) {
        now += 10;
        var x = new List<byte[]>(ab); ab.Clear(); x.Sort((p, q) => rnd.Next(3) - 1 == 0 ? 0 : p.GetHashCode().CompareTo(q.GetHashCode()));
        foreach (var p in x) { if (rnd.Next(100) < 20) continue; b.OnPart(p); if (rnd.Next(100) < 10) b.OnPart(p); }
        var y = new List<byte[]>(ba); ba.Clear();
        foreach (var p in y) if (rnd.Next(100) >= 20) a.OnAck(new Reader(p, 1), now);
        a.Tick(now);
      }
      bool same = got.Count == sent.Count; for (int i = 0; same && i < got.Count; i++) same = Crypt.Same(got[i], sent[i]);
      Check("60 messages arrive whole, once and in order with a fifth of the packets lost (" + got.Count + ", " + rounds + " rounds)", same);
    }

    static void Paces() {
      var p = new Pace(); int was = p.Bits;
      Check("loss slows down", p.Report(10, 0, 0, 99000000) && p.Bits == was * 8 / 10);
      Check("once at a time", !p.Report(10, 0, 100, 99000000));
      Check("it waits before speeding up", !p.Report(0, 0, 1000, 99000000));
      for (long t = 2000; t < 60000; t += 250) p.Report(0, 0, t, 99000000);
      Check("good air goes to the most", p.Bits == Pace.Max);
      for (long t = 60000; t < 90000; t += 250) p.Report(30, 300, t, 99000000);
      Check("never below the least", p.Bits == Pace.Min);
    }

    static void Codes() {
      var c = Code.Make();
      Check("a code is 16 letters", Code.Clean(c).Length == 16 && c.Length == 19);
      Check("typed in any way", Crypt.Same(Code.Secret("abcd-ef01 2345 6789"), Code.Secret("ABCDEFOI23456789")) && Crypt.Same(Code.Secret("0l"), Code.Secret("O1")));
      Check("codes differ", Code.Make() != c);
    }

    static void Stores() {
      var dir = Path.Combine(Path.GetTempPath(), "reach-test-" + Guid.NewGuid().ToString("N"));
      try {
        var s = new Store(dir); var k = Key.Make().Public;
        s.Add(k, "Phone ١"); s.Add(Key.Make().Public, "Two"); s.Add(k, "Phone 1 again");
        var t = new Store(dir);
        Check("the store comes back", Crypt.Same(s.Me.Public, t.Me.Public) && t.Devices.Count == 2 && t.Find(k).Name == "Phone 1 again");
        t.Remove(t.Find(k)); Check("a removed phone is unknown", new Store(dir).Find(k) == null);
        Check("the key isn't readable in the file", Encoding.Default.GetString(File.ReadAllBytes(Path.Combine(dir, "keys.dat"))).IndexOf("Two") < 0);
      } finally { Directory.Delete(dir, true); }
    }

    // The phone's half, written here a second time so the PC's can be tried alone. The phone's own is tried by "serve".
    static byte[] Hello(Key phone, byte[] pc, byte[] payload, out Noise s, out Key e) {
      s = new Noise("Noise_IK_P256_AESGCM_SHA256"); e = Key.Make();
      s.MixHash(pc); s.MixHash(e.Public); s.MixKey(e.Agree(pc));
      var a = s.Seal(phone.Public); s.MixKey(phone.Agree(pc));
      return Bytes.Join(new[] { Kind.Hello }, e.Public, a, s.Seal(payload));
    }
    static void Shakes() {
      Key pc = Key.Make(), phone = Key.Make(), stranger = Key.Make(), e; Noise s; byte[][] keys;
      var p = Hello(phone, pc.Public, new byte[] { 1, 2 }, out s, out e);
      var w = Answer.Open(pc, p, k => Crypt.Same(k, phone.Public), (k, d) => d, out keys);
      Check("a paired phone is answered", w != null);
      var re = Bytes.Slice(w, 1, 64); s.MixHash(re); s.MixKey(e.Agree(re)); s.MixKey(phone.Agree(re));
      var back = s.Open(Bytes.Slice(w, 65, w.Length - 65));
      Check("and both have the same keys", back != null && Crypt.Same(s.Split()[0], keys[0]) && Crypt.Same(s.Split()[1], keys[1]) && !Crypt.Same(keys[0], keys[1]));
      Check("a stranger gets silence", Answer.Open(pc, Hello(stranger, pc.Public, new byte[1], out s, out e), k => Crypt.Same(k, phone.Public), (k, d) => d, out keys) == null);
      Check("a greeting for another PC gets silence", Answer.Open(pc, Hello(phone, stranger.Public, new byte[1], out s, out e), k => true, (k, d) => d, out keys) == null);
      bool quiet = true; var rnd = new Random(1);
      for (int i = 1; i < p.Length; i += 7) { var q = (byte[])p.Clone(); q[i] ^= (byte)(1 + rnd.Next(255)); try { quiet &= Answer.Open(pc, q, k => true, (k, d) => d, out keys) == null; } catch (System.Security.Cryptography.CryptographicException) { } }
      Check("a changed greeting gets silence", quiet);
      var n = new Noise("Noise_NNpsk0_P256_AESGCM_SHA256"); e = Key.Make();
      n.MixKeyAndHash(Code.Secret("AAAA")); n.MixHash(e.Public); n.MixKey(e.Public);
      var pair = Bytes.Join(new[] { Kind.Pair }, e.Public, n.Seal(phone.Public));
      Check("a wrong code gets silence", Answer.Pair(Code.Secret("AAAB"), pair, d => d) == null);
      Check("the right code pairs", Answer.Pair(Code.Secret("aaaa"), pair, d => Crypt.Same(d, phone.Public) ? d : null) != null);
    }

    static void Meets() {
      Key pc = Key.Make(), phone = Key.Make();
      Place a = new Place(pc.Agree(phone.Public)), b = new Place(phone.Agree(pc.Public)), other = new Place(pc.Agree(Key.Make().Public));
      Check("both know the place", a.Call == b.Call && a.Reply == b.Reply && a.Call != a.Reply && a.Call != other.Call && a.Call.Length == 37);
      var c = new Card(); c.Type = 1; c.Time = 5; c.Call = 77; c.Hard = true; c.At.Add(new IPEndPoint(IPAddress.Parse("10.1.2.3"), 47800));
      var d = Card.Read(b.Open(a.Seal(c.Write())));
      Check("the card arrives", d != null && d.Type == 1 && d.Call == 77 && d.Hard && d.At.Count == 1 && d.At[0].Equals(c.At[0]));
      Check("nobody else reads it", other.Open(a.Seal(c.Write())) == null && a.Open("nonsense") == null && a.Open("") == null);
      var e0 = Card.Read(new Place(new byte[32]).Open("BwcHBwcHBwcHBwcHBwcHB8G2pxlbrmSX8KaWsC2fqsVkPxTz3ChIPBXNhHb7hK+Xsg=="));
      Check("reads a card made elsewhere", e0 != null && e0.Type == 2 && e0.Call == 77 && e0.Hard && e0.At.Count == 1 && e0.At[0].ToString() == "10.1.2.3:47800");
      // RFC 5769, 2.2
      var s = Un("0101003c2112a442b7e7a701bc34d686fa87dfae8022000b7465737420766563746f7220002000080001a147e112a643");
      var e = Stun.Is(s, s.Length) ? Stun.Read(s, s.Length) : null;
      Check("the book's answer is read", e != null && e.ToString() == "192.0.2.1:32853");
      // The phone's test has the same line: both must land at the same place and read the same seal.
      Check("the phone's place", new Place(new byte[32]).Call == "reacha739bfe2673d571bc1e73ea850717131");
      var p = new Pace(); int top = p.Bits; p.Report(0, 0, 61000, 1000); Check("a still screen proves nothing", p.Bits == top);
      p = new Pace(); p.Bits = 2500000; p.Top = 8000000; for (long t = 2000; t < 60000; t += 250) p.Report(0, 0, t, 99000000); Check("away from home it stops at 8 Mbit/s", p.Bits == 8000000);
    }

    static void Cursors() {
      int w, h;
      // 8 x 1, one kind of each: see-through, black, white, turned around
      var px = CursorPicture.Make(new byte[] { 0x90 | 0x0f, 0, 0x30, 0 }, 1, 8, 2, 2, out w, out h);
      Check("one colour pointer", w == 8 && h == 1 && px[3] == 0 + (px[0] == 255 ? 255 : 0) && px[7] == 255 && px[4] == 0 && px[11] == 255 && px[8] == 255 && px[15] == 255 && px[12] == 0);
      px = CursorPicture.Make(new byte[] { 10, 20, 30, 0, 0, 0, 0, 255 }, 4, 2, 1, 8, out w, out h);
      Check("masked pointer", px[0] == 10 && px[3] == 255 && px[7] == 0);
    }

    static int Bench(bool real, string file, int ms) {
      Api.timeBeginPeriod(1);
      var times = new List<long>(); var all_ = new List<long>(); long bytes = 0; int keys = 0; var second = new long[60]; long t0 = Clock.Ms;
      var f = file == null ? null : File.Create(file);
      var v = new Video(null, null, !real);
      v.Tap = d => {
        long now = Clock.Ms;
        lock (times) { times.Add(now - d.Given); all_.Add(now - d.At); }
        bytes += d.Data.Length; second[Math.Min(59, (now - t0) / 1000)] += d.Data.Length * 8 / 1000; if (d.Key) keys++;
        if (f != null) { var n = new Writer().U32((uint)d.Data.Length).Done(); f.Write(n, 0, 4); f.Write(d.Data, 0, d.Data.Length); }
      };
      v.Start();
      for (int t = 0; t < ms; t += 500) { Thread.Sleep(500); if (t == 1000) v.SetBits(4000000); if (t == 2500) v.NeedKey(); }
      v.Stop();
      if (f != null) f.Dispose();
      times.Sort(); all_.Sort();
      if (times.Count == 0) { Console.WriteLine("no pictures -- FAIL"); return 1; }
      Console.WriteLine("pictures {0} ({1:0.0} a second), whole ones {2}, {3} kbit/s", times.Count, times.Count * 1000.0 / ms, keys, bytes * 8 / ms);
      var sb = new StringBuilder(); for (int i = 0; i <= ms / 1000; i++) sb.Append(" " + second[i]);
      Console.WriteLine("kbit in each second (10000 allowed, 4000 from 1.5 s on):" + sb);
      Console.WriteLine("encoding: middle {0} ms, 95% {1} ms, longest {2} ms", times[times.Count / 2], times[times.Count * 95 / 100], times[times.Count - 1]);
      Console.WriteLine("from the screen's change to ready to send: middle {0} ms, 95% {1} ms", all_[all_.Count / 2], all_[all_.Count * 95 / 100]);
      return 0;
    }

    // Sends the pointer to where it is already: proves that Windows takes the input and that places are exact.
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool GetCursorPos(out System.Drawing.Point p);
    static int Pointer() {
      int exact = 0;
      for (int i = 0; i < 20; i++) {
        System.Drawing.Point p, q; GetCursorPos(out p);
        bool took = Input.PlaceAt(p.X, p.Y); Thread.Sleep(20); GetCursorPos(out q);
        if (took && p == q) exact++;
      }
      Console.WriteLine("pointer: " + exact + " of 20 taken and exact -- " + (exact >= 18 ? "PASS" : "FAIL"));
      return exact >= 18 ? 0 : 1;
    }

    static int Serve(string codeFile, bool end) {
      var dir = Path.Combine(Path.GetTempPath(), "reach-serve-" + Guid.NewGuid().ToString("N"));
      var h = new Host(new Store(dir), 47801, IPAddress.Loopback); h.Synthetic = true;
      int buttons = 0, text = 0, came = 0; string last = null; bool ended = false; int endedAt = 0;
      h.Heard = m => { if (m[0] == Say.Button) buttons++; if (m[0] == Say.Text) text++; };
      File.WriteAllText(codeFile, h.StartPairing());
      bool was = false;
      for (int i = 0; i < 450; i++) {           // 45 s at most
        Thread.Sleep(100);
        if (h.Connected != null && last == null) { came++; }
        last = h.Connected;
        if (last != null) was = true;
        if (end && came == 1 && buttons > 20 && !ended) { ended = true; endedAt = i; h.Disconnect(); last = null; }
        else if (was && last == null && (!end || i > endedAt + 48)) break;     // "end": stay a while, to see whether it comes back
      }
      h.Dispose();
      Console.WriteLine("heard " + buttons + " clicks, " + text + " texts");
      Directory.Delete(dir, true);
      if (end) Console.WriteLine("ended on the PC, came back " + (came - 1) + " times -- " + (ended && came == 1 ? "PASS" : "FAIL"));
      return was && (!end || came == 1) ? 0 : 1;
    }
  }
}

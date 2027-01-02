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
      if (a.Length > 0 && a[0] == "look") return Look();
      if (a.Length > 1 && a[0] == "aac") return Song(a[1]);
      if (a.Length > 1 && a[0] == "film") return Film(a[1]);
      if (a.Length > 1 && a[0] == "serve") { Pipe.Busy = a.Length > 2 && a[2] == "busy"; return Serve(a[1], a.Length > 2 && a[2] == "end"); }
      Crypto(); Wires(); Reliables(); Paces(); Codes(); Stores(); Shakes(); Cursors(); Meets(); Bulks(); Filed(); Lines(); Sounds(); Visits();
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
      p = new Pace(); Check("one stop of the Wi-Fi isn't a slow line", !p.Report(0, 300, 0, 99000000) && !p.Report(0, 0, 250, 1000) && !p.Report(0, 300, 500, 99000000) && p.Report(0, 300, 750, 99000000));
    }

    // A made line: so many packets a second, a queue in front of it, some lost.
    static void Bulks() {
      foreach (int lossy in new[] { 0, 2 }) {
        var rnd = new Random(9); Reliable a = null, b = null; long now = 0; var ab = new Queue<KeyValuePair<long, byte[]>>(); var ba = new Queue<KeyValuePair<long, byte[]>>(); long free = 0, worst = 0; int got = 0; bool right_ = true;
        const double perMs = 2;         // about 18 Mbit/s, 20 ms each way
        a = new Reliable(p => { free = Math.Max(free, now * 1000) + (long)(1000 / perMs); if (rnd.Next(100) >= lossy && free / 1000 - now < 400) ab.Enqueue(new KeyValuePair<long, byte[]>(free / 1000 + 20, p)); }, m => { }, true);
        b = new Reliable(p => ba.Enqueue(new KeyValuePair<long, byte[]>(now + 20, p)), m => { right_ &= m.Length == 32781 && m[0] == (byte)got; got++; }, true);
        a.Least = 40; int sent = 0;
        for (; now < 20000 && got < 600; now++) {
          while (sent < 600 && a.Messages < 24) { var m = new byte[32781]; m[0] = (byte)sent++; a.Send(m, now); }
          while (ab.Count > 0 && ab.Peek().Key <= now) b.OnPart(ab.Dequeue().Value);
          while (ba.Count > 0 && ba.Peek().Key <= now) a.OnAck(new Reader(ba.Dequeue().Value, 1), now);
          a.Rtt = 40 + (int)Math.Max(0, free / 1000 - now); if (now > 3000) worst = Math.Max(worst, a.Rtt - 40);
          if (now % 10 == 0) a.Tick(now);
        }
        double rate = got * 32781.0 * 8 / Math.Max(1, now) / 1000;
        Check("files use the line (" + lossy + "% lost: " + rate.ToString("0.0") + " of 18 Mbit/s) and leave room for taps (" + worst + " ms at most)", right_ && got == 600 && rate > (lossy == 0 ? 11 : 9) && worst < 260);
      }
    }

    static byte[] Call(Desk d, List<byte[]> got, int what, byte[] body) {
      int id; lock (got) { got.Clear(); id = 77; }
      d.From(Bytes.Join(new Writer(Say.Ask).U16(id).U8(what).Done(), body));
      for (int i = 0; i < 300; i++) { Thread.Sleep(10); lock (got) { var m = got.Find(x => x[0] == Say.Answer && x[2] == id); if (m != null) return m; } }
      return new byte[4];
    }
    static void Filed() {
      var dir = Path.Combine(Path.GetTempPath(), "reach-files-" + Guid.NewGuid().ToString("N")); Directory.CreateDirectory(dir);
      var got = new List<byte[]>(); var d = new Desk((m, w) => { lock (got) got.Add(m); }, dir); d.Phone(true);
      try {
        var data = new byte[200000]; new Random(3).NextBytes(data); File.WriteAllBytes(Path.Combine(dir, "file10.bin"), data); File.WriteAllText(Path.Combine(dir, "file2.txt"), "x"); Directory.CreateDirectory(Path.Combine(dir, "zzz"));
        var r = new Reader(Call(d, got, Ask_.Files, new Writer().Str(dir).Done()), 3); var names = new List<string>();
        bool ok = r.U8() == 0; for (int n = r.U16(); n > 0; n--) { r.U8(); names.Add(r.Str()); r.Str(); r.U64(); r.U32(); }
        Check("a folder: folders first, then numbers in their order (" + string.Join(", ", names) + ")", ok && !r.Bad && string.Join(",", names) == "zzz,file2.txt,file10.bin");
        r = new Reader(Call(d, got, Ask_.Files, new Writer().Str("C:\\Windows").Done()), 3); Check("tests see nothing else", r.U8() == 1);
        r = new Reader(Call(d, got, Ask_.Files, new Writer().Str(dir + "\\..").Done()), 3); Check("nor by a way around", r.U8() == 1);
        r = new Reader(Call(d, got, Ask_.Get, new Writer().U32(5).Str(Path.Combine(dir, "file10.bin")).U64(0).U64(0).U32(0).Done()), 3);
        ok = r.U8() == 0; long size = r.U64(); uint time = r.U32(); Thread.Sleep(200);
        var back = new MemoryStream(); lock (got) foreach (var m in got) if (m[0] == Say.Chunk) { var c = new Reader(m, 5); ok &= c.U64() == back.Length; var x = c.Rest(); back.Write(x, 0, x.Length); }
        Check("a file comes whole", ok && size == 200000 && Crypt.Same(back.ToArray(), data));
        r = new Reader(Call(d, got, Ask_.Get, new Writer().U32(6).Str(Path.Combine(dir, "file10.bin")).U64(190000).U64(size).U32(time).Done()), 3); r.U8(); r.U64(); r.U32();
        Check("and goes on where it stopped", r.U64() == 190000);
        r = new Reader(Call(d, got, Ask_.Get, new Writer().U32(7).Str(Path.Combine(dir, "file10.bin")).U64(190000).U64(size).U32(time - 9).Done()), 3); r.U8(); r.U64(); r.U32();
        Check("but not when it was changed", r.U64() == 0);
        for (int go = 0; go < 2; go++) {        // half, then away, then the rest
          r = new Reader(Call(d, got, Ask_.Put, new Writer().U32(8).Str("").Str("file2.txt").U64(200000).Str("abc123").Done()), 3); r.U8(); long at = r.U64();
          Check("an upload starts at " + at, at == (go == 0 ? 0 : 100000));
          for (long p = at; p < at + 100000; p += 20000) d.From(new Writer(Say.Chunk).U32(8).U64(p).Raw(Bytes.Slice(data, (int)p, 20000)).Done());
          if (go == 0) { d.Phone(false); d.Phone(true); }
        }
        Thread.Sleep(100); byte[] done; lock (got) done = got.Find(m => m[0] == Say.Done);
        Check("never over another file", done != null && done[5] == 1 && new Reader(done, 6).Str() == "file2 (2).txt" && Crypt.Same(File.ReadAllBytes(Path.Combine(dir, "file2 (2).txt")), data) && Directory.GetFiles(dir, "*part").Length == 0);
        Check("names Windows can't have", Files.Clean("a/b:c?.txt") == "a_b_c_.txt" && Files.Clean("..\\..\\x") == ".._.._x" && Files.Clean("con.txt") == "_con.txt" && Files.Clean(" . ") == "File" && Files.Clean("صورة.png") == "صورة.png");
      } finally { d.Dispose(); Directory.Delete(dir, true); }
    }

    static void Lines() {
      var name = "Reach.Test." + Guid.NewGuid().ToString("N"); var got = new List<byte[]>();
      using (var s = new System.IO.Pipes.NamedPipeServerStream(name, System.IO.Pipes.PipeDirection.InOut, 1, System.IO.Pipes.PipeTransmissionMode.Byte, System.IO.Pipes.PipeOptions.Asynchronous))
      using (var c = new System.IO.Pipes.NamedPipeClientStream(".", name, System.IO.Pipes.PipeDirection.InOut, System.IO.Pipes.PipeOptions.Asynchronous)) {
        var t = new Thread(() => s.WaitForConnection()); t.Start(); c.Connect(2000); t.Join();
        Line a = null, b = null; a = new Line(s, (k, d) => { lock (got) got.Add(d); }); b = new Line(c, (k, d) => a.Send(k, d));
        b = new Line(c, (k, d) => { b.Send(k, d); });
        new Thread(a.Read).Start(); new Thread(b.Read).Start();
        for (int i = 0; i < 200; i++) a.Send((byte)i, new byte[i * 500]);
        for (int i = 0; i < 300; i++) { Thread.Sleep(10); lock (got) if (got.Count == 200) break; }
        bool ok; lock (got) { ok = got.Count == 200; for (int i = 0; ok && i < 200; i++) ok = got[i].Length == i * 500; }
        Check("the line between the two parts, both ways at once", ok); a.Dispose(); b.Dispose();
      }
    }

    static void Sounds() {
      int n = 0, bytes = 0; var q = new List<byte[]>();
      using (var s = new Sound(m => { lock (q) { q.Add(m); } }, true)) {
        s.Set(1); Thread.Sleep(500); lock (q) { n = q.Count; foreach (var m in q) bytes += m.Length; q.Clear(); }
        Check("sound at home: 200 packets a second of 5 ms (" + n + ")", n > 85 && n < 115 && bytes == n * 966);
        s.Set(2); Thread.Sleep(700); lock (q) { var a = q.FindAll(m => m[1] == 1); n = a.Count; bytes = 0; foreach (var m in a) bytes += m.Length; var x = a.Count > 3 ? new Reader(a[a.Count - 1], 6) : null;
          Check("and from outside: 47 a second, small, with the one before (" + n + ", " + (n == 0 ? 0 : bytes / n) + " bytes)", n > 20 && n < 40 && bytes / n < 900 && x != null && x.Raw(x.U16()).Length > 100 && x.Left > 100); }
      }
    }
    // A piece of AAC for the phone's tests: each packet after its length.
    static int Song(string file) {
      var q = new List<byte[]>(); using (var s = new Sound(m => { lock (q) q.Add(m); }, true)) { s.Set(2); Thread.Sleep(1500); }
      using (var f = File.Create(file)) foreach (var m in q) { var l = new Writer().U32((uint)m.Length).Done(); f.Write(l, 0, 4); f.Write(m, 0, m.Length); }
      Console.WriteLine(q.Count + " packets"); return 0;
    }

    static void Visits() {
      var dir = Path.Combine(Path.GetTempPath(), "reach-visits-" + Guid.NewGuid().ToString("N"));
      try {
        var s = new Store(dir); var t = DateTime.UtcNow.AddHours(-3);
        s.Visited("One", true, t, 60); s.Visited("One", true, t.AddSeconds(70), 30); s.Visited("One", false, t.AddHours(1), 5);
        var h = new Store(dir).History; Check("visits are kept, and a short break isn't a new one", h.Count == 2 && !h[0].Far && h[1].Seconds == 100 && h[1].Far);
        var to = Path.Combine(dir, "service"); s.Add(Key.Make().Public, "Phone"); Store.Move(s, to); var m = new Store(to, true);
        Check("the phones move to the service", Crypt.Same(m.Me.Public, s.Me.Public) && m.Devices.Count == 1 && m.Devices[0].Name == "Phone");
      } finally { Directory.Delete(dir, true); }
    }

    // What is really on this PC. Only numbers come out. Nothing is changed.
    static int Look() {
      bool muted; int v = Volume.Get(out muted); Console.WriteLine("volume " + v + (muted ? ", muted" : ""));
      using (var a = new Apps()) {
        long t = Clock.Ms; var r = new Reader(a.List(), 0); int n = r.U16(), icons = 0; long bytes = 0, listed = Clock.Ms - t; t = Clock.Ms; var all_ = new List<byte[]>();
        for (int i = 0; i < n; i++) { var id = r.Str(); r.Str(); byte[] p = null; try { p = a.Icon(id); } catch (InvalidOperationException) { } if (p != null) { icons++; bytes += p.Length; all_.Add(p); } }
        Console.WriteLine(n + " apps in " + listed + " ms, " + icons + " icons in " + (Clock.Ms - t) + " ms, " + bytes / Math.Max(1, icons) + " bytes each");
        using (var sheet = new System.Drawing.Bitmap(16 * 100, (all_.Count + 15) / 16 * 100)) using (var g = System.Drawing.Graphics.FromImage(sheet)) {
          g.Clear(System.Drawing.Color.FromArgb(30, 33, 39)); for (int i = 0; i < all_.Count; i++) using (var m = new MemoryStream(all_[i])) using (var b = System.Drawing.Image.FromStream(m)) g.DrawImage(b, i % 16 * 100 + 2, i / 16 * 100 + 2, 96, 96);
          sheet.Save("out\\icons.png");
        }
      }
      var w = new Reader(Windows_.List(), 0); int c = w.U16(), named = 0, pics = 0; for (int i = 0; i < c; i++) { uint id = w.U32(); w.U8(); w.Str(); if (w.Str() != "") named++; if (Windows_.Icon(id) != null) pics++; }
      Console.WriteLine(c + " windows, " + named + " with their app's name, " + pics + " with an icon; locked: " + Windows_.Locked() + ", desktop " + Input.Desktop());
      var l = new Reader(new Files((m, k) => { }, null).List(""), 0); Console.WriteLine(l.U16() + " places for files");
      foreach (int mode in new[] { 1, 2 }) { int got = 0; long loud = 0; using (var s = new Sound(m => { got++; if (m[1] == 0) for (int i = 6; i + 1 < m.Length; i += 2) loud = Math.Max(loud, Math.Abs((int)BitConverter.ToInt16(m, i))); }, false)) { s.Set(mode); Thread.Sleep(1500); } Console.WriteLine("sound " + (mode == 1 ? "as it is" : "as AAC") + ": " + got + " packets in 1.5 s" + (mode == 1 ? ", loudest " + loud : "")); }
      return 0;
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

    // "film <file>": ios/App/sample.h264, a made-up desktop for the app's screenshots and tests, from the real encoder.
    static int Film(string file) {
      var b = new System.Drawing.Bitmap(1920, 1080, System.Drawing.Imaging.PixelFormat.Format32bppRgb); var g = System.Drawing.Graphics.FromImage(b);
      g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias; g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
      Func<string, System.Drawing.Brush> c = h => new System.Drawing.SolidBrush(System.Drawing.ColorTranslator.FromHtml(h));
      Func<float, bool, System.Drawing.Font> font = (s, bold) => new System.Drawing.Font("Segoe UI", s, bold ? System.Drawing.FontStyle.Bold : 0, System.Drawing.GraphicsUnit.Pixel);
      // dusk over hills
      using (var sky = new System.Drawing.Drawing2D.LinearGradientBrush(new System.Drawing.Point(0, 0), new System.Drawing.Point(0, 1080), System.Drawing.ColorTranslator.FromHtml("#1d3b53"), System.Drawing.ColorTranslator.FromHtml("#e39a62"))) g.FillRectangle(sky, 0, 0, 1920, 1080);
      g.FillEllipse(c("#ffe0ae"), 1420, 470, 130, 130);
      string[] hill = { "#8a6a6c", "#5a5363", "#333d50", "#1b2738" };
      for (int i = 0; i < 4; i++) { var p = new List<System.Drawing.PointF>(); p.Add(new System.Drawing.PointF(0, 1080)); for (int x = 0; x <= 1920; x += 16) p.Add(new System.Drawing.PointF(x, (float)(600 + i * 95 + Math.Sin(x / (310.0 - i * 40) + i * 2) * (80 - i * 12) + Math.Sin(x / 97.0 + i) * 16))); p.Add(new System.Drawing.PointF(1920, 1080)); g.FillPolygon(c(hill[i]), p.ToArray()); }
      Action<int, int, int, int, string, string> window = (x, y, w, h, title, back) => {
        g.FillRectangle(new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(70, 0, 0, 0)), x + 8, y + 12, w, h); g.FillRectangle(c(back), x, y, w, h); g.FillRectangle(c("#20242c"), x, y, w, 44); g.DrawString(title, font(17, false), c("#dfe3ea"), x + 16, y + 11);
        g.DrawString("\u2013     \u25a1     \u00d7", font(18, false), c("#aab0bb"), x + w - 118, y + 9);
      };
      window(980, 130, 780, 560, "Titration", "#f7f8fa");
      for (int i = 1; i < 11; i++) { g.FillRectangle(c("#dfe3e8"), 980, 174 + i * 44, 360, 1); if (i < 4) g.FillRectangle(c("#dfe3e8"), 980 + i * 120, 174, 1, 516); }
      for (int i = 0; i < 11; i++) { g.DrawString((i * 2.5).ToString("0.0"), font(18, false), c("#39424e"), 1000, 184 + i * 44); g.DrawString((2.9 + 8.2 / (1 + Math.Exp(6 - i * 1.1))).ToString("0.00"), font(18, false), c("#39424e"), 1120, 184 + i * 44); }
      var curve = new List<System.Drawing.PointF>(); for (int x = 0; x <= 340; x += 4) curve.Add(new System.Drawing.PointF(1380 + x, (float)(620 - 380 / (1 + Math.Exp((170 - x) / 22.0))))); g.DrawLines(new System.Drawing.Pen(System.Drawing.ColorTranslator.FromHtml("#d9773c"), 5), curve.ToArray());
      window(150, 210, 900, 660, "Chemistry notes", "#fbfbf9");
      g.DrawString("Acids and bases", font(38, true), c("#20242c"), 196, 286);
      string[] l = { "A strong acid gives up all of its protons in water.", "A weak acid keeps some: its Ka says how many.", "", "pH = \u2212log [H\u2083O\u207a]", "", "At the half-way point of a titration", "the pH is the same as the pKa of the acid.", "", "For Monday: page 212, exercises 4 to 9" };
      for (int i = 0; i < l.Length; i++) g.DrawString(l[i], font(25, i == 3), c("#353c47"), 196, 364 + i * 46);
      g.FillRectangle(c("#171b22"), 0, 1020, 1920, 60); string[] icon = { "#4f9bd9", "#d9773c", "#5bb58a", "#c9ced6", "#b65a78" };
      for (int i = 0; i < 5; i++) { g.FillRectangle(c(icon[i]), 812 + i * 62, 1033, 32, 32); if (i < 3) g.FillRectangle(c("#e9ecf0"), 820 + i * 62, 1073, 16, 3); }
      g.DrawString("18:42", font(18, false), c("#e9ecf0"), 1840, 1037); g.Flush();
      var bits = b.LockBits(new System.Drawing.Rectangle(0, 0, 1920, 1080), System.Drawing.Imaging.ImageLockMode.ReadOnly, b.PixelFormat); var still = new byte[1920 * 1080 * 4]; System.Runtime.InteropServices.Marshal.Copy(bits.Scan0, still, 0, still.Length); b.UnlockBits(bits);
      // The caret blinks, so the film is never quite still.
      Pipe.Scene = (canvas, n) => { Buffer.BlockCopy(still, 0, canvas, 0, still.Length); if (n / 30 % 2 == 0) for (int y = 738; y < 768; y++) for (int x = 655; x < 658; x++) { int p = (y * 1920 + x) * 4; canvas[p] = canvas[p + 1] = canvas[p + 2] = 30; } };
      return Bench(false, file, 2000);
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
      var files = Path.Combine(dir, "files"); Directory.CreateDirectory(files); var some = new byte[3000000]; new Random(8).NextBytes(some); File.WriteAllBytes(Path.Combine(files, "some.bin"), some);
      var desk = new Desk(h.ToPhone, files); h.Desk = desk;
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
      h.Dispose(); desk.Dispose();
      Console.WriteLine("heard " + buttons + " clicks, " + text + " texts");
      Directory.Delete(dir, true);
      if (end) Console.WriteLine("ended on the PC, came back " + (came - 1) + " times -- " + (ended && came == 1 ? "PASS" : "FAIL"));
      return was && (!end || came == 1) ? 0 : 1;
    }
  }
}

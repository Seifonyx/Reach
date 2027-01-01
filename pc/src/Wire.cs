// What goes over the network: numbers and names of everything, and the parts that need no Windows.
// ios/Core/Wire.swift is the same for the phone. Change both together, and ci checks that they agree.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace Reach {
  static class Kind {           // the first byte of a packet, readable
    public const byte Pair = 1, PairAnswer = 2, Hello = 3, Welcome = 4, Data = 5;
  }
  static class In {             // the first byte inside a sealed Data packet
    public const byte Ping = 1, Pong = 2, Part = 3, PartAck = 4, Video = 5, VideoMissing = 6, Pointer = 7, Report = 8, Cursor = 9;
  }
  static class Say {            // the first byte of a message that always arrives
    public const byte Button = 1, Wheel = 2, KeyPress = 3, Text = 4, Want = 5, NeedKey = 6, Stats = 7, Bye = 8;
    public const byte Screen = 20, Shape = 21, PcBye = 22;
  }

  static class Bytes {
    public static byte[] Join(params byte[][] p) {
      int n = 0;
      foreach (var x in p) n += x.Length;
      var r = new byte[n];
      n = 0;
      foreach (var x in p) { Buffer.BlockCopy(x, 0, r, n, x.Length); n += x.Length; }
      return r;
    }
    public static byte[] Slice(byte[] b, int at, int n) { var r = new byte[n]; Buffer.BlockCopy(b, at, r, 0, n); return r; }
  }

  sealed class Writer {
    readonly MemoryStream m = new MemoryStream();
    public Writer(byte first) { m.WriteByte(first); }
    public Writer() { }
    public Writer U8(int v) { m.WriteByte((byte)v); return this; }
    public Writer U16(int v) { return U8(v >> 8).U8(v); }
    public Writer U32(uint v) { return U16((int)(v >> 16)).U16((int)(v & 0xffff)); }
    public Writer I32(int v) { return U32((uint)v); }
    public Writer Raw(byte[] b) { m.Write(b, 0, b.Length); return this; }
    public Writer Str(string s) {
      var b = Encoding.UTF8.GetBytes(s ?? "");
      return U16(b.Length).Raw(b);
    }
    public byte[] Done() { return m.ToArray(); }
  }

  // Reading past the end never throws: it gives zeros and sets Bad.
  sealed class Reader {
    readonly byte[] b; int i; public bool Bad;
    public Reader(byte[] b, int at) { this.b = b; i = at; }
    public int Left { get { return b.Length - i; } }
    public int U8() { if (i >= b.Length) { Bad = true; return 0; } return b[i++]; }
    public int U16() { return U8() << 8 | U8(); }
    public int I16() { return (short)U16(); }
    public uint U32() { return (uint)U16() << 16 | (uint)U16(); }
    public int I32() { return (int)U32(); }
    public byte[] Raw(int n) { if (n < 0 || n > Left) { Bad = true; return new byte[0]; } i += n; return Bytes.Slice(b, i - n, n); }
    public byte[] Rest() { return Raw(Left); }
    public string Str() { return Encoding.UTF8.GetString(Raw(U16())); }
  }

  // Refuses a packet that came before (someone recorded and sent it again).
  sealed class Replay {
    const int Size = 2048;
    readonly ulong[] seen = new ulong[Size / 64];
    ulong top; bool any;
    public ulong Top { get { return top; } }
    public bool Take(ulong n) {
      if (!any) { any = true; top = n; Mark(n); return true; }
      if (n > top) {
        ulong gap = n - top;
        if (gap >= Size) Array.Clear(seen, 0, seen.Length);
        else for (ulong x = top + 1; x <= n; x++) seen[x / 64 % (Size / 64)] &= ~(1UL << (int)(x % 64));
        top = n; Mark(n); return true;
      }
      if (top - n >= Size) return false;
      if ((seen[n / 64 % (Size / 64)] & 1UL << (int)(n % 64)) != 0) return false;
      Mark(n); return true;
    }
    void Mark(ulong n) { seen[n / 64 % (Size / 64)] |= 1UL << (int)(n % 64); }
  }

  // Messages that always arrive, once and in order, over packets that may not. Cut into parts, sent again until the
  // other side says it has them.
  sealed class Reliable {
    public const int PartSize = 1100, Window = 64, MaxMessage = 8 << 20;
    sealed class Out { public uint Seq; public byte[] Packet; public long Sent; public int Tries; }
    readonly Action<byte[]> send;
    readonly Action<byte[]> got;
    readonly Queue<Out> waiting = new Queue<Out>();
    readonly List<Out> flying = new List<Out>();
    readonly Dictionary<uint, byte[]> early = new Dictionary<uint, byte[]>();
    readonly MemoryStream message = new MemoryStream();
    uint next, want;
    public int Rtt = 50;

    public Reliable(Action<byte[]> send, Action<byte[]> got) { this.send = send; this.got = got; }

    public int Waiting { get { lock (flying) return flying.Count + waiting.Count; } }

    public void Send(byte[] m, long now) {
      lock (flying) {
        int at = 0;
        do {
          int n = Math.Min(PartSize, m.Length - at);
          var w = new Writer(In.Part).U32(next).U8(at + n == m.Length ? 1 : 0).Raw(Bytes.Slice(m, at, n));
          var o = new Out(); o.Seq = next++; o.Packet = w.Done();
          waiting.Enqueue(o);
          at += n;
        } while (at < m.Length);
        Fill(now);
      }
    }

    void Fill(long now) {
      while (waiting.Count > 0 && (flying.Count == 0 || waiting.Peek().Seq - flying[0].Seq < Window)) {
        var o = waiting.Dequeue();
        o.Sent = now; o.Tries = 1;
        flying.Add(o);
        send(o.Packet);
      }
    }

    public void Tick(long now) {
      lock (flying) {
        int wait = Math.Max(40, Rtt * 2);
        foreach (var o in flying)
          if (now - o.Sent > Math.Min(1000, wait << Math.Min(4, o.Tries - 1))) { o.Sent = now; o.Tries++; send(o.Packet); }
      }
    }

    public void OnAck(Reader r, long now) {
      uint upTo = r.U32(); uint bits = r.U32();
      if (r.Bad) return;
      lock (flying) {
        flying.RemoveAll(o => (int)(o.Seq - upTo) < 0 || (o.Seq - upTo - 1 < 32 && (bits >> (int)(o.Seq - upTo - 1) & 1) != 0));
        Fill(now);
      }
    }

    // Called by one thread only.
    public void OnPart(byte[] packet) {
      var r = new Reader(packet, 1);
      uint seq = r.U32();
      if (r.Bad || packet.Length < 6) return;
      int ahead = (int)(seq - want);
      if (ahead >= 0 && ahead < Window * 2) early[seq] = packet;
      var ready = new List<byte[]>();
      byte[] p;
      while (early.TryGetValue(want, out p)) {
        early.Remove(want); want++;
        if (message.Length + p.Length > MaxMessage) { message.SetLength(0); continue; }
        message.Write(p, 6, p.Length - 6);
        if (p[5] == 1) { ready.Add(message.ToArray()); message.SetLength(0); }
      }
      uint bits = 0;
      for (int i = 0; i < 32; i++) if (early.ContainsKey(want + 1 + (uint)i)) bits |= 1u << i;
      send(new Writer(In.PartAck).U32(want).U32(bits).Done());
      foreach (var m in ready) if (m.Length > 0) got(m);
    }
  }

  // How many bits a second the picture may have: down fast when packets get lost or queue up, up slowly.
  sealed class Pace {
    public const int Min = 500000, Max = 25000000;
    public int Bits = 10000000, Top = Max;
    long lastDown = -10000;
    // lost: percent of packets, queue: milliseconds they waited on the way more than the quickest ones.
    // used: bits a second that really went out. A still screen says nothing about what the line can take.
    public bool Report(int lost, int queue, long now, long used) {
      int b = Bits;
      if (lost >= 5 || queue >= 60) {
        if (now - lastDown < 600) return false;
        lastDown = now;
        b = (int)(Bits * (lost >= 20 || queue >= 200 ? 0.6 : 0.8));
      } else if (lost <= 1 && queue < 25 && now - lastDown > 1500 && used * 10 > (long)Bits * 4) b = (int)(Bits * 1.04);
      b = Math.Max(Min, Math.Min(Top, b));
      if (b == Bits) return false;
      Bits = b;
      return true;
    }
  }

  // The code for pairing: 16 letters and digits that can't be confused, 80 random bits.
  static class Code {
    const string Letters = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    public static string Make() {
      var b = Crypt.Random(16);
      var s = new StringBuilder();
      for (int i = 0; i < 16; i++) { if (i > 0 && i % 4 == 0) s.Append('-'); s.Append(Letters[b[i] & 31]); }
      return s.ToString();
    }
    public static string Clean(string s) {
      var r = new StringBuilder();
      foreach (char c0 in (s ?? "").ToUpperInvariant()) {
        char c = c0 == 'O' ? '0' : c0 == 'I' || c0 == 'L' ? '1' : c0 == 'U' ? 'V' : c0;
        if (Letters.IndexOf(c) >= 0) r.Append(c);
      }
      return r.ToString();
    }
    public static byte[] Secret(string code) { return Crypt.Sha(Encoding.ASCII.GetBytes("Reach pairing " + Clean(code))); }
  }
}

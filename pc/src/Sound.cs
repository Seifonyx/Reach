// What the PC plays, to the phone: taken from Windows after mixing, at home as it is, from outside as AAC, which needs a tenth.
// And the volume.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Reach {
  [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IDevices { void Enum(int flow, int mask, out IntPtr all); void Default(int flow, int role, out IDevice d); }
  [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IDevice { void Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); void Props(int a, out IntPtr p); void Id([MarshalAs(UnmanagedType.LPWStr)] out string id); }
  [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IVolume {
    void A(IntPtr n); void B(IntPtr n); void C(out int n); void D(float v, ref Guid g); void Set(float v, ref Guid g); void E(out float v); void Get(out float v);
    void F(int c, float v, ref Guid g); void G(int c, float v, ref Guid g); void H(int c, out float v); void I(int c, out float v);
    [PreserveSig] int Mute([MarshalAs(UnmanagedType.Bool)] bool on, ref Guid g); void Muted([MarshalAs(UnmanagedType.Bool)] out bool on);
  }
  [ComImport, Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IAudio {
    void Start_(int share, int flags, long buffer, long period, ref Format f, IntPtr session); void Size(out int n); void Latency(out long t); void Padding(out int n);
    [PreserveSig] int Fits(int share, ref Format f, out IntPtr near); void Mix(out IntPtr f); void Period(out long a, out long b);
    void Start(); void Stop(); void Reset(); void Event(IntPtr h); void Service(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object o);
  }
  [ComImport, Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface ICapture { [PreserveSig] int Get(out IntPtr data, out int frames, out int flags, out long at, out long qpc); void Free(int frames); [PreserveSig] int Next(out int frames); }
  [StructLayout(LayoutKind.Sequential, Pack = 2)] struct Format { public short Tag, Channels; public int Rate, Bytes; public short Block, Bits, More; }

  static class Speakers {
    public static IDevice Now() {
      var d = (IDevices)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")));
      IDevice r; d.Default(0, 0, out r); Marshal.ReleaseComObject(d); return r;
    }
    public static T Get<T>(IDevice d, string iid) where T : class { var g = new Guid(iid); object o; d.Activate(ref g, 23, IntPtr.Zero, out o); return (T)o; }
  }

  static class Volume {
    static T With<T>(Func<IVolume, T> f, T none) {
      IDevice d = null; IVolume v = null;
      try { d = Speakers.Now(); v = Speakers.Get<IVolume>(d, "5CDF2C82-841E-4546-9722-0CF74078229A"); return f(v); }
      catch (COMException) { return none; }          // no speakers
      finally { if (v != null) Marshal.ReleaseComObject(v); if (d != null) Marshal.ReleaseComObject(d); }
    }
    public static int Get(out bool muted) { bool m = false; int r = With(v => { float x; v.Get(out x); v.Muted(out m); return (int)Math.Round(x * 100); }, 255); muted = m; return r; }
    public static void Set(int percent) { With(v => { var g = Guid.Empty; v.Set(Math.Max(0, Math.Min(100, percent)) / 100f, ref g); return 0; }, 0); }
    public static void Mute(bool on) { With(v => { var g = Guid.Empty; v.Mute(on, ref g); return 0; }, 0); }
  }

  sealed class Sound : IDisposable {
    public const int Rate = 48000, Piece = 240;          // frames in a packet at home: 5 ms
    readonly Action<byte[]> send; readonly bool made;
    volatile int mode; volatile bool running = true; uint number; readonly AutoResetEvent wake = new AutoResetEvent(false);
    public Sound(Action<byte[]> send, bool made) { this.send = send; this.made = made; var t = new Thread(Run); t.IsBackground = true; t.Priority = ThreadPriority.AboveNormal; t.Name = "sound"; t.Start(); }

    // 0 off, 1 as it is, 2 as AAC
    public void Set(int m) { if (m == mode) return; mode = m; wake.Set(); }
    public void Dispose() { running = false; wake.Set(); }

    void Run() {
      string told = null;
      while (running) {
        int m = mode;
        if (m == 0) { wake.WaitOne(1000); continue; }
        try { using (var aac = m == 2 ? new Aac() : null) { if (made) Tone(m, aac); else Take(m, aac); } told = null; }
        catch (Exception e) { if (told != e.Message) { told = e.Message; Log.Write("sound stopped: " + e.GetType().Name + " " + e.Message); } wake.WaitOne(1000); }
      }
    }

    // Tests: 440 Hz left, 660 Hz right
    void Tone(int m, Aac aac) {
      long began = Clock.Ms, n = 0; var b = new byte[Piece * 4];
      while (running && mode == m) {
        for (; n * 1000 / Rate < Clock.Ms - began; n += Piece) {
          for (int i = 0; i < Piece; i++) for (int c = 0; c < 2; c++) { short v = (short)(8000 * Math.Sin(2 * Math.PI * (c == 0 ? 440 : 660) * (n + i) / Rate)); b[i * 4 + c * 2] = (byte)v; b[i * 4 + c * 2 + 1] = (byte)(v >> 8); }
          Give(b, b.Length, aac);
        }
        Thread.Sleep(3);
      }
    }

    void Take(int m, Aac aac) {
      var d = Speakers.Now(); IAudio a = null; ICapture c = null; string id; d.Id(out id);
      try {
        a = Speakers.Get<IAudio>(d, "1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
        var f = new Format(); f.Tag = 1; f.Channels = 2; f.Rate = Rate; f.Bits = 16; f.Block = 4; f.Bytes = Rate * 4;
        a.Start_(0, unchecked((int)0x88020000), 2000000, 0, ref f, IntPtr.Zero);       // what is played, in this format
        var g = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"); object o; a.Service(ref g, out o); c = (ICapture)o;
        a.Start();
        long look = Clock.Ms, silent = 0; var b = new byte[0];
        while (running && mode == m) {
          int n, flags; IntPtr p; long x, y;
          if (Clock.Ms - look > 1000) { look = Clock.Ms; var e = Speakers.Now(); string now; e.Id(out now); Marshal.ReleaseComObject(e); if (now != id) return; }   // other speakers now
          if (c.Next(out n) < 0) return;
          if (n == 0) { Thread.Sleep(3); continue; }
          if (c.Get(out p, out n, out flags, out x, out y) < 0) return;
          int size = n * 4; if (b.Length < size) b = new byte[size];
          if ((flags & 2) != 0) Array.Clear(b, 0, size); else Marshal.Copy(p, b, 0, size);
          c.Free(n);
          bool still = true; for (int i = 0; i < size && still; i++) still = b[i] == 0;
          silent = still ? silent + n : 0;
          if (silent < Rate / 2) Give(b, size, aac);          // silence costs nothing
        }
        a.Stop();
      } finally { if (c != null) Marshal.ReleaseComObject(c); if (a != null) Marshal.ReleaseComObject(a); Marshal.ReleaseComObject(d); }
    }

    readonly byte[] rest = new byte[Piece * 4]; int have; byte[] before = new byte[0];
    // u8 kind, u32 number, then the samples, or two AAC pieces: this one and the one before, in case that got lost
    void Give(byte[] b, int size, Aac aac) {
      if (aac != null) { foreach (var x in aac.Put(b, size)) { send(new Writer(In.Sound).U8(1).U32(++number).U16(x.Length).Raw(x).Raw(before).Done()); before = x; } return; }
      for (int at = 0; at < size; ) {
        int n = Math.Min(rest.Length - have, size - at); Buffer.BlockCopy(b, at, rest, have, n); have += n; at += n;
        if (have == rest.Length) { send(new Writer(In.Sound).U8(0).U32(++number).Raw(rest).Done()); have = 0; }
      }
    }
  }

  // Windows' own AAC encoder: 1024 frames in, one piece out, 128 kbit/s.
  sealed class Aac : IDisposable {
    [DllImport("mfplat.dll")] static extern int MFCreateMemoryBuffer(int n, out IntPtr b);
    static readonly Guid Major = new Guid("48eba18e-f8c9-4687-bf11-0a74c9f96a8f"), Sub = new Guid("f7e34c9a-42e8-4714-b74b-cb29d72c35e5"), Audio = new Guid("73647561-0000-0010-8000-00aa00389b71"),
      Pcm = new Guid("00000001-0000-0010-8000-00aa00389b71"), Kind_ = new Guid("00001610-0000-0010-8000-00aa00389b71"), Bits = new Guid("f2deb57f-40fa-4764-aa33-ed4f2d1ff669"),
      Hz = new Guid("5faeeae7-0290-4c31-9e8a-c534f68d9dba"), Channels = new Guid("37e48bf5-645e-4c5b-89de-ada9e29b696a"), PerSecond = new Guid("1aab75c8-cfef-451c-ab95-ac034b8e1731"), Block = new Guid("322de230-9eeb-43bd-ab7a-ff412251541d");
    IntPtr mft; long time; int outSize;
    static void Set(IntPtr t, Guid k, int v) { Com.Fn<SetU32>(t, 21)(t, ref k, v); }
    static IntPtr Type_(Guid sub) { IntPtr t; Com.Check(Api.MFCreateMediaType(out t), "sound type"); var k = Major; var v = Audio; Com.Fn<SetGuid>(t, 24)(t, ref k, ref v); k = Sub; Com.Fn<SetGuid>(t, 24)(t, ref k, ref sub); Set(t, Bits, 16); Set(t, Hz, Sound.Rate); Set(t, Channels, 2); return t; }
    public Aac() {
      Com.Check(Api.MFStartup(0x20070, 1), "Media Foundation");
      var o = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("93AF0C51-2275-45d2-A35B-F2BA21CAED00")));
      var u = Marshal.GetIUnknownForObject(o);
      try { mft = Com.As(u, "bf94c121-5b05-4e6f-8000-ba598961414d"); } finally { Marshal.Release(u); Marshal.ReleaseComObject(o); }
      try {
        var i = Type_(Pcm); Set(i, Block, 4); Set(i, PerSecond, Sound.Rate * 4);
        Com.Check(Com.Fn<CallIPI>(mft, 15)(mft, 0, i, 0), "sound in"); Marshal.Release(i);
        var t = Type_(Kind_); Set(t, PerSecond, 16000);
        Com.Check(Com.Fn<CallIPI>(mft, 16)(mft, 0, t, 0), "sound out"); Marshal.Release(t);
        OutInfo info; Com.Check(Com.Fn<StreamInfo>(mft, 7)(mft, 0, out info), "sound out"); outSize = Math.Max(info.Size, 4096);
        Com.Check(Com.Fn<CallIP>(mft, 23)(mft, 0x10000000, IntPtr.Zero), "sound start");
      } catch { Dispose(); throw; }
    }
    public List<byte[]> Put(byte[] d, int n) {
      var all = new List<byte[]>();
      IntPtr b, s, p; int max, cur;
      Com.Check(MFCreateMemoryBuffer(n, out b), "sound"); Com.Check(Api.MFCreateSample(out s), "sound");
      try {
        Com.Check(Com.Fn<LockBuf>(b, 3)(b, out p, out max, out cur), "sound"); Marshal.Copy(d, 0, p, n); Com.Fn<CallNone>(b, 4)(b);
        Com.Fn<CallI>(b, 6)(b, n); Com.Fn<CallP>(s, 42)(s, b);
        long len = n / 4 * 10000000L / Sound.Rate; Com.Fn<CallL>(s, 36)(s, time); Com.Fn<CallL>(s, 38)(s, len); time += len;
        Com.Check(Com.Fn<CallIPI>(mft, 24)(mft, 0, s, 0), "sound in");
      } finally { Marshal.Release(b); Marshal.Release(s); }
      for (; ; ) { var x = Take(); if (x == null) return all; if (x.Length > 0) all.Add(x); }
    }
    byte[] Take() {
      IntPtr b, s, p, buf = Marshal.AllocHGlobal(32); int max, cur, status;
      Com.Check(MFCreateMemoryBuffer(outSize, out b), "sound"); Com.Check(Api.MFCreateSample(out s), "sound");
      try {
        Com.Fn<CallP>(s, 42)(s, b);
        Marshal.WriteInt64(buf, 0, 0); Marshal.WriteIntPtr(buf, 8, s); Marshal.WriteInt64(buf, 16, 0); Marshal.WriteInt64(buf, 24, 0);
        int hr = Com.Fn<ProcessOut>(mft, 25)(mft, 0, 1, buf, out status);
        var ev = Marshal.ReadIntPtr(buf, 24); if (ev != IntPtr.Zero) Marshal.Release(ev);
        if (hr == unchecked((int)0xC00D6D72)) return null;       // wants more first
        Com.Check(hr, "sound out");
        Com.Check(Com.Fn<LockBuf>(b, 3)(b, out p, out max, out cur), "sound out"); var d = new byte[cur]; Marshal.Copy(p, d, 0, cur); Com.Fn<CallNone>(b, 4)(b);
        return d;
      } finally { Marshal.Release(b); Marshal.Release(s); Marshal.FreeHGlobal(buf); }
    }
    public void Dispose() { Com.Free(ref mft); }
  }
}

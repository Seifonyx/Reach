// Turns pictures into H.264 with the graphics chip, through Windows' Media Foundation.
// One in, one out: no picture waits for a later one.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Reach {
  sealed class Encoder : IDisposable {
    static readonly Guid Major = new Guid("48eba18e-f8c9-4687-bf11-0a74c9f96a8f"), Sub = new Guid("f7e34c9a-42e8-4714-b74b-cb29d72c35e5"),
      Bitrate = new Guid("20332624-fb0d-4d9e-bd0d-cbf6786c102e"), Size = new Guid("1652c33d-d6b2-4012-b834-72030849a37d"),
      Rate = new Guid("c459a2e8-3d2c-4e44-b132-fee5156c7bb0"), Aspect = new Guid("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6"),
      Interlace = new Guid("e2724bb8-e676-4806-b4b2-a8d6efb44ccd"), Profile = new Guid("ad76a80b-2d5c-4e0b-b375-64e520137036"),
      Matrix = new Guid("3e23d450-2c75-4d25-a00e-b91670d12327"), Range = new Guid("c21b8ee5-b956-4071-8daf-325edf5cab11"),
      Primaries = new Guid("dbfbe4d7-0740-4ee0-8192-850ab0e21935"), Transfer = new Guid("5fb0fce9-be5c-4935-a811-ec838f8eed93"),
      Unlock = new Guid("e5666d6b-3422-4eb6-a421-da7db1f8e207"), LowLatency = new Guid("9c27891a-ed7a-40e1-88e8-b22727a024ee"),
      FriendlyName = new Guid("314ffbae-5b41-4c95-9c19-4e7d586face3"),
      RateMode = new Guid("1c0608e9-370c-4710-8a58-cb6181c42423"), MeanBits = new Guid("f7222374-2144-4815-b550-a37f8e12ee52"),
      MaxBits = new Guid("9651eae4-39b9-4ebf-85ef-d7f444ec7465"), Buffer_ = new Guid("0db96574-b6a4-4c8b-8106-3773de0310cd"),
      Gop = new Guid("95f31b26-95a4-41aa-9303-246a7fc6eef1"), BFrames = new Guid("8d390aac-dc5c-4200-b57f-814d04babab2"),
      LowLatencyMode = new Guid("9c27891a-ed7a-40e1-88e8-b22727a024ee"), ForceKey = new Guid("398c1b98-8353-475a-9ef2-8f265d260345");
    static readonly Guid Video = new Guid("73646976-0000-0010-8000-00aa00389b71"), H264 = new Guid("34363248-0000-0010-8000-00aa00389b71"),
      Nv12 = new Guid("3231564e-0000-0010-8000-00aa00389b71");

    public struct Done { public byte[] Data; public long At, Given; public bool Key; }

    IntPtr activate, mft, events, codec;
    readonly Action<Done> ready;
    readonly Thread thread;
    volatile bool running = true;
    volatile bool broken;
    int wanted, flying;
    readonly Queue<KeyValuePair<long, long>> times = new Queue<KeyValuePair<long, long>>();
    byte[] head = new byte[0];
    long tick;
    readonly int fps;
    bool provides;
    public string Name = "";
    public bool Broken { get { return broken; } }

    public Encoder(IntPtr manager, int w, int h, int fps, int bits, Action<Done> ready) {
      this.ready = ready; this.fps = fps;
      Com.Check(Api.MFStartup(0x20070, 1), "Media Foundation");
      var t = new TypeInfo(); t.Major = Video; t.Sub = H264;
      IntPtr list; int n;
      Com.Check(Api.MFTEnumEx(new Guid("f79eac7d-e545-4387-bdee-d647d7bde42a"), 4 | 0x40, IntPtr.Zero, ref t, out list, out n), "encoders");
      if (n == 0) throw new NotSupportedException("no video encoder in the graphics chip");
      for (int i = 0; i < n; i++) { var a = Marshal.ReadIntPtr(list, i * IntPtr.Size); if (i == 0) activate = a; else Marshal.Release(a); }
      Marshal.FreeCoTaskMem(list);
      try {
        var iid = new Guid("bf94c121-5b05-4e6f-8000-ba598961414d");
        Com.Check(Com.Fn<Activate>(activate, 33)(activate, ref iid, out mft), "encoder");
        IntPtr at;
        Com.Check(Com.Fn<CallOutP>(mft, 8)(mft, out at), "attributes");
        Set(at, Unlock, 1); Set(at, LowLatency, 1);
        Marshal.Release(at);
        Com.Check(Com.Fn<CallIP>(mft, 23)(mft, 2, manager), "graphics for the encoder");

        IntPtr o; Com.Check(Api.MFCreateMediaType(out o), "type");
        Describe(o, H264, w, h); Set(o, Bitrate, bits); Set(o, Profile, 100);
        codec = Com.As(mft, "901db4c7-31ce-41a2-85dc-8fa0bf41b8da");
        Try(RateMode, Variant.U32(0)); Try(LowLatencyMode, Variant.Bool(true)); Try(BFrames, Variant.U32(0));
        Com.Check(Com.Fn<CallIPI>(mft, 16)(mft, 0, o, 0), "output type");
        Marshal.Release(o);
        IntPtr p; Com.Check(Api.MFCreateMediaType(out p), "type");
        Describe(p, Nv12, w, h);
        Com.Check(Com.Fn<CallIPI>(mft, 15)(mft, 0, p, 0), "input type");
        Marshal.Release(p);
        Try(RateMode, Variant.U32(0)); Try(MeanBits, Variant.U32(bits)); Try(Gop, Variant.U32(fps * 600)); Try(LowLatencyMode, Variant.Bool(true));
        OutInfo info;
        Com.Check(Com.Fn<StreamInfo>(mft, 7)(mft, 0, out info), "output");
        provides = (info.Flags & 0x300) != 0;
        if (!provides) throw new NotSupportedException("this encoder wants its output handed to it");
        events = Com.As(mft, "2cd0bd52-bcd5-4b89-b62c-eadc0c031e7d");
        Com.Check(Com.Fn<CallIP>(mft, 23)(mft, 0x10000000, IntPtr.Zero), "start");
        Com.Check(Com.Fn<CallIP>(mft, 23)(mft, 0x10000003, IntPtr.Zero), "start");
      } catch { Free(); throw; }
      thread = new Thread(Run); thread.IsBackground = true; thread.Priority = ThreadPriority.AboveNormal; thread.Name = "encoder"; thread.Start();
    }

    void Describe(IntPtr t, Guid sub, int w, int h) {
      var k = Major; var v = Video; Com.Fn<SetGuid>(t, 24)(t, ref k, ref v);
      k = Sub; Com.Fn<SetGuid>(t, 24)(t, ref k, ref sub);
      Set(t, Size, (long)w << 32 | (uint)h); Set(t, Rate, (long)fps << 32 | 1); Set(t, Aspect, 1L << 32 | 1);
      Set(t, Interlace, 2); Set(t, Matrix, 1); Set(t, Range, 2); Set(t, Primaries, 2); Set(t, Transfer, 5);
    }
    static void Set(IntPtr t, Guid k, int v) { Com.Fn<SetU32>(t, 21)(t, ref k, v); }
    static void Set(IntPtr t, Guid k, long v) { Com.Fn<SetU64>(t, 22)(t, ref k, v); }
    bool Try(Guid k, Variant v) { lock (this) return codec != IntPtr.Zero && Com.Fn<SetValue>(codec, 9)(codec, ref k, ref v) >= 0; }

    public bool SetBits(int bits) { bool ok = Try(MaxBits, Variant.U32(bits)) | Try(Buffer_, Variant.U32(bits / 8)); ok = Try(MeanBits, Variant.U32(bits)) && ok; if (!ok) Log.Write("the encoder keeps its rate"); return ok; }

    // True when it takes another picture now.
    public bool Ready { get { return Thread.VolatileRead(ref wanted) > 0 && Thread.VolatileRead(ref flying) < 2; } }

    public void Give(IntPtr texture, int size, long at, bool key) {
      IntPtr b, s;
      var iid = new Guid("6f15aaf2-d208-4e89-9ab4-489535d34f9c");
      Com.Check(Api.MFCreateDXGISurfaceBuffer(ref iid, texture, 0, false, out b), "picture");
      Com.Check(Api.MFCreateSample(out s), "picture");
      try {
        Com.Fn<CallI>(b, 6)(b, size);
        Com.Fn<CallP>(s, 42)(s, b);
        Com.Fn<CallL>(s, 36)(s, tick); Com.Fn<CallL>(s, 38)(s, 10000000L / fps);
        tick += 10000000L / fps;
        if (key) Try(ForceKey, Variant.U32(1));
        lock (times) times.Enqueue(new KeyValuePair<long, long>(at, Clock.Ms));
        Interlocked.Decrement(ref wanted); Interlocked.Increment(ref flying);
        Com.Check(Com.Fn<CallIPI>(mft, 24)(mft, 0, s, 0), "encode");
      } finally { Marshal.Release(b); Marshal.Release(s); }
    }

    void Run() {
      try {
        while (running) {
          IntPtr e;
          int hr = Com.Fn<CallIOutP>(events, 3)(events, 1, out e);        // don't wait
          if (hr == unchecked((int)0xC00D3E80)) { Thread.Sleep(1); continue; }
          Com.Check(hr, "encoder event");
          int type;
          Com.Fn<CallOutI>(e, 33)(e, out type);
          Marshal.Release(e);
          if (type == 601) Interlocked.Increment(ref wanted);
          else if (type == 602) Take();
        }
      } catch (Exception x) { if (running) { broken = true; Log.Write("encoder: " + x.Message); } }
    }

    void Take() {
      IntPtr buf = Marshal.AllocHGlobal(32);
      try {
        for (int i = 0; i < 32; i += 8) Marshal.WriteInt64(buf, i, 0);
        int status;
        int hr = Com.Fn<ProcessOut>(mft, 25)(mft, 0, 1, buf, out status);
        IntPtr s = Marshal.ReadIntPtr(buf, 8), ev = Marshal.ReadIntPtr(buf, 24);
        if (ev != IntPtr.Zero) Marshal.Release(ev);
        if (hr == unchecked((int)0xC00D6D61)) {     // the stream changed: say yes to the new type and go on
          IntPtr t; Com.Check(Com.Fn<CallIIOutP>(mft, 14)(mft, 0, 0, out t), "new type");
          Com.Check(Com.Fn<CallIPI>(mft, 16)(mft, 0, t, 0), "new type"); Marshal.Release(t);
          return;
        }
        Com.Check(hr, "encoded picture");
        if (s == IntPtr.Zero) return;
        byte[] d;
        IntPtr b; Com.Check(Com.Fn<CallOutP>(s, 41)(s, out b), "encoded picture");
        IntPtr p; int max, cur;
        Com.Check(Com.Fn<LockBuf>(b, 3)(b, out p, out max, out cur), "encoded picture");
        d = new byte[cur]; Marshal.Copy(p, d, 0, cur);
        Com.Fn<CallNone>(b, 4)(b);
        Marshal.Release(b); Marshal.Release(s);
        Interlocked.Decrement(ref flying);
        var r = new Done();
        lock (times) if (times.Count > 0) { var x = times.Dequeue(); r.At = x.Key; r.Given = x.Value; }
        r.Data = WithHead(d, out r.Key);
        ready(r);
      } finally { Marshal.FreeHGlobal(buf); }
    }

    // A whole picture (key) always carries the description of the stream, so a phone can begin with any of them.
    byte[] WithHead(byte[] d, out bool key) {
      key = false;
      bool has = false; int headEnd = 0, headStart = -1;
      for (int i = 0; i + 3 < d.Length; i++) {
        if (d[i] != 0 || d[i + 1] != 0 || d[i + 2] != 1) continue;
        int kind = d[i + 3] & 31, at = i > 0 && d[i - 1] == 0 ? i - 1 : i;
        if (kind == 7) { has = true; headStart = at; }
        else if (kind == 1 || kind == 5) { key = kind == 5; headEnd = at; break; }
        i += 3;
      }
      if (has && headEnd > headStart) head = Bytes.Slice(d, headStart, headEnd - headStart);
      return key && !has ? Bytes.Join(head, d) : d;
    }

    void Free() {
      lock (this) Com.Free(ref codec);
      Com.Free(ref events);
      if (mft != IntPtr.Zero) Com.Fn<CallIP>(mft, 23)(mft, 0x10000001, IntPtr.Zero);
      Com.Free(ref mft);
      if (activate != IntPtr.Zero) Com.Fn<CallNone>(activate, 34)(activate);
      Com.Free(ref activate);
    }

    public void Dispose() {
      running = false;
      if (thread != null) thread.Join(2000);
      Free();
    }
  }
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallIIOutP(IntPtr self, int a, int b, out IntPtr c);
}

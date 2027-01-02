// The screen, as it goes to the phone: taken from Windows (Desktop Duplication), made smaller when asked, encoded, cut
// into packets. All of it stays in the graphics chip until it is encoded.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Reach {
  sealed class LostScreen : Exception { public LostScreen(string m) : base(m) { } }

  sealed class Video {
    public const int Part = 1150;
    readonly Host host;
    public readonly Session Session;
    readonly bool synthetic;
    Thread thread;
    volatile bool running = true, needKey = true, playing = true, glance, changed;
    public volatile int Kind;          // 0 by itself, 1 sharp, 2 saves data
    volatile int bits, maxW = 1920, maxH = 1080, fps = 60;
    readonly Dictionary<uint, byte[][]> sent = new Dictionary<uint, byte[][]>();
    uint frame;
    public Action<Encoder.Done> Tap = null;     // tests
    public int Frames; public long EncodeMs, Bytes_;

    public Video(Host host, Session s, bool synthetic) { this.host = host; Session = s; this.synthetic = synthetic; playing = s == null || s.Ver < 2; bits = s != null ? s.Pace.Bits : 10000000; }

    public void Start() { thread = new Thread(Run); thread.IsBackground = true; thread.Priority = ThreadPriority.AboveNormal; thread.Name = "screen"; thread.Start(); }
    public void Stop() { running = false; if (thread != Thread.CurrentThread) thread.Join(3000); }

    public void SetBits(int b) { bits = b; }
    // The first page shows the screen small, a few times a second: no need for much.
    int Rate { get { return glance ? Math.Min(bits, 1500000) : bits; } }

    // The phone says up to which picture packets have reached it. What it hasn't got lies somewhere on the way: when that is
    // more than a moment's worth, more pictures would only make the queue longer, and every one of them late.
    bool tells; int got; readonly long[] went = new long[256];
    public void Seen(uint f) { if (!tells || (int)(f - (uint)got) > 0) Thread.VolatileWrite(ref got, (int)f); tells = true; }
    bool Behind(long now) { return tells && Waits(now) > Math.Min(300, Session.Least) + (Session.Far ? 120 : 70); }
    // For how long the oldest picture that hasn't arrived has been on its way.
    public long Waits(long now) {
      if (!tells) return 0;
      uint f = (uint)Thread.VolatileRead(ref frame_), g = (uint)Thread.VolatileRead(ref got);
      if ((int)(f - g) <= 0) return 0;
      return f - g > 200 ? 9999 : now - Interlocked.Read(ref went[(g + 1) % 256]);
    }
    int frame_; public int Held;
    public void NeedKey() { needKey = true; }
    public void Want(int w, int h, int f, bool on, bool small_) {
      w = Math.Max(320, Math.Min(3840, w)); h = Math.Max(240, Math.Min(2160, h)); f = Math.Max(5, Math.Min(60, f));
      if (w != maxW || h != maxH || f != fps) { maxW = w; maxH = h; fps = f; changed = true; }
      bool looks = on && !small_, looked = playing && !glance;
      if (on && !playing) needKey = true;
      if (looks && !looked && !synthetic) { Input.Follow(); Input.WakeScreen(); }
      if (looks != looked) Log.Write(looks ? "the phone looks at the screen" : "the phone doesn't look at the screen now");
      if (on && small_ != glance) changed = true;
      glance = small_; playing = on;
    }

    int toldState = -1, toldW, toldH, toldVideo;
    void Say_(int w, int h, int vw, int vh, int state) {
      if (host == null || toldState == state && toldW == w && toldH == h && toldVideo == vw) return;
      toldState = state; toldVideo = vw; toldW = w; toldH = h;
      host.Tell(Session, new Writer(Say.Screen).U16(w).U16(h).U16(vw).U16(vh).U8(state).Done());
    }

    void Run() {
      string told = null;
      while (running) {
        // The PC stays awake while a phone is connected, its screen only while the phone looks at it.
        Api.SetThreadExecutionState(playing && !glance ? 0x80000003 : 0x80000001);
        if (!playing) { Thread.Sleep(20); continue; }
        try {
          if (!synthetic) Input.Follow();             // at the sign-in screen Windows shows another desktop
          changed = false; needKey = true;
          if (Kind == 2) small = true; else if (Kind == 1) small = false; else if (bits < 1500000) small = true;
          // A slow line gets a smaller picture, 30 a second: sharp and steady beats big and blurred.
          int w = small ? Math.Min(maxW, 1280) : maxW, h = small ? Math.Min(maxH, 720) : maxH, f = Kind == 2 ? Math.Min(fps, 24) : small ? Math.Min(fps, 30) : fps; int kind = Kind;
          using (var p = new Pipe(synthetic, w, h, f, Rate, Out)) {
            Say_(p.W, p.H, p.VideoW, p.VideoH, 0);
            if (!glance) Log.Write("picture: " + p.W + "x" + p.H + " as " + p.VideoW + "x" + p.VideoH + ", up to " + f + " a second");
            told = null;
            Loop(p, f, kind);
          }
        } catch (Exception e) {
          if (!running) break;
          if (told != e.Message) { told = e.Message; Log.Write("picture stopped: " + e.Message); }
          if (Secure()) Say_(toldW, toldH, 0, 0, 1);
          Thread.Sleep(250);
        }
      }
      Api.SetThreadExecutionState(0x80000000);
    }

    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr OpenInputDesktop(int f, bool inherit, int access);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr h);
    // The sign-in screen belongs to Windows alone: only a service can see it.
    static bool Secure() { var h = OpenInputDesktop(0, false, 1); if (h == IntPtr.Zero) return true; CloseDesktop(h); return false; }

    bool small; int turns;
    void Loop(Pipe p, int fps, int kind) {
      long low = 0, high = 0, idle = 0;
      long next = 0, last = 0; bool dirty = true; int polish = 0; long at = Clock.Ms; int nowBits = Rate; long lastKey = 0; uint ci = 0; var input = host == null ? null : host.Input_;
      long second = Clock.Ms; int cx = int.MinValue, cy = 0; bool cv = false; uint cn = 0; long cursorAt = 0;
      while (running && !changed && Kind == kind) {
        if (p.Broken) throw new LostScreen("the encoder stopped");
        bool waiting = dirty || polish > 0 || needKey;
        long seen;
        if (p.Look(waiting ? 2 : 12, out seen)) { dirty = true; at = seen; polish = 10; }
        long now = Clock.Ms;
        if (host != null) {
          if (p.NewShape != null) { host.Tell(Session, p.NewShape); p.NewShape = null; }
          // First the number, then the place: the place is never older than the move it is said to have.
          uint ni = input.Last; int nx, ny; if (synthetic || !Input.Where(out nx, out ny)) { nx = p.CursorX; ny = p.CursorY; }
          if (nx != cx || ny != cy || p.CursorOn != cv || ni != ci || now - cursorAt > 500) {
            cx = nx; cy = ny; ci = ni; cv = p.CursorOn; cursorAt = now;
            host.Send(Session, new Writer(In.Cursor).U32(++cn).U16(cx).U16(cy).U8(cv ? 1 : 0).U16(p.ShapeId).U32(frame).U32(ci).Done());
          }
        }
        if (!playing) { if (idle == 0) idle = now; if (now - idle > 1500) return; Thread.Sleep(5); continue; }
        idle = 0;
        if (Rate != nowBits) {
          nowBits = Rate; p.SetBits(nowBits);
        }
        // Each change of size costs a whole picture, so only a line that stays slow (or good) for a while changes it.
        if (kind == 0 && !glance) {
          if (small || nowBits >= 1500000) low = 0; else if (low == 0) low = now; else if (now - low > 3000) { small = true; changed = true; }
          if (!small || nowBits <= 3000000) high = 0; else if (high == 0) high = now; else if (now - high > 3000 * (1 + Math.Min(7, turns))) { turns++; small = false; changed = true; }      // back and forth: wait longer each time
        }
        // After something changed the same picture goes a few times more: the encoder uses them to make it sharp.
        bool again = !dirty && polish > 0 && now - last > 40;
        bool behind = Behind(now);
        if (behind && dirty && now >= next) { Held++; next = now + 5; }
        // Held back, but never for good: the phone may have lost just what would say that it is there again.
        if ((dirty || needKey || again) && now >= next && p.Ready && (!behind || needKey && now - lastKey > 400 || now - last > 1000)) {
          bool key = needKey; needKey = false; if (key) lastKey = now;
          if (!dirty) { at = now; if (polish > 0) polish--; }
          p.Encode(at, key);
          dirty = false; last = now;
          next = Math.Max(next + 1000 / fps, now - 4);
        } else if (waiting && !p.Waits) Thread.Sleep(1);
        if (now - second > (Pipe.Busy ? 5000 : 30000) && Frames > 0) {
          Log.Write("sent: " + Frames * 1000L / (now - second) + " pictures a second, encoded in " + EncodeMs / Frames + " ms, " + Bytes_ * 8 / (now - second) + " kbit/s, allowed " + nowBits / 1000 + ", held back for " + Held * 5 + " ms, there and back " + Session.Rtt + " ms");
          second = now; Frames = 0; EncodeMs = 0; Bytes_ = 0; Held = 0;
        }
      }
    }

    // From the encoder's thread.
    void Out(Encoder.Done d) {
      Frames++; EncodeMs += Clock.Ms - d.Given; Bytes_ += d.Data.Length;
      if (Tap != null) Tap(d);
      if (host == null) return;
      int n = (d.Data.Length + Part - 1) / Part;
      if (n == 0 || n > 4000) return;
      var parts = new byte[n][];
      uint f = ++frame;
      for (int i = 0; i < n; i++) {
        int at = i * Part, len = Math.Min(Part, d.Data.Length - at);
        parts[i] = new Writer(In.Video).U32(f).U16(i).U16(n).U8(d.Key ? 1 : 0).U32((uint)d.At).Raw(new byte[Session.Ver > 1 ? 2 : 0]).Raw(Bytes.Slice(d.Data, at, len)).Done();
      }
      lock (sent) { sent[f] = parts; sent.Remove(f - 90); }
      long from = Clock.Ms; Interlocked.Exchange(ref went[f % 256], from); Thread.VolatileWrite(ref frame_, (int)f);
      for (int i = 0; i < n; i++) {
        Stamp(parts[i]); host.Send(Session, parts[i]);
        // A big picture at once would overflow the Wi-Fi's queue, and away from home the router's.
        if (!Session.Far) { if (i % 40 == 39) Thread.Sleep(1); }
        else if (i % 8 == 7 && n > 16) { long due = from + (i + 1L) * Part * 8000 / (3L * bits), now = Clock.Ms; if (due > now) Thread.Sleep((int)Math.Min(50, due - now)); }
      }
      Interlocked.Exchange(ref went[f % 256], Clock.Ms);
    }

    // When it really went out: what waits here on purpose isn't the line's fault.
    void Stamp(byte[] p) { if (Session.Ver < 2) return; long t = Clock.Ms; p[14] = (byte)(t >> 8); p[15] = (byte)t; }

    // The phone misses some parts of a picture.
    public void Again(Reader r) {
      uint f = r.U32(); int n = r.U8();
      byte[][] p;
      lock (sent) if (!sent.TryGetValue(f, out p)) { needKey = true; return; }
      for (int i = 0; i < n && !r.Bad; i++) { int x = r.U16(); if (!r.Bad && x < p.Length) { Stamp(p[x]); host.Send(Session, p[x]); } }
    }
  }

  // Everything in the graphics chip for one size of picture. Thrown away and made anew when something changes.
  sealed class Pipe : IDisposable {
    IntPtr device, ctx, manager, output, dup, copy, videoDev, videoCtx, en, proc, inView, stream, multi;
    readonly IntPtr[] tex = new IntPtr[4], views = new IntPtr[4];
    int turn;
    Encoder enc;
    readonly bool synthetic;
    long started = Clock.Ms, drew;
    public readonly int W, H, VideoW, VideoH;
    public int CursorX, CursorY, ShapeId; public bool CursorOn;
    public byte[] NewShape;
    int hotX, hotY;
    public bool Waits { get { return !synthetic; } }
    public bool Broken { get { return enc.Broken; } }
    public bool Ready { get { return enc.Ready; } }
    public void SetBits(int b) { enc.SetBits(b); }

    public Pipe(bool synthetic, int maxW, int maxH, int fps, int bits, Action<Encoder.Done> done) {
      this.synthetic = synthetic;
      try {
        IntPtr factory, adapter;
        var id = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
        Com.Check(Api.CreateDXGIFactory1(ref id, out factory), "graphics");
        adapter = FindScreen(factory);
        Marshal.Release(factory);
        int level;
        int hr = Api.D3D11CreateDevice(adapter, 0, IntPtr.Zero, 0x800 | 0x20, IntPtr.Zero, 0, 7, out device, out level, out ctx);
        Marshal.Release(adapter);
        Com.Check(hr, "graphics chip");
        multi = Com.As(device, "9b7e4e00-342c-4106-a19f-4f2704f689f0");
        Com.Fn<CallI>(multi, 5)(multi, 1);                 // capture and encoder use it from two threads
        int token;
        Com.Check(Api.MFCreateDXGIDeviceManager(out token, out manager), "graphics manager");
        Com.Check(Com.Fn<ResetDevice>(manager, 7)(manager, device, token), "graphics manager");

        if (synthetic) { W = 1920; H = 1080; }
        else {
          IntPtr d = Marshal.AllocHGlobal(256);
          Com.Fn<CallP>(output, 7)(output, d);
          Input.Left = Marshal.ReadInt32(d, 64); Input.Top = Marshal.ReadInt32(d, 68);
          Input.Width = W = Marshal.ReadInt32(d, 72) - Input.Left; Input.Height = H = Marshal.ReadInt32(d, 76) - Input.Top;
          Marshal.FreeHGlobal(d);
          IntPtr o1 = Com.As(output, "00cddea8-939b-4b83-a340-a685226666cc");
          hr = Com.Fn<CallPOutP>(o1, 22)(o1, device, out dup);
          Marshal.Release(o1);
          if (hr < 0) throw new LostScreen("Windows doesn't give the screen now (0x" + hr.ToString("x8") + ")");
        }
        double k = Math.Min(1, Math.Min((double)maxW / W, (double)maxH / H));
        VideoW = (int)(W * k) / 2 * 2; VideoH = (int)(H * k) / 2 * 2;
        copy = Texture(W, H, 87, 0x20 | 8, 0);
        Converter(fps);
        enc = new Encoder(manager, VideoW, VideoH, fps, bits, done);
      } catch { Dispose(); throw; }
    }

    // The first screen that shows the desktop, and the chip it hangs on.
    IntPtr FindScreen(IntPtr factory) {
      IntPtr a, first = IntPtr.Zero;
      for (int i = 0; Com.Fn<CallIOutP>(factory, 7)(factory, i, out a) >= 0; i++) {
        IntPtr o;
        for (int j = 0; !synthetic && Com.Fn<CallIOutP>(a, 7)(a, j, out o) >= 0; j++) {
          IntPtr d = Marshal.AllocHGlobal(256);
          Com.Fn<CallP>(o, 7)(o, d);
          bool on = Marshal.ReadInt32(d, 80) != 0;
          Marshal.FreeHGlobal(d);
          if (on) { output = o; if (first != IntPtr.Zero) Marshal.Release(first); return a; }
          Marshal.Release(o);
        }
        if (first == IntPtr.Zero) first = a; else Marshal.Release(a);
      }
      if (synthetic && first != IntPtr.Zero) return first;
      if (first != IntPtr.Zero) Marshal.Release(first);
      throw new LostScreen("no screen is on");
    }

    IntPtr Texture(int w, int h, int format, int bind, int misc) {
      var d = new TexDesc(); d.Width = w; d.Height = h; d.Mips = 1; d.Array = 1; d.Format = format; d.Samples = 1; d.Bind = bind; d.Misc = misc;
      IntPtr t, m = Marshal.AllocHGlobal(Marshal.SizeOf(d));
      Marshal.StructureToPtr(d, m, false);
      int hr = Com.Fn<CallPPP>(device, 5)(device, m, IntPtr.Zero, out t);
      Marshal.FreeHGlobal(m);
      Com.Check(hr, "texture");
      return t;
    }

    // BGRA from the screen to the NV12 encoders take, and the size, in one step of the chip's video part.
    void Converter(int fps) {
      videoDev = Com.As(device, "10ec4d5b-975a-4689-b9e4-d0aac30fe333");
      videoCtx = Com.As(ctx, "61f21c45-3c0e-4a74-9cea-67100d9ad5e4");
      IntPtr d = Marshal.AllocHGlobal(128);
      try {
        int[] c = { 0, fps, 1, W, H, fps, 1, VideoW, VideoH, 1 };
        Marshal.Copy(c, 0, d, c.Length);
        Com.Check(Com.Fn<CallPOutP>(videoDev, 10)(videoDev, d, out en), "converter");
        Com.Check(Com.Fn<CallPIOutP>(videoDev, 4)(videoDev, en, 0, out proc), "converter");
        Marshal.Copy(new[] { 0, 1, 0, 0 }, 0, d, 4);
        Com.Check(Com.Fn<CallView>(videoDev, 8)(videoDev, copy, en, d, out inView), "converter in");
        for (int i = 0; i < tex.Length; i++) {
          tex[i] = Texture(VideoW, VideoH, 103, 0x20, 0);
          Marshal.Copy(new[] { 1, 0, 0, 0 }, 0, d, 4);
          Com.Check(Com.Fn<CallView>(videoDev, 9)(videoDev, tex[i], en, d, out views[i]), "converter out");
        }
      } finally { Marshal.FreeHGlobal(d); }
      int rgb = 0, yuv = 4 | 16;                           // full range in, BT.709 with 16 to 235 out
      Com.Fn<VoidPIRef>(videoCtx, 28)(videoCtx, proc, 0, ref rgb);
      Com.Fn<VoidPRef>(videoCtx, 15)(videoCtx, proc, ref yuv);
      Com.Fn<VoidPII>(videoCtx, 37)(videoCtx, proc, 0, 0);  // no "improving"
      stream = Marshal.AllocHGlobal(72);
      for (int i = 0; i < 72; i += 8) Marshal.WriteInt64(stream, i, 0);
      Marshal.WriteInt32(stream, 0, 1);
      Marshal.WriteIntPtr(stream, 32, inView);
    }

    // True when there is a new picture. Waits for one, ms at most.
    public bool Look(int ms, out long at) {
      at = Clock.Ms;
      if (synthetic) return Draw();
      FrameInfo f; IntPtr res;
      int hr = Com.Fn<Acquire>(dup, 8)(dup, ms, out f, out res);
      if (hr == unchecked((int)0x887A0027)) return false;
      if (hr < 0) throw new LostScreen("the screen changed (0x" + hr.ToString("x8") + ")");
      bool fresh = f.Present != 0;
      try {
        if (fresh) {
          IntPtr t = Com.As(res, "6f15aaf2-d208-4e89-9ab4-489535d34f9c");
          Com.Fn<VoidPP>(ctx, 47)(ctx, copy, t);
          Marshal.Release(t);
          at = Clock.From(f.Present);
        }
        if (f.ShapeSize > 0) Shape(f.ShapeSize);
        if (f.Mouse != 0) { CursorOn = f.Visible != 0; CursorX = Math.Max(0, f.X + hotX); CursorY = Math.Max(0, f.Y + hotY); }
      } finally {
        Marshal.Release(res);
        Com.Fn<CallNone>(dup, 14)(dup);
      }
      return fresh;
    }

    void Shape(int size) {
      IntPtr m = Marshal.AllocHGlobal(size);
      try {
        ShapeInfo i; int need;
        if (Com.Fn<PointerShape>(dup, 11)(dup, size, m, out need, out i) < 0) return;
        var raw = new byte[size]; Marshal.Copy(m, raw, 0, size);
        int w, h; var px = CursorPicture.Make(raw, i.Type, i.Width, i.Height, i.Pitch, out w, out h);
        if (w > 256 || h > 256) return;
        hotX = i.HotX; hotY = i.HotY;
        ShapeId = ShapeId % 60000 + 1;
        NewShape = new Writer(Say.Shape).U16(ShapeId).U16(w).U16(h).U16(hotX).U16(hotY).Raw(px).Done();
      } finally { Marshal.FreeHGlobal(m); }
    }

    // Tests: bars and a moving block whose place says which picture it is.
    byte[] canvas;
    public static Action<byte[], int> Scene = null;       // tests: paints the canvas in place of the bars, with the number of the picture
    bool Draw() {
      long now = Clock.Ms;
      if (now - drew < 16) return false;
      drew = now;
      bool first = canvas == null;
      if (first) canvas = new byte[W * H * 4];
      if (Scene != null) Scene(canvas, (int)((now - started) / 16));
      else if (first) {
        int[] bars = { 0xffffff, 0xffff00, 0x00ffff, 0x00ff00, 0xff00ff, 0xff0000, 0x0000ff, 0x202020 };
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { int c = bars[x * 8 / W], p = (y * W + x) * 4; canvas[p] = (byte)c; canvas[p + 1] = (byte)(c >> 8); canvas[p + 2] = (byte)(c >> 16); canvas[p + 3] = 255; }
      }
      int step = (int)((now - started) / 16 % 100);
      for (int y = H - 200; y < H - 100 && Scene == null; y++) for (int x = 0; x < W; x++) {
        int p = (y * W + x) * 4; byte v = x / 19 == step ? (byte)255 : (byte)0;
        canvas[p] = canvas[p + 1] = canvas[p + 2] = v;
      }
      if (Busy) Scroll((int)((now - started) / 16));
      var g = GCHandle.Alloc(canvas, GCHandleType.Pinned);
      Com.Fn<Update>(ctx, 48)(ctx, copy, 0, IntPtr.Zero, g.AddrOfPinnedObject(), W * 4, 0);
      g.Free();
      CursorX = W / 2; CursorY = H / 2; CursorOn = true;
      if (first) { ShapeId = 1; NewShape = new Writer(Say.Shape).U16(1).U16(2).U16(2).U16(0).U16(0).Raw(new byte[16]).Done(); }
      return true;
    }
    // Trials: a page of something like text that scrolls for 3 s and stands still for 2, which is what fills a line.
    public static bool Busy = false;
    byte[] page;
    void Scroll(int step) {
      const int tall = 2400; int row = W * 4;
      if (page == null) {
        page = new byte[tall * row]; var rnd = new Random(5);
        for (int i = 0; i < page.Length; i++) page[i] = 250;
        for (int line = 0; line + 20 < tall; line += 22) for (int x = 40; x < W - 60; x += 11) {
          if (rnd.Next(6) == 0) continue;
          for (int k = 0; k < 3; k++) {
            int ax = x + rnd.Next(8), ay = line + rnd.Next(5), w = rnd.Next(2) == 0 ? 2 : 7, h = w == 2 ? 12 : 2;
            for (int y = ay; y < ay + h; y++) for (int q = ax; q < ax + w; q++) { int p = y * row + q * 4; page[p] = page[p + 1] = page[p + 2] = 30; }
          }
        }
      }
      int cycle = step % 312, at = (step / 312 * 188 + Math.Min(cycle, 188)) * 6;
      for (int y = 0; y < H - 220; y++) Buffer.BlockCopy(page, (y + at) % tall * row, canvas, y * row, row);
    }
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Update(IntPtr self, IntPtr res, int sub, IntPtr box, IntPtr data, int row, int depth);

    public void Encode(long at, bool key) {
      int i = turn++ % tex.Length;
      Com.Check(Com.Fn<Blt>(videoCtx, 53)(videoCtx, proc, views[i], 0, 1, stream), "convert");
      enc.Give(tex[i], VideoW * VideoH * 3 / 2, at, key);
    }

    public void Dispose() {
      if (enc != null) enc.Dispose();
      for (int i = 0; i < tex.Length; i++) { Com.Free(ref views[i]); Com.Free(ref tex[i]); }
      Com.Free(ref inView); Com.Free(ref proc); Com.Free(ref en); Com.Free(ref videoCtx); Com.Free(ref videoDev);
      Com.Free(ref copy); Com.Free(ref dup); Com.Free(ref output); Com.Free(ref manager); Com.Free(ref multi); Com.Free(ref ctx); Com.Free(ref device);
      if (stream != IntPtr.Zero) { Marshal.FreeHGlobal(stream); stream = IntPtr.Zero; }
    }
  }

  static class CursorPicture {
    // Windows has three kinds of pointer pictures. Out comes BGRA, four bytes a point, colours not multiplied.
    public static byte[] Make(byte[] raw, int type, int width, int height, int pitch, out int w, out int h) {
      w = width; h = type == 1 ? height / 2 : height;
      var r = new byte[w * h * 4];
      var flip = new bool[w * h]; bool any = false;
      for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int o = (y * w + x) * 4;
        if (type == 1) {
          bool and = (raw[y * pitch + x / 8] >> (7 - x % 8) & 1) != 0, xor = (raw[(y + h) * pitch + x / 8] >> (7 - x % 8) & 1) != 0;
          if (and && xor) { flip[y * w + x] = true; any = true; }
          else if (!and) { r[o] = r[o + 1] = r[o + 2] = xor ? (byte)255 : (byte)0; r[o + 3] = 255; }
        } else {
          int i = y * pitch + x * 4;
          byte a = raw[i + 3];
          if (type == 4) {
            if (a == 0) a = 255;
            else if ((raw[i] | raw[i + 1] | raw[i + 2]) != 0) { flip[y * w + x] = true; any = true; continue; }
            else continue;
          }
          r[o] = raw[i]; r[o + 1] = raw[i + 1]; r[o + 2] = raw[i + 2]; r[o + 3] = a;
        }
      }
      // Points that turn what is below them around (the text pointer) become black with a white edge, seen on anything.
      if (any) for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int o = (y * w + x) * 4;
        if (flip[y * w + x]) { r[o] = r[o + 1] = r[o + 2] = 0; r[o + 3] = 255; continue; }
        if (r[o + 3] != 0) continue;
        for (int b = -1; b <= 1; b++) for (int a = -1; a <= 1; a++) {
          int X = x + a, Y = y + b;
          if (X >= 0 && Y >= 0 && X < w && Y < h && flip[Y * w + X]) { r[o] = r[o + 1] = r[o + 2] = 255; r[o + 3] = 255; }
        }
      }
      return r;
    }
  }
}

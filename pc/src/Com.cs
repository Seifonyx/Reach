// The few Windows video interfaces Reach calls, by their place in each object's method table.
// Windows' own C# compiler comes without headers for them, and this way nothing has to be downloaded.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace Reach {
  static class Com {
    static readonly Dictionary<KeyValuePair<IntPtr, Type>, Delegate> cache = new Dictionary<KeyValuePair<IntPtr, Type>, Delegate>();

    public static T Fn<T>(IntPtr o, int slot) where T : class {
      if (o == IntPtr.Zero) throw new ObjectDisposedException("com");
      IntPtr f = Marshal.ReadIntPtr(Marshal.ReadIntPtr(o), slot * IntPtr.Size);
      var k = new KeyValuePair<IntPtr, Type>(f, typeof(T));
      lock (cache) {
        Delegate d;
        if (!cache.TryGetValue(k, out d)) cache[k] = d = Marshal.GetDelegateForFunctionPointer(f, typeof(T));
        return (T)(object)d;
      }
    }

    public static void Check(int hr, string what) {
      if (hr < 0) throw new Win32Exception(hr, what + " 0x" + hr.ToString("x8"));
    }

    public static void Free(ref IntPtr o) {
      if (o != IntPtr.Zero) { Marshal.Release(o); o = IntPtr.Zero; }
    }

    public static IntPtr As(IntPtr o, string iid) {
      var g = new Guid(iid);
      IntPtr r;
      Check(Marshal.QueryInterface(o, ref g, out r), "interface " + iid);
      return r;
    }
  }

  // Shapes of the calls. "Self" is always the object.
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallI(IntPtr self, int a);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallL(IntPtr self, long a);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallP(IntPtr self, IntPtr a);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallNone(IntPtr self);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallOutP(IntPtr self, out IntPtr a);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallOutI(IntPtr self, out int a);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallIOutP(IntPtr self, int a, out IntPtr b);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallPOutP(IntPtr self, IntPtr a, out IntPtr b);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallPP(IntPtr self, IntPtr a, IntPtr b);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallPI(IntPtr self, IntPtr a, int b);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallIPI(IntPtr self, int a, IntPtr b, int c);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallIP(IntPtr self, int a, IntPtr b);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallPPP(IntPtr self, IntPtr a, IntPtr b, out IntPtr c);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallView(IntPtr self, IntPtr res, IntPtr en, IntPtr desc, out IntPtr view);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CallPIOutP(IntPtr self, IntPtr a, int b, out IntPtr c);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void VoidOutP(IntPtr self, out IntPtr a);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void VoidPP(IntPtr self, IntPtr a, IntPtr b);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void VoidPRef(IntPtr self, IntPtr a, ref int b);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void VoidPIRef(IntPtr self, IntPtr a, int b, ref int c);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void VoidPII(IntPtr self, IntPtr a, int b, int c);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int Blt(IntPtr self, IntPtr vp, IntPtr view, int frame, int streams, IntPtr stream);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int SetU32(IntPtr self, ref Guid k, int v);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int SetU64(IntPtr self, ref Guid k, long v);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int SetGuid(IntPtr self, ref Guid k, ref Guid v);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int Activate(IntPtr self, ref Guid iid, out IntPtr o);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int SetValue(IntPtr self, ref Guid k, ref Variant v);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int LockBuf(IntPtr self, out IntPtr p, out int max, out int cur);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int ProcessOut(IntPtr self, int flags, int n, IntPtr bufs, out int status);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int StreamInfo(IntPtr self, int id, out OutInfo info);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int Acquire(IntPtr self, int ms, out FrameInfo info, out IntPtr res);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int PointerShape(IntPtr self, int size, IntPtr buf, out int need, out ShapeInfo info);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int ResetDevice(IntPtr self, IntPtr dev, int token);

  [StructLayout(LayoutKind.Sequential)] struct OutInfo { public int Flags, Size, Align; }
  [StructLayout(LayoutKind.Sequential)] struct FrameInfo {
    public long Present, Mouse;
    public int Accumulated, Coalesced, Protected, X, Y, Visible, Meta, ShapeSize;
  }
  [StructLayout(LayoutKind.Sequential)] struct ShapeInfo { public int Type, Width, Height, Pitch, HotX, HotY; }
  [StructLayout(LayoutKind.Explicit, Size = 24)] struct Variant {
    [FieldOffset(0)] public short Type;
    [FieldOffset(8)] public int Int;
    public static Variant U32(int v) { var r = new Variant(); r.Type = 19; r.Int = v; return r; }
    public static Variant Bool(bool v) { var r = new Variant(); r.Type = 11; r.Int = v ? 0xffff : 0; return r; }
  }
  [StructLayout(LayoutKind.Sequential)] struct TexDesc {
    public int Width, Height, Mips, Array, Format, Samples, Quality, Usage, Bind, Cpu, Misc;
  }
  [StructLayout(LayoutKind.Sequential)] struct TypeInfo { public Guid Major, Sub; }

  static class Api {
    [DllImport("mfplat.dll")] public static extern int MFStartup(int v, int f);
    [DllImport("mfplat.dll")] public static extern int MFCreateMediaType(out IntPtr t);
    [DllImport("mfplat.dll")] public static extern int MFCreateSample(out IntPtr s);
    [DllImport("mfplat.dll")] public static extern int MFCreateDXGIDeviceManager(out int token, out IntPtr m);
    [DllImport("mfplat.dll")] public static extern int MFCreateDXGISurfaceBuffer(ref Guid iid, IntPtr tex, int sub, bool bottomUp, out IntPtr b);
    [DllImport("mfplat.dll")] public static extern int MFTEnumEx(Guid cat, uint flags, IntPtr inT, ref TypeInfo outT, out IntPtr acts, out int n);
    [DllImport("d3d11.dll")] public static extern int D3D11CreateDevice(IntPtr ad, int type, IntPtr sw, int flags, IntPtr levels, int n, int sdk, out IntPtr dev, out int level, out IntPtr ctx);
    [DllImport("dxgi.dll")] public static extern int CreateDXGIFactory1(ref Guid iid, out IntPtr f);
    // Real screen points, not the ones Windows makes up for programs that don't know about scaling.
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr c);
    [DllImport("winmm.dll")] public static extern int timeBeginPeriod(int ms);
    [DllImport("winmm.dll")] public static extern int timeEndPeriod(int ms);
    [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);
  }
}

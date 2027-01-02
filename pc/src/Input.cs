// The phone's touches and keys, given to Windows as a mouse and a keyboard.
// A program without administrator rights can't reach windows that have them (Task Manager): Windows drops it silently.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Reach {
  sealed class Input {
    [StructLayout(LayoutKind.Sequential)] struct Mouse { public int X, Y, Data, Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)] struct Keyb { public short Vk, Scan; public int Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Explicit)] struct One { [FieldOffset(0)] public int Type; [FieldOffset(8)] public Mouse M; [FieldOffset(8)] public Keyb K; }
    [DllImport("user32.dll", SetLastError = true)] static extern int SendInput(int n, One[] i, int size);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll")] static extern short VkKeyScan(char c);
    [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);

    // Where the picture is on the desk of all screens. Set by the capture.
    public static int Left, Top, Width = 1920, Height = 1080;

    readonly HashSet<int> keys = new HashSet<int>();
    readonly HashSet<int> buttons = new HashSet<int>();
    bool any; uint last; int lastX, lastY;
    public uint Last { get { return Thread.VolatileRead(ref last); } }      // the newest of the phone's moves that Windows has

    static bool Send(params One[] i) {
      if (Moved()) Follow();
      if (SendInput(i.Length, i, Marshal.SizeOf(typeof(One))) == i.Length) return true;
      return Follow() && SendInput(i.Length, i, Marshal.SizeOf(typeof(One))) == i.Length;
    }

    // Windows has several desktops: the person's, and its own one for the lock and sign-in screen. A thread sees and reaches only the one
    // it is attached to. Only a part of Windows (Reach as a service) may go to the other.
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr OpenInputDesktop(int f, bool inherit, int access);
    [DllImport("user32.dll", SetLastError = true)] static extern bool SetThreadDesktop(IntPtr h);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetUserObjectInformation(IntPtr h, int i, byte[] b, int n, out int need);
    [ThreadStatic] static IntPtr mine; [ThreadStatic] static string name; [ThreadStatic] static int looked;
    public static bool Service = false;
    public static bool Follow() {
      if (!Service) return false;
      var h = OpenInputDesktop(0, false, 0x10000000);
      if (h == IntPtr.Zero) return false;
      if (!SetThreadDesktop(h)) { CloseDesktop(h); return false; }
      if (mine != IntPtr.Zero) CloseDesktop(mine);
      mine = h; name = Name(h);
      return true;
    }
    static string Name(IntPtr h) { var b = new byte[256]; int n; return GetUserObjectInformation(h, 2, b, b.Length, out n) ? System.Text.Encoding.Unicode.GetString(b, 0, Math.Max(0, n - 2)) : ""; }
    // Whether Windows shows another desktop than this thread is on. Asked 10 times a second at most.
    static bool Moved() {
      if (!Service || Environment.TickCount - looked < 100 && mine != IntPtr.Zero) return false;
      looked = Environment.TickCount;
      return Desktop() != name;
    }
    public static string Desktop() {
      var h = OpenInputDesktop(0, false, 1); if (h == IntPtr.Zero) return null;
      var n = Name(h); CloseDesktop(h); return n;
    }
    static One M(int flags, int x, int y, int data) { var o = new One(); o.M.Flags = flags; o.M.X = x; o.M.Y = y; o.M.Data = data; return o; }

    public static void WakeScreen() { Send(M(1, 1, 0, 0), M(1, -1, 0, 0)); }

    // u32 number, u8 how, two i32. how 0: a place on the picture, 0 to 65535 each way. how 1: everything the finger
    // has moved since the start, in sixteenths of a point, so a packet that got lost costs nothing.
    public void Move(Reader r) {
      uint n = r.U32(); int how = r.U8(), a = r.I32(), b = r.I32();
      if (r.Bad) return;
      lock (keys) {
        if (any && (int)(n - last) <= 0) return;
        if (how == 0) Place(a, b);
        else {
          int dx = (a - lastX) / 16, dy = (b - lastY) / 16;
          lastX += dx * 16; lastY += dy * 16;
          if (dx != 0 || dy != 0) Glide(dx, dy);
        }
        any = true; Thread.VolatileWrite(ref last, n);
      }
    }

    [DllImport("user32.dll")] static extern bool GetCursorPos(out Pt p);
    [StructLayout(LayoutKind.Sequential)] struct Pt { public int X, Y; }
    // Where the pointer is on the picture, right now. The capture hears of it only with the next picture.
    public static bool Where(out int x, out int y) { Pt p; bool ok = GetCursorPos(out p); x = Math.Max(0, p.X - Left); y = Math.Max(0, p.Y - Top); return ok && x < Width && y < Height; }
    // Moved by place: Windows' own pointer acceleration would otherwise come on top of the phone's.
    static void Glide(int dx, int dy) {
      Pt p;
      if (!GetCursorPos(out p)) return;
      int x = Math.Max(Left, Math.Min(Left + Width - 1, p.X + dx)), y = Math.Max(Top, Math.Min(Top + Height - 1, p.Y + dy));
      Desk(x, y);
    }
    static void Place(int a, int b) {
      a = Math.Max(0, Math.Min(65535, a)); b = Math.Max(0, Math.Min(65535, b));
      Desk(Left + (int)((long)a * (Width - 1) / 65535), Top + (int)((long)b * (Height - 1) / 65535));
    }
    public static bool PlaceAt(int x, int y) { return Desk(x, y); }
    static bool Desk(int x, int y) {
      int vx = GetSystemMetrics(76), vy = GetSystemMetrics(77), vw = GetSystemMetrics(78), vh = GetSystemMetrics(79);
      // Windows cuts the fraction off, so aim at the middle of the point.
      return Send(M(0x8000 | 0x4000 | 1, (int)(((x - vx) * 65536L + 32768) / vw), (int)(((y - vy) * 65536L + 32768) / vh), 0));
    }

    // u8 button, u8 down, then a place like in Move.
    public void Button(Reader r) {
      int b = r.U8(); bool down = r.U8() != 0;
      if (r.Bad || b > 2) return;
      Move(r);
      lock (keys) { if (down) buttons.Add(b); else if (!buttons.Remove(b)) return; }
      Press(b, down);
    }
    static void Press(int b, bool down) { Send(M((down ? 2 : 4) << (b * 2), 0, 0, 0)); }

    public void Wheel(int dx, int dy) {
      if (dy != 0) Send(M(0x800, 0, 0, dy));
      if (dx != 0) Send(M(0x1000, 0, 0, dx));
    }

    public void Key(int vk, bool down) {
      if (vk <= 0 || vk > 254) return;
      lock (keys) { if (down) keys.Add(vk); else keys.Remove(vk); }
      PressKey(vk, down);
    }
    static void PressKey(int vk, bool down) {
      var o = new One(); o.Type = 1; o.K.Vk = (short)vk; o.K.Scan = (short)MapVirtualKey((uint)vk, 0);
      bool far = vk >= 0x21 && vk <= 0x2e || vk == 0x5b || vk == 0x5c || vk == 0x5d || vk == 0xa3 || vk == 0xa5;
      o.K.Flags = (far ? 1 : 0) | (down ? 0 : 2);
      Send(o);
    }

    // Written as letters, whatever the PC's keyboard is set to: Arabic and English both arrive.
    public void Text(string s) {
      bool held;
      lock (keys) held = keys.Contains(0x11) || keys.Contains(0x12) || keys.Contains(0x5b);
      foreach (char c in s) {
        if (c == '\n' || c == '\r') { PressKey(13, true); PressKey(13, false); continue; }
        if (c == '\t') { PressKey(9, true); PressKey(9, false); continue; }
        if (held && c < 128) {         // Ctrl+C has to be the key, not the letter
          int vk = char.IsLetterOrDigit(c) ? char.ToUpperInvariant(c) : VkKeyScan(c) & 0xff;
          PressKey(vk, true); PressKey(vk, false); continue;
        }
        var d = new One(); d.Type = 1; d.K.Scan = (short)c; d.K.Flags = 4;
        var u = d; u.K.Flags = 4 | 2;
        Send(d, u);
      }
    }

    // No key or button may stay down when the phone is gone.
    public void ReleaseAll() {
      int[] k, b;
      lock (keys) { k = new List<int>(keys).ToArray(); b = new List<int>(buttons).ToArray(); keys.Clear(); buttons.Clear(); any = false; last = 0; lastX = lastY = 0; }
      foreach (int x in k) PressKey(x, false);
      foreach (int x in b) Press(x, false);
    }
  }
}

// The way through the air, as quick as Windows can make it: the picture's packets go before downloads (WMM's video class),
// and the Wi-Fi card doesn't look for other networks in between, which stops everything for a moment each time.
// Nothing is changed for good: both end with the handle, so also when this program ends in any way.
using System;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;

namespace Reach {
  sealed class Air : IDisposable {
    [StructLayout(LayoutKind.Sequential)] struct Ver { public short Major, Minor; }
    [DllImport("qwave.dll", SetLastError = true)] static extern bool QOSCreateHandle(ref Ver v, out IntPtr h);
    [DllImport("qwave.dll", SetLastError = true)] static extern bool QOSCloseHandle(IntPtr h);
    [DllImport("qwave.dll", SetLastError = true)] static extern bool QOSAddSocketToFlow(IntPtr h, IntPtr socket, byte[] to, int kind, int flags, ref uint flow);
    [DllImport("wlanapi.dll")] static extern int WlanOpenHandle(int v, IntPtr r, out int now, out IntPtr h);
    [DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr h, IntPtr r);
    [DllImport("wlanapi.dll")] static extern int WlanEnumInterfaces(IntPtr h, IntPtr r, out IntPtr list);
    [DllImport("wlanapi.dll")] static extern int WlanSetInterface(IntPtr h, byte[] id, int what, int size, ref int v, IntPtr r);
    [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr p);

    IntPtr qos, wlan;
    public string Done = "";

    public Air(Socket s, EndPoint to) {
      try { First(s, (IPEndPoint)to); } catch (DllNotFoundException) { } catch (EntryPointNotFoundException) { }
      try { Still(); } catch (DllNotFoundException) { } catch (EntryPointNotFoundException) { }
    }

    void First(Socket s, IPEndPoint to) {
      var v = new Ver(); v.Major = 1;
      if (!QOSCreateHandle(ref v, out qos)) { qos = IntPtr.Zero; return; }
      var a = new byte[16]; a[0] = 2; a[2] = (byte)(to.Port >> 8); a[3] = (byte)to.Port; Buffer.BlockCopy(to.Address.GetAddressBytes(), 0, a, 4, 4);
      uint flow = 0;
      if (QOSAddSocketToFlow(qos, s.Handle, a, 3, 2, ref flow)) Done += ", its packets go first";       // 3: audio and video, 2: at the program's own speed
    }

    void Still() {
      int now; IntPtr list;
      if (WlanOpenHandle(2, IntPtr.Zero, out now, out wlan) != 0) { wlan = IntPtr.Zero; return; }
      if (WlanEnumInterfaces(wlan, IntPtr.Zero, out list) != 0) return;
      try {
        int n = Marshal.ReadInt32(list);
        for (int i = 0; i < n; i++) {
          var id = new byte[16]; Marshal.Copy(new IntPtr(list.ToInt64() + 8 + i * 532L), id, 0, 16);
          int on = 1; if (WlanSetInterface(wlan, id, 3, 4, ref on, IntPtr.Zero) == 0 && Done.IndexOf("searching") < 0) Done += ", no searching for other networks";
        }
      } finally { WlanFreeMemory(list); }
    }

    public void Dispose() {
      if (qos != IntPtr.Zero) { QOSCloseHandle(qos); qos = IntPtr.Zero; }
      if (wlan != IntPtr.Zero) { WlanCloseHandle(wlan, IntPtr.Zero); wlan = IntPtr.Zero; }
    }
  }
}

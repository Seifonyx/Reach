// The clipboard, both ways: text, or one picture as PNG. What a password manager marks as private never leaves the PC.
using System;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace Reach {
  sealed class Clip : IDisposable {
    const int MostText = 1 << 20, MostPicture = 7 << 20;
    [DllImport("user32.dll")] static extern bool AddClipboardFormatListener(IntPtr h);
    [DllImport("user32.dll")] static extern int GetClipboardSequenceNumber();
    sealed class Ear : NativeWindow { public Action Heard; protected override void WndProc(ref Message m) { if (m.Msg == 0x31d) Heard(); base.WndProc(ref m); } }
    readonly Action<byte[], int> send; readonly Thread thread; Control home; int mine = -1;
    readonly ManualResetEvent ready = new ManualResetEvent(false);

    public Clip(Action<byte[], int> send) { this.send = send; thread = new Thread(Run); thread.SetApartmentState(ApartmentState.STA); thread.IsBackground = true; thread.Name = "clipboard"; thread.Start(); ready.WaitOne(5000); }
    void Run() {
      home = new Control(); var h = home.Handle;
      var e = new Ear(); var p = new CreateParams(); p.Parent = (IntPtr)(-3); e.CreateHandle(p);
      e.Heard = () => { if (GetClipboardSequenceNumber() != mine) { var m = Read(); if (m != null) send(m, Way.Bulk); } };
      AddClipboardFormatListener(e.Handle);
      ready.Set();
      Application.Run();
    }
    void There(Action a) { try { home.BeginInvoke(a); } catch (InvalidOperationException) { } }

    static bool Private(IDataObject d) {
      if (d.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing") || d.GetDataPresent("Clipboard Viewer Ignore")) return true;
      var s = d.GetData("CanIncludeInClipboardHistory") as MemoryStream;
      return s != null && s.Length >= 4 && s.ReadByte() == 0;
    }
    static byte[] Read() {
      for (int i = 0; i < 5; i++) try {
        var d = Clipboard.GetDataObject();
        if (d == null || Private(d)) return null;
        if (d.GetDataPresent(DataFormats.UnicodeText)) {
          var s = d.GetData(DataFormats.UnicodeText) as string;
          if (string.IsNullOrEmpty(s)) return null;
          var b = Encoding.UTF8.GetBytes(s);
          return b.Length > MostText ? null : new Writer(Say.PcClip).U8(0).Raw(b).Done();
        }
        var png = d.GetDataPresent("PNG") ? d.GetData("PNG") as MemoryStream : null;
        byte[] p = png != null ? png.ToArray() : null;
        if (p == null && Clipboard.ContainsImage()) using (var x = Clipboard.GetImage()) if (x != null) p = Shell.Png(x);
        return p == null || p.Length > MostPicture ? null : new Writer(Say.PcClip).U8(1).Raw(p).Done();
      } catch (ExternalException) { Thread.Sleep(40); }      // another program has it open
      return null;
    }
    public void Get(Action<byte[], int> to, Action none, Action done) { There(() => { var m = Read(); if (m == null) none(); else { to(m, Way.Bulk); done(); } }); }
    public void Put(int kind, byte[] d) {
      if (d.Length == 0) return;
      There(() => {
        for (int i = 0; i < 5; i++) try {
          if (kind == 0) Clipboard.SetText(Encoding.UTF8.GetString(d).Replace("\r\n", "\n").Replace("\n", "\r\n"));
          else using (var m = new MemoryStream(d)) using (var x = Image.FromStream(m)) { var o = new DataObject(); o.SetImage(x); o.SetData("PNG", false, new MemoryStream(d)); Clipboard.SetDataObject(o, true); }
          mine = GetClipboardSequenceNumber(); return;
        } catch (ExternalException) { Thread.Sleep(40); } catch (ArgumentException) { return; }
      });
    }
    public void Dispose() { There(Application.ExitThread); }
  }
}

// Reach on the PC: the window, the icon beside the clock, and the note on the screen while a phone is connected.
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

[assembly: AssemblyTitle("Reach")]
[assembly: AssemblyProduct("Reach")]
[assembly: AssemblyVersion("0.3.0")]

namespace Reach {
  static class Program {
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int pid);
    // Tries the way from outside without this PC's screen or input: a made picture, a store of its own, 5 minutes at most.
    // Reach.exe -trial <folder>: writes a made-up phone's key and this trial's own into <folder>\key.txt
    static int Trial(string folder) {          // and a code for pairing in code.txt
      Directory.CreateDirectory(folder);
      Log.File = System.IO.Path.Combine(folder, "trial.log");
      var store = new Store(folder); var file = System.IO.Path.Combine(folder, "key.txt");
      if (!File.Exists(file)) {
        var phone = Key.Make(); store.Add(phone.Public, "Trial");
        File.WriteAllText(file, BitConverter.ToString(Bytes.Join(Bytes.Slice(phone.Save(), 64, 32), store.Me.Public)).Replace("-", "").ToLowerInvariant());
      }
      Host host; try { host = new Host(store, Host.Port); } catch (System.Net.Sockets.SocketException) { return 2; }     // Reach itself is running: only the key was made
      using (host) {
        host.Synthetic = true; Pipe.Busy = true;
        using (var meet = new Meet(host, store)) {
          host.Changed += meet.Look;
          File.WriteAllText(System.IO.Path.Combine(folder, "code.txt"), host.StartPairing());
          for (int i = 0; i < 300 && !File.Exists(System.IO.Path.Combine(folder, "stop")); i++) Thread.Sleep(1000);
        }
      }
      return 0;
    }

    [STAThread] static int Main(string[] args) {
      if (args.Length == 2 && args[0] == "-trial") return Trial(args[1]);
      bool first;
      using (var one = new Mutex(true, "Local\\Reach.PC", out first))
      using (var show = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\Reach.PC.Show")) {
        if (!first) { AllowSetForegroundWindow(-1); show.Set(); return 0; }   // the running one may come to the front
        Directory.CreateDirectory(Store.Folder);
        Log.File = System.IO.Path.Combine(Store.Folder, "reach.log");
        AppDomain.CurrentDomain.UnhandledException += (s, e) => Log.Write("stopped: " + e.ExceptionObject);
        Store store; Host host;
        try { store = new Store(Store.Folder); host = new Host(store, Host.Port); }
        catch (Exception e) {
          Log.Write("can't start: " + e.Message);
          MessageBox.Show("Reach can't start: " + e.Message, "Reach", MessageBoxButton.OK, MessageBoxImage.Error);
          return 1;
        }
        var meet = new Meet(host, store);
        host.Changed += meet.Look;
        var app = new Application(); app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
        var ui = new Ui(app, store, host); ui.Meet = meet; meet.Changed = ui.Later; ui.Refresh();
        ThreadPool.RegisterWaitForSingleObject(show, (o, t) => app.Dispatcher.BeginInvoke(new Action(ui.Show)), null, -1, false);
        if (Array.IndexOf(args, "-quiet") < 0) ui.Show();
        app.Run();
        ui.Close();
        meet.Dispose();
        host.Dispose();
        Log.Write("closed");
        return 0;
      }
    }
  }

  sealed class Ui {
    readonly Application app; readonly Store store; readonly Host host;
    readonly Window win; readonly Forms.NotifyIcon tray; readonly Window note; readonly TextBlock noteText;
    bool leaving;
    public Meet Meet;
    T Get<T>(string n) where T : class { return win.FindName(n) as T; }
    static Brush Paint(string c) { return (Brush)new BrushConverter().ConvertFromString(c); }

    public Ui(Application app, Store store, Host host) {
      this.app = app; this.store = store; this.host = host;
      var res = Assembly.GetExecutingAssembly();
      using (var s = res.GetManifestResourceStream("Window.xaml")) win = (Window)XamlReader.Load(s);
      using (var s = res.GetManifestResourceStream("Reach.ico")) win.Icon = System.Windows.Media.Imaging.BitmapFrame.Create(s, System.Windows.Media.Imaging.BitmapCreateOptions.None, System.Windows.Media.Imaging.BitmapCacheOption.OnLoad);
      win.Closing += (s, e) => { if (!leaving) { e.Cancel = true; host.StopPairing(); win.Hide(); } };
      win.StateChanged += (s, e) => app.Dispatcher.BeginInvoke(new Action(BringBack), DispatcherPriority.ApplicationIdle);
      win.SourceInitialized += (s, e) => { int on = 1; DwmSetWindowAttribute(new WindowInteropHelper(win).Handle, 20, ref on, 4); };
      Get<Button>("Pair").Click += (s, e) => host.StartPairing();
      Get<Button>("PairStop").Click += (s, e) => host.StopPairing();
      Get<Button>("End").Click += (s, e) => host.Disconnect();

      tray = new Forms.NotifyIcon();
      using (var s = res.GetManifestResourceStream("Reach.ico")) tray.Icon = new System.Drawing.Icon(s, Forms.SystemInformation.SmallIconSize);
      var menu = new Forms.ContextMenuStrip();
      menu.Items.Add("Open Reach", null, (s, e) => Show());
      menu.Items.Add("Disconnect", null, (s, e) => host.Disconnect());
      menu.Items.Add("Quit", null, (s, e) => { leaving = true; app.Shutdown(); });
      menu.Opening += (s, e) => menu.Items[1].Enabled = host.Connected != null;
      tray.ContextMenuStrip = menu;
      tray.MouseClick += (s, e) => { if (e.Button == Forms.MouseButtons.Left) Show(); };
      tray.Visible = true;

      note = MakeNote(out noteText);
      host.Changed += Later;
      var t = new DispatcherTimer(); t.Interval = TimeSpan.FromSeconds(1); t.Tick += (s, e) => { if (win.IsVisible && shownCode) Refresh(); }; t.Start();
      Refresh();
    }
    bool shownCode;

    public void Show() {
      win.Show();
      if (win.WindowState == WindowState.Minimized) win.WindowState = WindowState.Normal;
      BringBack();
      win.Activate();
      SetForegroundWindow(new WindowInteropHelper(win).Handle);
    }
    // On 1 January 2027 the window was found at -32000,-32000, shown and not minimized, so nobody could see it. What put it
    // there isn't known: the log says so if it happens again.
    void BringBack() {
      var h = new WindowInteropHelper(win).Handle;
      Rect4 r;
      if (h == IntPtr.Zero || !win.IsVisible || win.WindowState == WindowState.Minimized || !GetWindowRect(h, out r)) return;
      var box = System.Drawing.Rectangle.FromLTRB(r.L, r.T, r.R, r.B);
      foreach (var s in Forms.Screen.AllScreens) { var x = System.Drawing.Rectangle.Intersect(s.WorkingArea, box); if (x.Width >= 120 && x.Height >= 60) return; }
      var a = Forms.Screen.PrimaryScreen.WorkingArea;
      SetWindowPos(h, IntPtr.Zero, a.Left + (a.Width - box.Width) / 2, a.Top + (a.Height - box.Height) / 2, 0, 0, 1 | 4);
      Log.Write("the window was off the screen at " + r.L + "," + r.T + " and was brought back");
    }
    struct Rect4 { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect4 r);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, int f);
    public void Close() { tray.Visible = false; tray.Dispose(); }

    public void Later() { app.Dispatcher.BeginInvoke(new Action(Refresh)); }
    public void Refresh() {
      string who = host.Connected, code = host.PairingCode;
      var phones = store.Devices;
      Get<TextBlock>("State").Text = who != null ? who + " is connected" : phones.Count == 0 ? "No phone paired yet" : "Ready";
      Get<TextBlock>("Detail").Text = who != null ? "It sees this screen and uses the mouse and keyboard." : phones.Count == 0 ? "Pair your iPhone once. After that it connects by itself." : Meet != null && Meet.Listening ? "Your phone can connect from home and from anywhere else." : "Your phone can connect at home. From elsewhere it can't right now: this PC has no internet connection.";
      Get<Ellipse>("Dot").Fill = Paint(who != null ? "#7DB8FF" : phones.Count == 0 ? "#6B7280" : "#6FD08C");
      Get<Button>("End").Visibility = who != null ? Visibility.Visible : Visibility.Collapsed;
      Get<Border>("PairCard").Visibility = code != null ? Visibility.Visible : Visibility.Collapsed;
      Get<Button>("Pair").Visibility = code == null ? Visibility.Visible : Visibility.Collapsed;
      shownCode = code != null;
      if (code != null) { Get<TextBlock>("PairCode").Text = code; int s = host.PairingSeconds; Get<TextBlock>("PairLeft").Text = "Works for " + s / 60 + ":" + (s % 60).ToString("00"); }
      var list = Get<StackPanel>("Phones");
      list.Children.Clear();
      foreach (var d0 in phones) {
        var d = d0;
        var remove = new Button(); remove.Content = "Remove"; remove.Style = (Style)win.Resources["Quiet"];
        DockPanel.SetDock(remove, Dock.Right);
        remove.Click += (s, e) => { if (MessageBox.Show(win, "Remove " + d.Name + "? It has to be paired again before it can connect.", "Reach", MessageBoxButton.OKCancel) == MessageBoxResult.OK) host.Forget(d); };
        var name = new TextBlock(); name.Text = d.Name; name.FontWeight = FontWeights.SemiBold; name.TextTrimming = TextTrimming.CharacterEllipsis;
        var since = new TextBlock(); since.Text = "Paired " + d.Since.ToLocalTime().ToString("d MMMM yyyy"); since.Foreground = Paint("#9EA6B5"); since.FontSize = 12;
        var texts = new StackPanel(); texts.Children.Add(name); texts.Children.Add(since);
        var row = new DockPanel(); row.Children.Add(remove); row.Children.Add(texts);
        var card = new Border(); card.Style = (Style)win.Resources["Card"]; card.Child = row; card.Padding = new Thickness(18, 12, 14, 12);
        list.Children.Add(card);
      }
      tray.Text = who != null ? "Reach: a phone is connected" : "Reach";
      if (who != null) { noteText.Text = who + " is connected"; if (!note.IsVisible) { note.Show(); Place(); } } else note.Hide();
    }

    // Always on top while someone is connected, and left out of the picture the phone gets.
    Window MakeNote(out TextBlock text) {
      var w = new Window();
      w.WindowStyle = WindowStyle.None; w.AllowsTransparency = true; w.Background = Brushes.Transparent; w.Topmost = true; w.ShowInTaskbar = false; w.ShowActivated = false;
      w.SizeToContent = SizeToContent.WidthAndHeight; w.ResizeMode = ResizeMode.NoResize;
      text = new TextBlock(); text.Foreground = Paint("#F2F4F8"); text.FontSize = 13; text.VerticalAlignment = VerticalAlignment.Center; text.Margin = new Thickness(8, 0, 12, 0);
      var dot = new Ellipse(); dot.Width = dot.Height = 8; dot.Fill = Paint("#7DB8FF"); dot.VerticalAlignment = VerticalAlignment.Center;
      var end = new Button(); end.Content = "Disconnect"; end.Style = (Style)win.Resources["Quiet"]; end.Height = 26; end.FontSize = 12; end.Click += (s, e) => host.Disconnect();
      var row = new StackPanel(); row.Orientation = Orientation.Horizontal; row.Children.Add(dot); row.Children.Add(text); row.Children.Add(end);
      var b = new Border(); b.Background = Paint("#F01E2127"); b.CornerRadius = new CornerRadius(0, 0, 12, 12); b.Padding = new Thickness(14, 6, 6, 6); b.Child = row;
      w.Content = b;
      w.SourceInitialized += (s, e) => {
        var h = new WindowInteropHelper(w).Handle;
        SetWindowDisplayAffinity(h, 0x11);
        SetWindowLong(h, -20, GetWindowLong(h, -20) | 0x08000000 | 0x80);     // never takes the keyboard, not in Alt+Tab
      };
      w.SizeChanged += (s, e) => Place();
      return w;
    }
    void Place() { note.Left = (SystemParameters.PrimaryScreenWidth - note.ActualWidth) / 2; note.Top = 0; }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int n);
    [DllImport("user32.dll")] static extern bool SetWindowDisplayAffinity(IntPtr h, int a);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
  }
}

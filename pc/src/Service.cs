// Reach as a part of Windows, for the lock and sign-in screen and for windows that run as administrator. Three parts:
//   -service   started by Windows, before anyone signs in. Only keeps the next one running on the screen in use.
//   -desk      with Windows' rights: the connection, the picture, mouse and keyboard.
//   (none)     with the person's rights: the window, files, apps, clipboard, sound. Talks to -desk through a pipe.
// The program lies in Program Files, where only administrators can change it: nobody else can slip in something of theirs.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text;
using System.Threading;

namespace Reach {
  static class Launch {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Start { public int Size; public string A, Desktop, B; public int X, Y, W, H, C, D, E, Flags; public short Show, F; public IntPtr G, In, Out, Err; }
    [StructLayout(LayoutKind.Sequential)] struct Made { public IntPtr Process, Thread; public int Pid, Tid; }
    [DllImport("kernel32.dll")] public static extern int WTSGetActiveConsoleSessionId();
    [DllImport("wtsapi32.dll", SetLastError = true)] static extern bool WTSQueryUserToken(int session, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, int a, out IntPtr t);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool DuplicateTokenEx(IntPtr t, int a, IntPtr s, int level, int type, out IntPtr n);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr t, int c, ref int v, int n);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessAsUser(IntPtr t, string app, StringBuilder cmd, IntPtr a, IntPtr b, bool inherit, int flags, IntPtr env, string dir, ref Start s, out Made m);
    [DllImport("userenv.dll", SetLastError = true)] static extern bool CreateEnvironmentBlock(out IntPtr e, IntPtr t, bool inherit);
    [DllImport("userenv.dll")] static extern bool DestroyEnvironmentBlock(IntPtr e);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(int a, bool i, int pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int f, StringBuilder b, ref int n);
    public static string PathOf(int pid) {
      var p = OpenProcess(0x1000, false, pid); if (p == IntPtr.Zero) return null;
      try { var b = new StringBuilder(1000); int n = b.Capacity; return QueryFullProcessImageName(p, 0, b, ref n) ? b.ToString() : null; } finally { CloseHandle(p); }
    }
    public static string Me { get { return Assembly.GetExecutingAssembly().Location; } }

    static Process Run(IntPtr token, string arguments) {
      IntPtr env; if (!CreateEnvironmentBlock(out env, token, false)) env = IntPtr.Zero;
      try {
        var s = new Start(); s.Size = Marshal.SizeOf(s); s.Desktop = "winsta0\\default"; Made m;
        if (!CreateProcessAsUser(token, Me, new StringBuilder("\"" + Me + "\" " + arguments), IntPtr.Zero, IntPtr.Zero, false, 0x400, env, Path.GetDirectoryName(Me), ref s, out m)) throw new System.ComponentModel.Win32Exception();
        try { return Process.GetProcessById(m.Pid); } finally { CloseHandle(m.Process); CloseHandle(m.Thread); }
      } finally { if (env != IntPtr.Zero) DestroyEnvironmentBlock(env); }
    }
    // With Windows' own rights, on the screen of that session.
    public static Process AsWindows(int session, string arguments) {
      IntPtr mine, t;
      if (!OpenProcessToken(GetCurrentProcess(), 0xf01ff, out mine)) throw new System.ComponentModel.Win32Exception();
      try {
        if (!DuplicateTokenEx(mine, 0xf01ff, IntPtr.Zero, 2, 1, out t)) throw new System.ComponentModel.Win32Exception();
        try { if (!SetTokenInformation(t, 12, ref session, 4)) throw new System.ComponentModel.Win32Exception(); return Run(t, arguments); } finally { CloseHandle(t); }
      } finally { CloseHandle(mine); }
    }
    // With the rights of whoever is signed in there. null: nobody.
    public static Process AsPerson(int session, string arguments) {
      IntPtr t; if (!WTSQueryUserToken(session, out t)) return null;
      try { return Run(t, arguments); } finally { CloseHandle(t); }
    }
  }

  sealed class Service : ServiceBase {
    public const string Id = "Reach";
    volatile bool running = true; Process desk; Thread thread;
    public Service() { ServiceName = Id; CanShutdown = true; }
    public static bool Installed { get { try { using (var s = new ServiceController(Id)) { var x = s.Status; return true; } } catch (InvalidOperationException) { return false; } } }
    public static string LogFile { get { return Path.Combine(Store.ServiceFolder, "log", "reach.log"); } }

    protected override void OnStart(string[] a) { Log.File = LogFile; Log.Write("the service started"); thread = new Thread(Run); thread.Start(); }
    protected override void OnStop() { End(); }
    protected override void OnShutdown() { End(); }
    void End() { running = false; if (thread != null) thread.Join(6000); Log.Write("the service stopped"); }

    void Run() {
      int session = -1, wait = 1; long began = 0, next = 0;
      while (running) {
        try {
          int now = Launch.WTSGetActiveConsoleSessionId();
          if (desk != null && (desk.HasExited || now != session)) {
            if (!desk.HasExited) Quit(desk);
            else if (Clock.Ms - began < 20000) { wait = Math.Min(30, wait * 2); next = Clock.Ms + wait * 1000; } else wait = 1;
            desk.Dispose(); desk = null;
          }
          if (desk == null && now != -1 && Clock.Ms >= next) { session = now; began = Clock.Ms; desk = Launch.AsWindows(now, "-desk " + Process.GetCurrentProcess().Id); }
        } catch (Exception e) { Log.Write("service: " + e.Message); next = Clock.Ms + 5000; }
        Thread.Sleep(500);
      }
      if (desk != null) try { Quit(desk); } catch (Exception) { }
    }
    static void Quit(Process p) { using (var q = new EventWaitHandle(false, EventResetMode.ManualReset, "Global\\Reach.Desk.Quit." + p.Id)) q.Set(); if (!p.WaitForExit(3000)) p.Kill(); }

    // The part on the screen. Ends with the service.
    public static int Desk(int service) {
      Log.File = LogFile;
      AppDomain.CurrentDomain.UnhandledException += (s, e) => Log.Write("stopped: " + e.ExceptionObject);
      int session = Process.GetCurrentProcess().SessionId, me = Process.GetCurrentProcess().Id;
      Input.Service = true;
      using (var quit = Quitting(me))
      using (var over = Process.GetProcessById(service)) {
        Core core = null;
        for (int i = 0; core == null; i++) {
          try { core = new Core(new Store(Store.ServiceFolder, true), Store.ServiceFolder, false); }
          catch (System.Net.Sockets.SocketException) { if (i == 0) Log.Write("the port is taken, trying again"); if (i > 20) return 1; Thread.Sleep(500); }
        }
        using (core) using (var line = new Server(core, session)) {
          Power.BeforeSleep = () => core.Disconnect();
          Process person = null; long next = 0;
          while (!quit.WaitOne(1000) && !over.HasExited) {
            if (line.There || Clock.Ms < next) continue;
            try { next = Clock.Ms + 15000; if (person != null && person.HasExited) { person.Dispose(); person = null; } if (person == null) person = Launch.AsPerson(session, "-quiet"); }
            catch (Exception e) { Log.Write("the person's part: " + e.Message); }
          }
        }
      }
      return 0;
    }
    static EventWaitHandle Quitting(int pid) { return new EventWaitHandle(false, EventResetMode.ManualReset, "Global\\Reach.Desk.Quit." + pid); }

    // ---- putting it there and taking it away. Both need administrator rights.

    public static string Folder { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Reach"); } }
    public static string Program { get { return Path.Combine(Folder, "Reach.exe"); } }
    const string Rule = "Reach (iPhone on the home Wi-Fi)";
    static readonly StringBuilder told = new StringBuilder();
    static int Tool(string name, string arguments, bool must = true) {
      var i = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, name), arguments); i.UseShellExecute = false; i.CreateNoWindow = true; i.RedirectStandardOutput = true;
      using (var p = Process.Start(i)) {
        var o = p.StandardOutput.ReadToEnd(); p.WaitForExit();
        if (must && p.ExitCode != 0) throw new InvalidOperationException(name + " " + arguments.Split(' ')[0] + ": " + o.Trim());
        return p.ExitCode;
      }
    }
    static void StopAll() {
      if (Installed) using (var s = new ServiceController(Id)) if (s.Status != ServiceControllerStatus.Stopped) { s.Stop(); s.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(15)); }
      foreach (var p in Process.GetProcessesByName("Reach")) using (p) {
        if (p.Id == Process.GetCurrentProcess().Id) continue;
        try { using (var q = new EventWaitHandle(false, EventResetMode.ManualReset, "Local\\Reach.PC.Quit." + p.Id)) q.Set(); if (!p.WaitForExit(3000)) { p.Kill(); p.WaitForExit(3000); } } catch (InvalidOperationException) { } catch (System.ComponentModel.Win32Exception) { }
      }
    }
    static void Closed(string folder, bool peopleRead) {
      var d = new DirectorySecurity(); d.SetAccessRuleProtection(true, false);
      var both = InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit;
      foreach (var w in new[] { WellKnownSidType.LocalSystemSid, WellKnownSidType.BuiltinAdministratorsSid }) d.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(w, null), FileSystemRights.FullControl, both, PropagationFlags.None, AccessControlType.Allow));
      if (peopleRead) d.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinUsersSid, null), FileSystemRights.ReadAndExecute, both, PropagationFlags.None, AccessControlType.Allow));
      d.SetOwner(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null));
      Directory.CreateDirectory(folder); Directory.SetAccessControl(folder, d);
    }
    static void Link(string file) {
      dynamic s = ((dynamic)Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"))).CreateShortcut(file);
      s.TargetPath = Program; s.WorkingDirectory = Folder; s.Description = "Control this PC from the iPhone"; s.Save();
    }
    static string Menu { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms), "Reach.lnk"); } }
    static void OldLinks() {
      foreach (var f in new[] { Environment.SpecialFolder.Programs, Environment.SpecialFolder.Startup }) try { File.Delete(Path.Combine(Environment.GetFolderPath(f), "Reach.lnk")); } catch (IOException) { }
    }

    public static int Install(string report) {
      try {
        StopAll();
        Closed(Store.ServiceFolder, false); Closed(Path.Combine(Store.ServiceFolder, "log"), true);
        string keys = Path.Combine(Store.ServiceFolder, "keys.dat");
        if (!File.Exists(keys) && File.Exists(Path.Combine(Store.Folder, "keys.dat"))) { Store.Move(new Store(Store.Folder), Store.ServiceFolder); told.AppendLine("the paired phones came along"); }
        Directory.CreateDirectory(Folder); File.Copy(Launch.Me, Program, true);
        Tool("netsh.exe", "advfirewall firewall delete rule name=\"" + Rule + "\"", false);
        Tool("netsh.exe", "advfirewall firewall add rule name=\"" + Rule + "\" dir=in action=allow program=\"" + Program + "\" protocol=UDP localport=" + Host.Port + " remoteip=localsubnet profile=private");
        if (!Installed) Tool("sc.exe", "create " + Id + " binPath= \"\\\"" + Program + "\\\" -service\" start= auto DisplayName= \"Reach\"");
        Tool("sc.exe", "description " + Id + " \"Lets the paired iPhone see and control this PC, also at the sign-in screen.\"");
        Tool("sc.exe", "failure " + Id + " reset= 86400 actions= restart/2000/restart/5000/restart/30000");
        OldLinks(); Link(Menu);
        using (var s = new ServiceController(Id)) { s.Start(); s.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(15)); }
        told.AppendLine("installed and running");
        return Report(report, 0);
      } catch (Exception e) { told.AppendLine("failed: " + e.GetType().Name + " " + e.Message); return Report(report, 1); }
    }
    public static int Uninstall(string report) {
      try {
        StopAll();
        if (Installed) Tool("sc.exe", "delete " + Id);
        Tool("netsh.exe", "advfirewall firewall delete rule name=\"" + Rule + "\"", false);
        File.Delete(Menu);
        if (Directory.Exists(Store.ServiceFolder)) Directory.Delete(Store.ServiceFolder, true);
        // This program may be the one in there, so Windows' own shell takes the folder away a moment later.
        var i = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"), "/c ping -n 3 127.0.0.1 >nul & rd /s /q \"" + Folder + "\""); i.UseShellExecute = false; i.CreateNoWindow = true; i.WorkingDirectory = Environment.SystemDirectory;
        if (Directory.Exists(Folder)) using (Process.Start(i)) { }
        told.AppendLine("removed");
        return Report(report, 0);
      } catch (Exception e) { told.AppendLine("failed: " + e.GetType().Name + " " + e.Message); return Report(report, 1); }
    }
    static int Report(string file, int code) { if (file != null) File.WriteAllText(file, told.ToString()); return code; }
  }
}

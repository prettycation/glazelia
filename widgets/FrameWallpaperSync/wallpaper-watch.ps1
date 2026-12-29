# The theme's one background helper, for as long as YASB runs. Started by FrameWallpaperSync, it starts a copy of
# itself on its own (-Watch with YASB's process) and exits, as YASB stops what it starts when it quits, and the copy
# must outlive YASB to give the taskbar back. The copy:
# - writes the main screen's wallpaper to -Out, then again each time it changes. It waits on Windows' notice that
#   HKCU\Control Panel\Desktop changed. The wallpaper is asked of Windows for the screen at (0, 0): with a different
#   wallpaper on each screen, the registry's WallPaper is one picture of all of them side by side. The registry's is
#   the fallback, when Windows has none to give.
# - while -State exists (FrameWelcome's taskbar.ps1 -Hide on writes it), hides Windows' taskbar again every
#   2 seconds, as Explorer shows it again when it restarts. taskbar.ps1 wakes it when it writes or deletes the file.
# - listens for foreground and window changes. Only a foreground app covering a whole monitor lowers its four
#   bars. Writes that monitor's origin or an empty string to fullscreen.txt for the automatic drawers.
# - once YASB is gone, after a quit or a crash, gives the taskbar back through taskbar.ps1 -Hide off, and exits;
#   not when another YASB starts within 5 seconds, as a reload does.
# Between those it waits, with next to no CPU, and keeps as little memory as it can.
param(
    [string]$Out,
    [string]$State,
    [int]$Watch = 0
)

if (-not $Watch) {
    # This script's parent is YASB, which started it
    $yasb = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-NonInteractive',
        '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Watch', $yasb, '-Out', "`"$Out`"",
        '-State', "`"$State`"")
    exit
}

Add-Type @"
using System;
using System.Collections.Generic;
using System.Text;
using System.Threading;
using System.Runtime.InteropServices;
public static class Native {
    [DllImport("advapi32.dll")]
    public static extern int RegNotifyChangeKeyValue(IntPtr key, bool subtree, uint filter, IntPtr ev, bool async);
    [DllImport("psapi.dll")]
    public static extern bool EmptyWorkingSet(IntPtr process);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string name);
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")]
    static extern bool ShowWindow(IntPtr window, int command);

    // The main screen's taskbar and the other screens' (SW_HIDE)
    public static void HideTaskbars() {
        foreach (var name in new[] { "Shell_TrayWnd", "Shell_SecondaryTrayWnd" })
            for (var window = FindWindowEx(IntPtr.Zero, IntPtr.Zero, name, null); window != IntPtr.Zero;
                    window = FindWindowEx(IntPtr.Zero, window, name, null))
                if (IsWindowVisible(window)) ShowWindow(window, 0);
    }
}
[StructLayout(LayoutKind.Sequential)] public struct WallRect { public int Left, Top, Right, Bottom; }
[ComImport, Guid("B92B56A9-8B55-4E14-9A89-0199BBB6F93B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IDesktopWallpaper {
    void SetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitorID, [MarshalAs(UnmanagedType.LPWStr)] string wallpaper);
    [return: MarshalAs(UnmanagedType.LPWStr)] string GetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitorID);
    [return: MarshalAs(UnmanagedType.LPWStr)] string GetMonitorDevicePathAt(uint monitorIndex);
    uint GetMonitorDevicePathCount();
    WallRect GetMonitorRECT([MarshalAs(UnmanagedType.LPWStr)] string monitorID);
}
[ComImport, Guid("C2CF3110-460E-4fc1-B9D0-8A1C0C9CC4BD")] public class DesktopWallpaperClass {}
public static class MainWallpaper {
    public static string Get() {
        var desktop = (IDesktopWallpaper)new DesktopWallpaperClass();
        for (uint i = 0; i < desktop.GetMonitorDevicePathCount(); i++) {
            string id = desktop.GetMonitorDevicePathAt(i);
            WallRect r = desktop.GetMonitorRECT(id);
            if (r.Left == 0 && r.Top == 0) return desktop.GetWallpaper(id);
        }
        return "";
    }
}
[StructLayout(LayoutKind.Sequential)] public struct MonitorInfo { public int Size; public WallRect Monitor, Work; public uint Flags; }
// Remember only windows we lowered. A second fullscreen window on the same
// screen needs no changes, and an empty desktop has nothing to restore.
public sealed class FrameState {
    readonly List<IntPtr> lowered = new List<IntPtr>();
    public void Update(IntPtr[] bars, Func<IntPtr, bool, bool> change) {
        for (int i = lowered.Count - 1; i >= 0; i--) {
            IntPtr bar = lowered[i];
            if (Array.IndexOf(bars, bar) < 0 && change(bar, false)) lowered.RemoveAt(i);
        }
        foreach (IntPtr bar in bars)
            if (!lowered.Contains(bar) && change(bar, true)) lowered.Add(bar);
    }
}

public sealed class Foreground {
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out WallRect rect);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetWindowText(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr window, int index);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr window, IntPtr after,
        int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int key, out WallRect rect, int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int key, out int value, int size);

    readonly FrameState frame = new FrameState();
    readonly uint yasb;
    readonly string file;
    readonly IntPtr[] handles;
    readonly Thread worker;
    string published;
    IntPtr foreground;
    bool dirty = true, fullscreen;
    const int Topmost = 8, ToolWindow = 0x80, Transparent = 0x20;
    static readonly IntPtr[] Empty = new IntPtr[0];

    public Foreground(uint process, string path, IntPtr processHandle) {
        yasb = process;
        file = path;
        handles = new[] { processHandle };
        worker = new Thread(Run) { IsBackground = true };
        worker.Start();
    }
    public void Join() { worker.Join(2000); }

    public static bool Covers(WallRect r, WallRect m) {
        return r.Left <= m.Left && r.Top <= m.Top && r.Right >= m.Right && r.Bottom >= m.Bottom;
    }
    // Qt rounds the bar position and its thickness separately at fractional DPI.
    // At 125% the bottom of a 10 DIP bar can be 1441 on a 1440 px screen.
    static bool Aligned(int a, int b) { return Math.Abs((long)a - b) <= 1; }
    public static int Edge(WallRect r, WallRect m) {
        int w = r.Right - r.Left, h = r.Bottom - r.Top;
        if (w <= 0 || h <= 0) return 0;
        if (Aligned(r.Top, m.Top) && Aligned(r.Bottom, m.Bottom) && w < h / 4)
            return Aligned(r.Left, m.Left) ? 1 : Aligned(r.Right, m.Right) ? 2 : 0;
        if (Aligned(r.Left, m.Left) && Aligned(r.Right, m.Right) && h < w / 4)
            return Aligned(r.Top, m.Top) ? 4 : Aligned(r.Bottom, m.Bottom) ? 8 : 0;
        return 0;
    }

    static uint Owner(IntPtr window) {
        uint process;
        return GetWindowThreadProcessId(window, out process) == 0 ? 0 : process;
    }
    static string ClassName(IntPtr window) {
        var name = new StringBuilder(128);
        GetClassName(window, name, name.Capacity);
        return name.ToString();
    }
    bool Fullscreen(out WallRect monitor) {
        monitor = new WallRect();
        IntPtr window = foreground;
        if (window == IntPtr.Zero || !Native.IsWindowVisible(window) || IsIconic(window) || Owner(window) == yasb)
            return false;
        string kind = ClassName(window);
        if (kind == "Progman" || kind == "WorkerW" || kind == "Shell_TrayWnd" || kind == "Shell_SecondaryTrayWnd" ||
                kind == "LeopardWMThumbnailHost" || kind == "LeopardWMFocusPlaceholder") return false;
        int cloaked;
        if (DwmGetWindowAttribute(window, 14, out cloaked, 4) == 0 && cloaked != 0) return false;
        var info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
        if (!GetMonitorInfo(MonitorFromWindow(window, 0), ref info)) return false;
        monitor = info.Monitor;
        // DWMWA_EXTENDED_FRAME_BOUNDS omits invisible resize margins.
        WallRect r;
        if (DwmGetWindowAttribute(window, 9, out r, 16) != 0 && !GetWindowRect(window, out r)) return false;
        return Covers(r, monitor);
    }

    bool IsBar(IntPtr window) {
        if (Owner(window) != yasb || (GetWindowLong(window, -20) & (ToolWindow | Transparent)) != ToolWindow ||
                !ClassName(window).StartsWith("Qt")) return false;
        var title = new StringBuilder(32);
        GetWindowText(window, title, title.Capacity);
        return title.ToString() == "YasbBar";
    }
    IntPtr[] Bars(WallRect monitor) {
        var bars = new List<IntPtr>();
        int edges = 0;
        IntPtr window = IntPtr.Zero;
        while ((window = Native.FindWindowEx(IntPtr.Zero, window, null, "YasbBar")) != IntPtr.Zero) {
            WallRect r;
            if (!IsBar(window) || !Native.IsWindowVisible(window) || !GetWindowRect(window, out r)) continue;
            int edge = Edge(r, monitor);
            if (edge == 0) continue;
            if ((edges & edge) != 0) return Empty;
            edges |= edge;
            bars.Add(window);
        }
        return edges == 15 ? bars.ToArray() : Empty;
    }

    bool Change(IntPtr bar, bool lower) {
        // A vanished/reused window is no longer ours to restore.
        if (!IsBar(bar)) return !lower;
        bool above = (GetWindowLong(bar, -20) & Topmost) != 0;
        if (above != lower) return !lower;
        // HWND_BOTTOM / HWND_TOPMOST. Keep geometry, focus, owner and reserved space.
        return SetWindowPos(bar, new IntPtr(lower ? 1 : -1), 0, 0, 0, 0, 0x213);
    }
    void Refresh() {
        foreground = GetForegroundWindow();
        WallRect m;
        fullscreen = Fullscreen(out m);
        frame.Update(fullscreen ? Bars(m) : Empty, Change);
        string origin = fullscreen ? m.Left + "," + m.Top : "";
        if (origin != published) {
            try { System.IO.File.WriteAllText(file, origin); published = origin; }
            catch (System.IO.IOException) {}
            catch (UnauthorizedAccessException) {}
        }
    }

    // Out-of-context WinEvents are delivered on the registering thread as it
    // pumps messages. Keep that thread separate from wallpaper and taskbar work.
    const uint Focus = 3, Minimize = 0x16, Restore = 0x17, Destroy = 0x8001, Hide = 0x8003,
        Location = 0x800B, Cloak = 0x8017, Uncloak = 0x8018;
    delegate void Callback(IntPtr hook, uint type, IntPtr window, int obj, int child, uint thread, uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint first, uint last, IntPtr mod,
        Callback callback, uint process, uint thread, uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("user32.dll")] static extern uint MsgWaitForMultipleObjectsEx(uint count, IntPtr[] handles,
        uint timeout, uint mask, uint flags);
    [DllImport("user32.dll")] static extern bool PeekMessage(IntPtr message, IntPtr window, uint first, uint last, uint flags);

    void Changed(IntPtr hook, uint type, IntPtr window, int obj, int child, uint thread, uint time) {
        if (dirty || obj != 0 || child != 0) return;
        // Same-window F11 and moves between screens need no focus change.
        // A layout reload may replace all four bars while fullscreen stays active.
        dirty = type == Focus || window == foreground || window == GetForegroundWindow() ||
            (fullscreen && (type == Destroy || Owner(window) == yasb));
    }

    void Run() {
        SetThreadDpiAwarenessContext(new IntPtr(-4)); // per-monitor v2, like Qt
        Callback callback = Changed;
        var hooks = new[] {
            SetWinEventHook(Focus, Focus, IntPtr.Zero, callback, 0, 0, 2),
            SetWinEventHook(Minimize, Restore, IntPtr.Zero, callback, 0, 0, 2),
            SetWinEventHook(Destroy, Hide, IntPtr.Zero, callback, 0, 0, 2),
            SetWinEventHook(Location, Location, IntPtr.Zero, callback, 0, 0, 2),
            SetWinEventHook(Cloak, Uncloak, IntPtr.Zero, callback, 0, 0, 2)
        };
        IntPtr message = Marshal.AllocHGlobal(64); // MSG, 32 or 64 bit
        try {
            // Never lower a frame if we cannot observe the corresponding exit.
            if (Array.IndexOf(hooks, IntPtr.Zero) >= 0) return;
            while (true) {
                // Bound each batch so even a busy queue cannot starve the process handle.
                for (int i = 0; i < 64 && PeekMessage(message, IntPtr.Zero, 0, 0, 1); i++) {}
                if (dirty) { dirty = false; Refresh(); }
                // SetWindowPos can deliver more events reentrantly. Otherwise wait indefinitely
                // for YASB to exit or for more input (QS_ALLINPUT, MWMO_INPUTAVAILABLE).
                uint result = MsgWaitForMultipleObjectsEx(1, handles, dirty ? 0u : 0xffffffffu, 0x04ff, 4);
                if (result == 0 || result == 0xffffffff) break;
            }
        } finally {
            foreach (IntPtr hook in hooks) if (hook != IntPtr.Zero) UnhookWinEvent(hook);
            GC.KeepAlive(callback);
            Marshal.FreeHGlobal(message);
        }
    }
}
"@

$yasb = Get-Process -Id $Watch -ErrorAction SilentlyContinue
if (-not $yasb) { exit }
# One copy only: FrameWallpaperSync starts another each time it loads again; a copy left from YASB's last run lets go
# as soon as that YASB is gone
$single = New-Object Threading.Mutex($false, 'Local\yasbelestia-watch')
try { if (-not $single.WaitOne(5000)) { exit } } catch [Threading.AbandonedMutexException] {}
$gone = New-Object Threading.ManualResetEvent $false
$gone.SafeWaitHandle = New-Object Microsoft.Win32.SafeHandles.SafeWaitHandle($yasb.Handle, $false)
$changed = New-Object Threading.AutoResetEvent $false
# Set by taskbar.ps1 when the taskbar is hidden for good or given back
$toggled = New-Object Threading.EventWaitHandle($false, 'AutoReset', 'Local\yasbelestia-taskbar')
$events = [Threading.WaitHandle[]]@($changed, $toggled, $gone)
$key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Control Panel\Desktop')
# 4: a value was set; 0x10000000: the notice outlives the thread that asked
$arm = { [void][Native]::RegNotifyChangeKeyValue($key.Handle.DangerousGetHandle(), $false, 0x10000004,
        $changed.SafeWaitHandle.DangerousGetHandle(), $true) }
$last = $null
# Keep automatic drawers off the foreground monitor only. Qt uses the same desktop origins.
$engineFile = Join-Path (Split-Path $Out) 'engine-state.txt'
$engineState = $null
$fullFile = Join-Path (Split-Path $Out) 'fullscreen.txt'
$foreground = [Foreground]::new([uint32]$Watch, $fullFile, $yasb.Handle)
$woke = 0
while ($true) {
    if ($woke -eq 0) {
        & $arm
        $now = ''
        try { $now = [MainWallpaper]::Get() } catch {}
        if (-not $now -or -not (Test-Path -LiteralPath $now)) { $now = [string]$key.GetValue('WallPaper') }
        if ($now -ne $last) {
            $last = $now
            try { [IO.File]::WriteAllText($Out, $now) } catch {}
        }
        [GC]::Collect()
        [void][Native]::EmptyWorkingSet([Diagnostics.Process]::GetCurrentProcess().Handle)
    }
    $hidden = $State -and [IO.File]::Exists($State)
    if ($hidden) { [Native]::HideTaskbars() }
    # Only reread config.json when a running Engine saves it. It keeps stale selections after exiting.
    $stamp = ''
    foreach ($name in 'wallpaper64', 'wallpaper32') {
        foreach ($app in [Diagnostics.Process]::GetProcessesByName($name)) {
            try {
                $config = Join-Path (Split-Path -LiteralPath $app.MainModule.FileName) 'config.json'
                if ([IO.File]::Exists($config)) { $stamp = [string][IO.File]::GetLastWriteTimeUtc($config).Ticks }
            } catch {} finally { $app.Dispose() }
        }
        if ($stamp) { break }
    }
    if ($stamp -ne $engineState) {
        try { [IO.File]::WriteAllText($engineFile, $stamp); $engineState = $stamp } catch {}
    }
    $woke = [Threading.WaitHandle]::WaitAny($events, 2000)
    if ($woke -eq 2) { break }
}

$foreground.Join()
foreach ($file in $fullFile, $engineFile) {
    try { [IO.File]::WriteAllText($file, '') } catch {}
}
if (-not $State -or -not [IO.File]::Exists($State)) { exit }
# A reload starts the next YASB a moment later, which keeps the taskbar hidden and needs the state as it is: giving
# the taskbar back then would show it, and the next hiding would take "shown" for how it was before
$next = $null
for ($i = 0; $i -lt 10 -and -not $next; $i++) {
    Start-Sleep -Milliseconds 500
    $next = Get-Process yasb -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $Watch -and $_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId }
}
if (-not $next -and $State -and [IO.File]::Exists($State)) {
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot '..\FrameWelcome\taskbar.ps1') -Hide off -State $State | Out-Null
}

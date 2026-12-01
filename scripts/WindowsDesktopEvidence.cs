using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class WindowsDesktopEvidence
{
    [StructLayout(LayoutKind.Sequential)]
    public struct Point { public int X, Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct Rect
    {
        public int Left, Top, Right, Bottom;
        public int Width => Right - Left;
        public int Height => Bottom - Top;
    }

    // DEVMODEW, display union, with no driver-private data.
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct Mode
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
        public ushort SpecVersion, DriverVersion, Size, DriverExtra;
        public uint Fields;
        public Point Position;
        public uint Orientation, FixedOutput;
        public short Color, Duplex, YResolution, TTOption, Collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Form;
        public ushort LogPixels;
        public uint BitsPerPixel, Width, Height, Flags, Frequency;
        public uint ICMMethod, ICMIntent, MediaType, DitherType, Reserved1, Reserved2;
        public uint PanningWidth, PanningHeight;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Luid
    {
        public uint LowPart;
        public int HighPart;
        public override string ToString() => $"{HighPart:x8}{LowPart:x8}";
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PathSource
    {
        public Luid Adapter;
        public uint Id, ModeIndex, StatusFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PathTarget
    {
        public Luid Adapter;
        public uint Id, ModeIndex, OutputTechnology, Rotation, Scaling;
        public uint RefreshNumerator, RefreshDenominator, ScanLineOrdering, Available, StatusFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DisplayPath
    {
        public PathSource Source;
        public PathTarget Target;
        public uint Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DeviceInfoHeader
    {
        public uint Type, Size;
        public Luid Adapter;
        public uint Id;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct SourceName
    {
        public DeviceInfoHeader Header;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct TargetName
    {
        public DeviceInfoHeader Header;
        public uint Flags, OutputTechnology;
        public ushort EdidManufacturer, EdidProduct;
        public uint ConnectorInstance;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string FriendlyName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DevicePath;
    }

    public sealed class DisplayIdentity
    {
        public string DeviceName { get; }
        public string SourceAdapter { get; }
        public uint SourceId { get; }
        public string TargetAdapter { get; }
        public uint TargetId { get; }
        public string MonitorDevicePath { get; }

        internal DisplayIdentity(string deviceName, string sourceAdapter, uint sourceId,
            string targetAdapter, uint targetId, string monitorDevicePath)
        {
            DeviceName = deviceName;
            SourceAdapter = sourceAdapter;
            SourceId = sourceId;
            TargetAdapter = targetAdapter;
            TargetId = targetId;
            MonitorDevicePath = monitorDevicePath;
        }

        public bool Matches(DisplayIdentity current) => current != null &&
            string.Equals(DeviceName, current.DeviceName, StringComparison.OrdinalIgnoreCase) &&
            SourceAdapter == current.SourceAdapter && SourceId == current.SourceId &&
            TargetAdapter == current.TargetAdapter && TargetId == current.TargetId &&
            string.Equals(MonitorDevicePath, current.MonitorDevicePath, StringComparison.OrdinalIgnoreCase);
    }

    public sealed class DisplayTopology
    {
        public uint ActivePaths { get; }
        public DisplayIdentity Identity { get; }
        internal DisplayTopology(uint activePaths, DisplayIdentity identity = null)
        {
            ActivePaths = activePaths;
            Identity = identity;
        }
    }

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")]
    private static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")]
    private static extern int QueryDisplayConfig(uint flags, ref uint paths, [Out] DisplayPath[] pathBuffer,
        ref uint modes, [Out] byte[] modeBuffer, IntPtr topology);
    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")]
    private static extern int GetSourceName(ref SourceName request);
    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")]
    private static extern int GetTargetName(ref TargetName request);

    public static int LogicalMonitorCount() => GetSystemMetrics(80); // SM_CMONITORS
    public static bool IsUserInteractive() => Environment.UserInteractive;

    public static DisplayTopology GetDisplayTopology()
    {
        // Extended and cloned desktops can both drive multiple targets; SM_CMONITORS
        // alone only counts logical monitors. Resolve names from the one active CCD path.
        const uint OnlyActivePaths = 2;
        const int InsufficientBuffer = 122;
        const int ModeSize = 64; // sizeof(DISPLAYCONFIG_MODE_INFO); mode payload not used
        for (int attempt = 0; attempt < 3; attempt++)
        {
            int result = GetDisplayConfigBufferSizes(OnlyActivePaths, out uint paths, out uint modes);
            if (result != 0) throw new Win32Exception(result, $"GetDisplayConfigBufferSizes returned {result}");
            if (paths == 0) return new DisplayTopology(0);
            var active = new DisplayPath[paths];
            result = QueryDisplayConfig(OnlyActivePaths, ref paths, active,
                ref modes, new byte[checked(modes * ModeSize)], IntPtr.Zero);
            if (result == InsufficientBuffer) continue;
            if (result != 0) throw new Win32Exception(result, $"QueryDisplayConfig returned {result}");
            if (paths != 1) return new DisplayTopology(paths);

            var path = active[0];
            var source = new SourceName { Header = new DeviceInfoHeader {
                Type = 1, Size = (uint)Marshal.SizeOf<SourceName>(), Adapter = path.Source.Adapter, Id = path.Source.Id } };
            result = GetSourceName(ref source);
            if (result != 0) throw new Win32Exception(result, $"DisplayConfigGetDeviceInfo (source name) returned {result}");
            var target = new TargetName { Header = new DeviceInfoHeader {
                Type = 2, Size = (uint)Marshal.SizeOf<TargetName>(), Adapter = path.Target.Adapter, Id = path.Target.Id } };
            result = GetTargetName(ref target);
            if (result != 0) throw new Win32Exception(result, $"DisplayConfigGetDeviceInfo (target name) returned {result}");
            if (string.IsNullOrWhiteSpace(source.DeviceName) || string.IsNullOrWhiteSpace(target.DevicePath))
                return new DisplayTopology(paths); // Do not substitute a primary alias or descriptive monitor name.

            return new DisplayTopology(paths, new DisplayIdentity(source.DeviceName,
                path.Source.Adapter.ToString(), path.Source.Id, path.Target.Adapter.ToString(), path.Target.Id, target.DevicePath));
        }
        throw new Win32Exception(InsufficientBuffer, "Display topology changed during all active-path probes");
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")]
    public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")]
    public static extern uint GetDpiForSystem();
    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromPoint(Point point, uint flags);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfo
    {
        public uint Size;
        public Rect Bounds, WorkArea;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
    [DllImport("shcore.dll")]
    private static extern int GetScaleFactorForMonitor(IntPtr monitor, out int percent);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")]
    private static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool EnumDisplaySettings(string device, int index, ref Mode mode);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int ChangeDisplaySettingsEx(string deviceName, ref Mode mode, IntPtr hwnd, uint flags, IntPtr parameters);

    public static IntPtr EnterPhysicalCoordinates()
    {
        IntPtr previous = SetThreadDpiAwarenessContext(new IntPtr(-4)); // Per-monitor aware V2
        if (previous == IntPtr.Zero) throw new Win32Exception();
        return previous;
    }

    public static void RestoreDpiContext(IntPtr previous)
    {
        if (SetThreadDpiAwarenessContext(previous) == IntPtr.Zero) throw new Win32Exception();
    }

    public static int InputDesktopError()
    {
        IntPtr desktop = OpenInputDesktop(0, false, 1); // DESKTOP_READOBJECTS
        if (desktop == IntPtr.Zero) return Marshal.GetLastWin32Error();
        CloseDesktop(desktop);
        return 0;
    }

    public static int GetScale(string deviceName)
    {
        IntPtr monitor = MonitorFromPoint(new Point(), 1); // MONITOR_DEFAULTTOPRIMARY
        var info = new MonitorInfo { Size = (uint)Marshal.SizeOf<MonitorInfo>() };
        if (!GetMonitorInfo(monitor, ref info)) throw new Win32Exception();
        if (!string.Equals(deviceName, info.DeviceName, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Scale read did not resolve to the bound display device");
        int result = GetScaleFactorForMonitor(monitor, out int percent);
        Marshal.ThrowExceptionForHR(result);
        return percent;
    }

    public static Rect ClientOnScreen(IntPtr hwnd)
    {
        if (!GetClientRect(hwnd, out Rect rect)) throw new Win32Exception();
        Point origin = new Point();
        if (!ClientToScreen(hwnd, ref origin)) throw new Win32Exception();
        return new Rect { Left = origin.X, Top = origin.Y, Right = origin.X + rect.Width, Bottom = origin.Y + rect.Height };
    }

    public static Rect Frame(IntPtr hwnd)
    {
        if (!GetWindowRect(hwnd, out Rect rect)) throw new Win32Exception();
        return rect;
    }

    public static void ResizeClient(IntPtr hwnd, int width, int height)
    {
        Rect frame = Frame(hwnd);
        Rect client = ClientOnScreen(hwnd);
        // Position the client eight pixels inside the primary display so the capture excludes the non-client frame.
        int x = 8 + frame.Left - client.Left;
        int y = 8 + frame.Top - client.Top;
        if (!SetWindowPos(hwnd, IntPtr.Zero, x, y, width + frame.Width - client.Width,
                height + frame.Height - client.Height, 0x0040)) // SWP_SHOWWINDOW
            throw new Win32Exception();
    }

    public static bool OwnsSamplePoints(IntPtr hwnd, Rect region)
    {
        foreach (int x in new[] { 2, region.Width / 2, region.Width - 3 })
            foreach (int y in new[] { 2, region.Height / 2, region.Height - 3 })
            {
                var p = new Point { X = region.Left + x, Y = region.Top + y };
                if (GetAncestor(WindowFromPoint(p), 2) != hwnd) return false; // GA_ROOT
            }
        return true;
    }

    public static Mode GetMode(string deviceName, int index)
    {
        if (string.IsNullOrWhiteSpace(deviceName)) throw new ArgumentException("A display device is required");
        var mode = new Mode { Size = (ushort)Marshal.SizeOf<Mode>() };
        return EnumDisplaySettings(deviceName, index, ref mode) ? mode : default(Mode);
    }

    public static int TestMode(string deviceName, Mode mode) => ChangeMode(deviceName, mode, 2); // CDS_TEST

    public static int ApplyMode(DisplayIdentity expected, Mode mode)
    {
        // Check immediately before the explicitly targeted write, without a shell/UI
        // round trip. ChangeDisplaySettingsEx is not an atomic compare-and-set with CCD.
        if (LogicalMonitorCount() != 1 || !expected.Matches(GetDisplayTopology().Identity))
            throw new InvalidOperationException("Active display identity changed before the mode write");
        return ChangeMode(expected.DeviceName, mode, 0); // session only; no registry write
    }

    private static int ChangeMode(string deviceName, Mode mode, uint flags)
    {
        if (string.IsNullOrWhiteSpace(deviceName)) throw new ArgumentException("A display device is required");
        return ChangeDisplaySettingsEx(deviceName, ref mode, IntPtr.Zero, flags, IntPtr.Zero);
    }
}

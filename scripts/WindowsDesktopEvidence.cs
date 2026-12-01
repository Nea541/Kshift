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

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")]
    private static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")]
    private static extern int QueryDisplayConfig(uint flags, ref uint paths, [Out] byte[] pathBuffer,
        ref uint modes, [Out] byte[] modeBuffer, IntPtr topology);

    public static int LogicalMonitorCount() => GetSystemMetrics(80); // SM_CMONITORS
    public static bool IsUserInteractive() => Environment.UserInteractive;

    public static uint ActiveDisplayPathCount()
    {
        // Extended and cloned desktops can both drive multiple targets; SM_CMONITORS
        // alone only counts logical monitors. Count actual active paths, not buffer capacity.
        const uint OnlyActivePaths = 2;
        const int InsufficientBuffer = 122;
        // WinSDK wingdi.h: sizeof(DISPLAYCONFIG_PATH_INFO) / sizeof(DISPLAYCONFIG_MODE_INFO).
        // Only the returned element count is used, so no payload decoding is necessary.
        const int PathSize = 72, ModeSize = 64;
        for (int attempt = 0; attempt < 3; attempt++)
        {
            int result = GetDisplayConfigBufferSizes(OnlyActivePaths, out uint paths, out uint modes);
            if (result != 0) throw new Win32Exception(result, $"GetDisplayConfigBufferSizes returned {result}");
            if (paths == 0) return 0;
            result = QueryDisplayConfig(OnlyActivePaths, ref paths, new byte[checked(paths * PathSize)],
                ref modes, new byte[checked(modes * ModeSize)], IntPtr.Zero);
            if (result == 0) return paths;
            if (result != InsufficientBuffer) throw new Win32Exception(result, $"QueryDisplayConfig returned {result}");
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
    private static extern int ChangeDisplaySettings(ref Mode mode, uint flags);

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

    public static int PrimaryScale()
    {
        int result = GetScaleFactorForMonitor(MonitorFromPoint(new Point(), 1), out int percent);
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

    public static Mode GetMode(int index)
    {
        var mode = new Mode { Size = (ushort)Marshal.SizeOf<Mode>() };
        return EnumDisplaySettings(null, index, ref mode) ? mode : default(Mode);
    }

    public static int TestMode(Mode mode) => ChangeDisplaySettings(ref mode, 2); // CDS_TEST
    public static int ApplyMode(Mode mode) => ChangeDisplaySettings(ref mode, 0); // session only; no registry write
}

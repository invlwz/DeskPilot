using System.Runtime.InteropServices;

static class Signal
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Info
    {
        public int size;
        public Rectangle bounds, work;
        public uint flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Physical
    {
        public IntPtr handle;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string description;
    }
    delegate bool Visit(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
    [DllImport("user32")] static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, Visit cb, IntPtr data);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr h, ref Info info);
    [DllImport("dxva2")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr m, out uint n);
    [DllImport("dxva2")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr m, uint n, [Out] Physical[] devices);
    [DllImport("dxva2")] static extern bool DestroyPhysicalMonitor(IntPtr h);
    [DllImport("dxva2")] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr h, byte code, out uint type, out uint value, out uint max);
    [DllImport("dxva2")] static extern bool SetVCPFeature(IntPtr h, byte code, uint value);
    static int Vcp(string key, int set = 0)
    {
        var view = Snapshot.Read();
        if (!view.Matches(key)) return -1;
        string name = view.Name(view.External, true);
        if (name == "") return -1;
        int result = -1;
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (h, dc, r, d) =>
        {
            var info = new Info { size = Marshal.SizeOf<Info>() };
            if (!GetMonitorInfo(h, ref info) || info.name != name) return true;
            var p = new Physical[1];
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(h, out uint n) || n != 1 || !GetPhysicalMonitorsFromHMONITOR(h, n, p)) return false;
            try
            {
                if (set > 0) result = SetVCPFeature(p[0].handle, 0x60, (uint)set) ? set : -1;
                else if (GetVCPFeatureAndVCPFeatureReply(p[0].handle, 0x60, out _, out uint value, out _) && value is > 0 and < 256) result = (int)value;
            }
            finally { DestroyPhysicalMonitor(p[0].handle); }
            return false;
        }, IntPtr.Zero);
        return result;
    }
    static readonly object bus = new();
    public static bool Direct(Config cfg)
    {
        lock (bus)
            return cfg.Direct && cfg.Other is > 0 and <= 255 && cfg.Other != cfg.Local && cfg.Local > 0 &&
                Vcp(cfg.Key) == cfg.Local && Vcp(cfg.Key, cfg.Other) == cfg.Other;
    }

    public static uint Bind(Snapshot view)
    {
        if (view.External < 0) return 0;
        try { lock (bus) return Nvidia.Output(view.Name(view.External, true)); }
        catch (Exception) { return 0; } // No NVIDIA driver, or unsupported driver version.
    }

    public static int Read(Config cfg, Recovery hidden = null)
    {
        lock (bus)
        {
            var view = Snapshot.Read();
            if (hidden == null ? !view.Matches(cfg.Key) :
                !view.Holding(hidden.Keep) || !Snapshot.Available(cfg.Key)) return -1;

            uint bit = hidden?.Output ?? Bind(view);
            if (bit != 0)
            {
                try
                {
                    if (Nvidia.Poll(bit) is int value) return value;
                }
                catch (Exception) { /* Fall through to the active desktop only. */ }
            }
            return hidden == null ? Vcp(cfg.Key) : -1;
        }
    }
}

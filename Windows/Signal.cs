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
    public static bool Direct(Config cfg) => cfg.Direct && cfg.Other > 0 && cfg.Other != cfg.Local && cfg.Local > 0 &&
        Vcp(cfg.Key) == cfg.Local && Vcp(cfg.Key, cfg.Other) == cfg.Other;
    public static int Read(Config cfg)
    {
        if (cfg.Hkc) try
            {
                string text = Nvidia.Poll();
                var parts = text.Split(" ");
                if (parts.Length == 2 && parts[0].EndsWith(":read=0"))
                {
                    byte[] b = Convert.FromHexString(parts[1].Replace("-", ""));
                    return Input.Decode(b);
                }
            }
            catch (Exception) { }
        return Vcp(cfg.Key);
    }
}

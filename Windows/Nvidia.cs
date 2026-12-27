using System;
using System.Runtime.InteropServices;
using System.Threading;

internal static class Nvidia
{
    [StructLayout(LayoutKind.Sequential, Pack = 8)]
    struct I2C
    {
        public uint version, mask;
        public byte ddc, address;
        public IntPtr reg;
        public uint regSize;
        public IntPtr data;
        public uint count, speed, speedKHz;
        public byte port;
        public uint portSet;
    }
    [DllImport("nvapi64.dll", EntryPoint = "nvapi_QueryInterface", CallingConvention = CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern IntPtr Query(uint id);
    delegate int Init();
    delegate int Enumerate([Out] IntPtr[] gpus, out int n);
    delegate int Connected(IntPtr gpu, out uint mask);
    delegate int Transfer(IntPtr gpu, ref I2C packet);
    static T Api<T>(uint id) where T : class { return (T)(object)Marshal.GetDelegateForFunctionPointer(Query(id), typeof(T)); }
    static bool initialized;
    static int Io(uint api, IntPtr gpu, uint mask, byte[] bytes)
    {
        GCHandle pin = GCHandle.Alloc(bytes, GCHandleType.Pinned);
        try
        {
            I2C p = new I2C
            {
                version = (uint)Marshal.SizeOf(typeof(I2C)) | 0x30000,
                mask = mask,
                ddc = 1,
                address = 0x6e,
                data = pin.AddrOfPinnedObject(),
                count = (uint)bytes.Length,
                speed = 0xffff,
                speedKHz = 4
            };
            return Api<Transfer>(api)(gpu, ref p);
        }
        finally { pin.Free(); }
    }
    public static string Poll()
    {
        if (!initialized) initialized = Api<Init>(0x0150e828)() == 0;
        if (!initialized) return "init error";
        IntPtr[] gpus = new IntPtr[64]; int n; uint mask;
        if (Api<Enumerate>(0xe5ac921f)(gpus, out n) != 0 || n != 1) return "gpu error";
        if (Api<Connected>(0x1730bfc9)(gpus[0], out mask) != 0 || mask == 0 || (mask & (mask - 1)) != 0) return "mask=" + mask;
        // DDC/CI Get VCP Feature 0x60. No Set VCP commands.
        byte[] req = { 0x51, 0x82, 1, 0x60, 0 }; req[4] = (byte)(0x6e ^ 0x51 ^ 0x82 ^ 1 ^ 0x60);
        int w = Io(0xe812eb07, gpus[0], mask, req);
        if (w != 0) return mask + ":send=" + w;
        Thread.Sleep(65);
        byte[] result = new byte[11];
        int r = Io(0x2fde12c5, gpus[0], mask, result);
        return mask + ":read=" + r + " " + BitConverter.ToString(result);
    }
}

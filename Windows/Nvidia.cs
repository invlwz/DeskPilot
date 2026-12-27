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
    delegate int FindDisplay([MarshalAs(UnmanagedType.LPStr)] string source, out IntPtr display);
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
    // Resolve the selected GDI display while it is still attached. GPU/display
    // handles can expire after a topology change, so retain only the output bit.
    static bool Gpu(out IntPtr gpu)
    {
        gpu = IntPtr.Zero;
        if (!initialized) initialized = Api<Init>(0x0150e828)() == 0;
        var devices = new IntPtr[64];
        if (!initialized || Api<Enumerate>(0xe5ac921f)(devices, out int count) != 0 || count != 1) return false;
        gpu = devices[0];
        return true;
    }
    public static uint Output(string source)
    {
        if (string.IsNullOrEmpty(source) || !Gpu(out _) ||
            Api<FindDisplay>(0x35c29134)(source, out var display) != 0 ||
            Api<Connected>(0xd995937e)(display, out uint bit) != 0 ||
            !Input.SingleOutput(bit)) return 0;
        return bit;
    }

    // null means this route is unavailable. An invalid response is an unknown
    // sample, never a reason to reuse bytes from the previous transaction.
    public static int? Poll(uint bit)
    {
        if (!Input.SingleOutput(bit) || !Gpu(out var gpu) ||
            Api<Connected>(0x1730bfc9)(gpu, out uint mask) != 0 || (mask & bit) == 0) return null;
        byte[] request = [0x51, 0x82, 1, 0x60, 0];
        request[4] = (byte)(0x6e ^ 0x51 ^ 0x82 ^ 1 ^ 0x60);
        if (Io(0xe812eb07, gpu, bit, request) != 0) return null;
        Thread.Sleep(65);
        byte[] response = new byte[11];
        return Io(0x2fde12c5, gpu, bit, response) == 0 ? Input.Decode(response) : null;
    }
}

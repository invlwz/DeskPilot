using System.Runtime.InteropServices;

// A portable PC can keep reporting an active internal path with the lid shut.
// Keep recovery alive during sleep, but do not initiate display changes.
sealed class Power : IDisposable
{
    static readonly Guid Lid = new("BA3E0F4D-B817-4094-A2D1-D56379E6A0F3");
    static readonly Guid Screen = new("6FE69556-704A-47A0-8F24-C28D936FDA47");
    [DllImport("user32")] static extern IntPtr RegisterPowerSettingNotification(IntPtr hwnd, in Guid setting, uint flags);
    [DllImport("user32")] static extern bool UnregisterPowerSettingNotification(IntPtr handle);
    [DllImport("wtsapi32")] static extern bool WTSRegisterSessionNotification(IntPtr hwnd, uint flags);
    [DllImport("wtsapi32")] static extern bool WTSUnRegisterSessionNotification(IntPtr hwnd);
    IntPtr lid, screen, window;
    bool closed, dark, suspended, locked;
    public bool Blocked => closed || dark || suspended || locked || SystemInformation.TerminalServerSession;

    public void Register(IntPtr hwnd)
    {
        window = hwnd;
        lid = RegisterPowerSettingNotification(hwnd, Lid, 0);
        screen = RegisterPowerSettingNotification(hwnd, Screen, 0);
        WTSRegisterSessionNotification(hwnd, 0);
    }

    public bool Changed(Message m)
    {
        if (m.Msg is not (0x218 or 0x2b1)) return false;
        int kind = (int)m.WParam;
        if (m.Msg == 0x2b1) // WM_WTSSESSION_CHANGE
        {
            if (kind is 2 or 7) locked = true;
            else if (kind is 1 or 8) locked = false;
            else return false;
            return true;
        }
        // WM_POWERBROADCAST
        if (kind == 4) suspended = true;
        else if (kind is 7 or 18) suspended = false;
        else if (kind == 0x8013 && m.LParam != 0 && Marshal.ReadInt32(m.LParam, 16) >= 4)
        {
            var id = Marshal.PtrToStructure<Guid>(m.LParam);
            int value = Marshal.ReadInt32(m.LParam, 20);
            if (id == Lid) closed = value == 0;
            else if (id == Screen) dark = value != 1;
            else return false;
        }
        else return false;
        return true;
    }

    public void Dispose()
    {
        if (window != 0) WTSUnRegisterSessionNotification(window);
        if (screen != 0) UnregisterPowerSettingNotification(screen);
        if (lid != 0) UnregisterPowerSettingNotification(lid);
        window = screen = lid = 0;
    }
}

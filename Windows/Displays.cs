using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

// Win64 DISPLAYCONFIG_PATH_INFO and MODE_INFO without virtual-mode flags.
// Keep opaque fields intact so restoration uses the actual refresh rates and positions.
record Snapshot(byte[] Paths, byte[] Modes)
{
    const int PathSize = 72, ModeSize = 64;
    [DllImport("user32")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32")] static extern int QueryDisplayConfig(uint flags, ref uint paths, [Out] byte[] p, ref uint modes, [Out] byte[] m, IntPtr topology);
    [DllImport("user32")] static extern int SetDisplayConfig(uint paths, byte[] p, uint modes, byte[] m, uint flags);
    [DllImport("user32")] static extern int DisplayConfigGetDeviceInfo([In, Out] byte[] request);
    public static Snapshot Read()
    {
        for (int i = 0; i < 3; i++)
        {
            if (GetDisplayConfigBufferSizes(2, out uint n, out uint k) != 0 || n > 64 || k > 256) break;
            byte[] paths = new byte[n * PathSize], modes = new byte[k * ModeSize];
            if (QueryDisplayConfig(2, ref n, paths, ref k, modes, IntPtr.Zero) == 0)
                return new(paths[..((int)n * PathSize)], modes[..((int)k * ModeSize)]);
        }
        return new([], []);
    }
    public int Count => Paths.Length / PathSize;
    public uint Field(int index, int field) => BitConverter.ToUInt32(Paths, index * PathSize + field);
    bool Internal(int i) => Field(i, 36) is 6 or 11 or 13 or 0x80000000;
    public int External => Count == 2 && Internal(0) != Internal(1) ? (Internal(0) ? 1 : 0) : -1;
    public string Name(int i, bool source = false, bool label = false)
    {
        if (i < 0 || i >= Count) return "";
        var buf = new byte[source ? 84 : 420];
        BitConverter.GetBytes(source ? 1 : 2).CopyTo(buf, 0);
        BitConverter.GetBytes(buf.Length).CopyTo(buf, 4);
        Array.Copy(Paths, i * PathSize + (source ? 0 : 20), buf, 8, 12);
        if (DisplayConfigGetDeviceInfo(buf) != 0) return "";
        return Encoding.Unicode.GetString(buf, source ? 20 : label ? 36 : 164, source ? 64 : label ? 128 : 256).TrimEnd('\0');
    }
    public bool Matches(string key) => External >= 0 && key.Length > 0 && Name(External) == key
        && Name(1 - External) != "" && Field(External, 36) is 4 or 5 or 10 or 15
        && !Paths.AsSpan(0, 12).SequenceEqual(Paths.AsSpan(PathSize, 12));
    public bool Holding(string keep) => Count == 1 && Internal(0) && keep != "" && Name(0) == keep;
    static bool Apply(byte[] paths, byte[] modes)
    {
        int Send(uint action) => SetDisplayConfig((uint)(paths.Length / PathSize), paths, (uint)(modes.Length / ModeSize), modes.Length == 0 ? null : modes, 0x20 | action);
        return Send(0x40) == 0 && Send(0x80) == 0;
    }
    public bool Hide()
    {
        int i = 1 - External;
        var p = Paths[(i * PathSize)..((i + 1) * PathSize)];
        // Let Windows place the remaining panel at (0,0).
        Array.Fill(p, (byte)255, 12, 4);
        Array.Fill(p, (byte)255, 32, 4);
        return Apply(p, []);
    }
    public bool SameLayout(Snapshot before)
    {
        if (!Matches(before.Name(before.External)) || Name(1 - External) != before.Name(1 - before.External)) return false;
        for (int i = 0; i < 2; i++)
        {
            int j = i == External ? before.External : 1 - before.External;
            uint a = Field(i, 12), b = before.Field(j, 12);
            if (a >= Modes.Length / ModeSize || b >= before.Modes.Length / ModeSize) return false;
            if (!Modes.AsSpan((int)a * ModeSize + 16, 20).SequenceEqual(before.Modes.AsSpan((int)b * ModeSize + 16, 20))) return false;
            if (Field(i, 40) != before.Field(j, 40)) return false;
        }
        return true;
    }
    public bool Restore()
    {
        var current = Read();
        if (current.Matches(Name(External))) return true;
        if (current.Count > 1) return false;
        if (Apply(Paths, Modes)) return true;
        // Database-backed extend as last resort when driver mode IDs changed.
        return SetDisplayConfig(0, null, 0, null, 0x84) == 0;
    }
}

class Recovery
{
    public static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DeskPilot Preview");
    public Snapshot Before;
    public string Keep;
    Process child;
    string ready;
    public bool Arm(Snapshot s)
    {
        Before = s;
        Keep = s.Name(1 - s.External);
        string token = Guid.NewGuid().ToString("N");
        ready = Path.Combine(Root, token + ".ready");
        File.WriteAllText(ready + ".json", JsonSerializer.Serialize(s));
        child = Process.Start(new ProcessStartInfo(Environment.ProcessPath, "--guard " + Environment.ProcessId + " " + token) { UseShellExecute = false });
        for (int j = 0; j < 60 && !child.HasExited; j++)
        {
            if (File.Exists(ready)) return Alive;
            Thread.Sleep(50);
        }
        Close();
        return false;
    }
    public bool Alive => child != null && !child.HasExited && File.Exists(ready);
    public void Beat() { if (Alive) File.SetLastWriteTimeUtc(ready, DateTime.UtcNow); }
    public void Close() { if (ready != null) File.Delete(ready); }
    public static void Watch(int pid, Guid token)
    {
        var ready = Path.Combine(Root, token.ToString("N") + ".ready");
        try
        {
            using var parent = Process.GetProcessById(pid);
            if (!string.Equals(parent.MainModule.FileName, Environment.ProcessPath, StringComparison.OrdinalIgnoreCase)) return;
            var s = JsonSerializer.Deserialize<Snapshot>(File.ReadAllText(ready + ".json"));
            var now = Snapshot.Read();
            if (!s.Paths.SequenceEqual(now.Paths) || !now.Matches(now.Name(now.External))) return;
            string keep = now.Name(1 - now.External);
            File.WriteAllText(ready, "ready");
            int missing = 0;
            while (File.Exists(ready))
            {
                var v = Snapshot.Read();
                missing = v.Holding(keep) || v.Matches(s.Name(s.External)) ? 0 : missing + 1;
                if (parent.HasExited || missing >= 4 || DateTime.UtcNow - File.GetLastWriteTimeUtc(ready) > TimeSpan.FromSeconds(12))
                {
                    if (File.Exists(ready)) s.Restore();
                    return;
                }
                Thread.Sleep(300);
            }
        }
        finally { File.Delete(ready); File.Delete(ready + ".json"); }
    }
}

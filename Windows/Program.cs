using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Win32;

record Config(string Key = "", string Label = "", int Local = 0, int Other = 0,
    [property: System.Text.Json.Serialization.JsonPropertyName("Hkc")] bool EmptyIsAway = false,
    bool Direct = false, bool Auto = false, bool Resume = true, bool Shortcut = false,
    int Interval = 2, int Confirmations = 3);
static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        Directory.CreateDirectory(Recovery.Root);
        if (args.Length == 3 && args[0] == "--guard" && int.TryParse(args[1], out int pid) && Guid.TryParseExact(args[2], "N", out var token))
        {
            Recovery.Watch(pid, token); return;
        }
        using var mutex = new Mutex(true, @"Local\DeskPilotPreview", out bool first);
        if (!first) return;
        ApplicationConfiguration.Initialize();
        Application.Run(new Pilot(args.Contains("--login")));
    }
}
class Pilot : Form
{
    [DllImport("user32")] static extern bool RegisterHotKey(IntPtr handle, int id, uint mods, uint vk);
    [DllImport("user32")] static extern bool UnregisterHotKey(IntPtr handle, int id);
    [DllImport("user32")] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32")] static extern bool CloseDesktop(IntPtr d);
    readonly Power power = new();
    bool Unlocked()
    {
        if (power.Blocked) return false;
        var d = OpenInputDesktop(0, false, 0x100);
        return d != IntPtr.Zero && CloseDesktop(d);
    }
    static string FileIn(string name) => Path.Combine(Recovery.Root, name);
    Config cfg = new();
    Recovery guard;
    bool busy, manual, polling, closing, paused, waiting, requested, rollback;
    int samples, epoch;
    DateTime next, deadline;
    Process link;
    string tx = "", role = "", code = "", session = "";
    readonly Readiness readiness = new();
    string lastState = "", remoteName = "对端";
    long sentAt;
    string LocalState(Snapshot v)
    {
        if (busy || closing || tx != "" || rollback) return "busy";
        if (!Unlocked()) return "locked";
        if (string.IsNullOrEmpty(cfg.Key)) return "bind";
        bool available = guard == null ? v.Matches(cfg.Key) : guard.Alive && v.Holding(guard.Keep);
        return available ? "ready" : "extend";
    }
    bool RefreshPeer(Snapshot v)
    {
        if (session == "") return false;
        string local = LocalState(v);
        long now = Environment.TickCount64;
        if (lastState != local || now - sentAt >= 1000)
        {
            lastState = local; sentAt = now;
            Send("status " + session + " " + local);
            if (session == "") return false;
        }
        peer.Text = remoteName + " 已连接 · 本机" + Readiness.Label(local) + " · 对端" + Readiness.Label(readiness.At(now));
        return local == "ready" && readiness.Allows(now);
    }
    NotifyIcon tray = new();
    System.Windows.Forms.Timer clock = new() { Interval = 400 };
    Label status, peer, monitor, shortcutHint;
    Button take, give, pair, forget, hide, show, settings, pause;
    CheckBox auto, resume;
    static Color navy = Color.FromArgb(24, 50, 75), teal = Color.FromArgb(0, 132, 110);
    static readonly Color mist = Color.FromArgb(234, 240, 245);
    Panel group;
    Panel Section(int top, int height, Color background, int inset = 16)
    {
        group = new Panel { Bounds = new(inset, top, ClientSize.Width - inset * 2, height), BackColor = background };
        Controls.Add(group);
        if (inset > 0) Round(group, 12);
        return group;
    }
    static void Round(Control control, int radius)
    {
        void Update()
        {
            int d = radius * control.DeviceDpi / 48;
            using var path = new System.Drawing.Drawing2D.GraphicsPath();
            path.AddArc(0, 0, d, d, 180, 90);
            path.AddArc(control.Width - d, 0, d, d, 270, 90);
            path.AddArc(control.Width - d, control.Height - d, d, d, 0, 90);
            path.AddArc(0, control.Height - d, d, d, 90, 90);
            path.CloseFigure();
            control.Region = new Region(path);
        }
        control.Resize += (_, _) => Update();
        control.DpiChangedAfterParent += (_, _) => Update();
        Update();
    }
    Label TextAt(string s, int y, int h = 34)
    {
        var l = new Label { Text = s, Location = new(18, y), Size = new(396, h), TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true };
        group.Controls.Add(l); return l;
    }
    Button Btn(string s, int x, int y, int w, Action click, bool primary = false)
    {
        var b = new Button { Text = s, Location = new(x, y), Size = new(w, 36), FlatStyle = FlatStyle.Flat, BackColor = primary ? navy : mist, ForeColor = primary ? Color.White : navy, Cursor = Cursors.Hand };
        b.EnabledChanged += (_, _) =>
        {
            b.BackColor = !b.Enabled ? Color.FromArgb(238, 242, 245) : primary ? navy : mist;
        };
        b.FlatAppearance.BorderSize = 0; b.Click += (_, _) => click(); group.Controls.Add(b); Round(b, 7); return b;
    }
    CheckBox Check(string s, int x, int y, bool v, Action<bool> change)
    {
        var c = new CheckBox { Text = s, Checked = v, Location = new(x, y), AutoSize = true };
        c.CheckedChanged += (_, _) => change(c.Checked); group.Controls.Add(c); return c;
    }
    void Save() => File.WriteAllText(FileIn("settings.json"), JsonSerializer.Serialize(cfg));
    void Reset(int seconds = 3) { epoch++; next = DateTime.UtcNow.AddSeconds(seconds); samples = 0; }
    void ActivatePanel()
    {
        var a = Screen.FromPoint(Cursor.Position).WorkingArea;
        Location = new(Math.Max(a.Left, a.Right - Width - 12), Math.Max(a.Top, a.Bottom - Height - 12));
        Show(); Activate();
    }
    public Pilot(bool login)
    {
        try { cfg = JsonSerializer.Deserialize<Config>(File.ReadAllText(FileIn("settings.json"))) ?? new(); } catch (Exception) { }
        SuspendLayout();
        AutoScaleDimensions = new(96, 96); AutoScaleMode = AutoScaleMode.Dpi;
        Font = new("Microsoft YaHei UI", 10); Text = "DeskPilot"; BackColor = Color.FromArgb(241, 245, 248); ForeColor = navy;
        ClientSize = new(464, 486); FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = MinimizeBox = ShowInTaskbar = false;
        Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath);
        tray.Icon = Icon; tray.Text = "DeskPilot"; tray.Visible = true;
        tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) { if (Visible) Hide(); else ActivatePanel(); } };
        tray.ContextMenuStrip = new();
        tray.ContextMenuStrip.Items.Add("打开 DeskPilot", null, (_, _) => ActivatePanel());
        tray.ContextMenuStrip.Items.Add("退出并恢复扩展", null, (_, _) => Quit());
        Section(0, 60, navy, 0);
        group.Paint += (sender, e) =>
        {
            e.Graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            float scale = ((Control)sender).DeviceDpi / 96f;
            e.Graphics.ScaleTransform(scale, scale);
            using var mint = new SolidBrush(Color.FromArgb(82, 228, 190));
            e.Graphics.FillPolygon(mint, new Point[] { new(22, 29), new(55, 14), new(41, 47), new(36, 33) });
            e.Graphics.FillPolygon(Brushes.White, new Point[] { new(22, 29), new(55, 14), new(36, 33) });
        };
        var title = TextAt("DeskPilot", 0, 60);
        title.SetBounds(65, 0, 220, 60); title.BackColor = navy; title.ForeColor = Color.White; title.Font = new(Font.FontFamily, 16, FontStyle.Bold);
        using var run = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
        var startup = Check("登录时启动", 318, 18, run?.GetValue("DeskPilotPreview") != null, v =>
        {
            using var k = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
            if (v) k.SetValue("DeskPilotPreview", "\"" + Environment.ProcessPath + "\" --login"); else k.DeleteValue("DeskPilotPreview", false);
        });
        startup.BackColor = navy; startup.ForeColor = Color.White; startup.BringToFront();
        Section(74, 128, Color.White);
        peer = TextAt("局域网联动  ·  未配对", 8); peer.ForeColor = teal;
        pair = Btn("开始配对", 18, 46, 192, Pair, true);
        take = Btn("切到本机", 18, 46, 192, () => { if (waiting) Confirm(); else Request(true); }, true);
        give = Btn("切到对端", 222, 46, 192, () => Request(false));
        forget = Btn("解除配对", 222, 88, 192, Forget);
        forget.Height = 30;
        shortcutHint = TextAt("", 85);
        shortcutHint.Width = 198;
        shortcutHint.ForeColor = Color.FromArgb(83, 105, 124);
        Section(214, 208, Color.White);
        monitor = TextAt("", 8);
        monitor.Font = new(Font, FontStyle.Bold);
        status = TextAt(cfg.Key == "" ? "请在扩展模式下绑定共享屏" : "等待显示器就绪", 46, 40);
        status.BackColor = Color.FromArgb(233, 247, 243); status.ForeColor = Color.FromArgb(0, 99, 79);
        status.Padding = new(10, 0, 0, 0); Round(status, 7);
        auto = Check("自动检测输入", 18, 100, cfg.Auto, v => { cfg = cfg with { Auto = v }; paused = false; Save(); Reset(); });
        resume = Check("切回时恢复扩展", 222, 100, cfg.Resume, v => { cfg = cfg with { Resume = v }; Save(); Reset(); });
        hide = Btn("仅用内屏", 18, 143, 192, () => _ = HideScreen(true));
        show = Btn("恢复扩展", 222, 143, 192, () => _ = Restore(), true);
        Section(430, 50, BackColor, 0);
        settings = Btn("共享屏与快捷键", 16, 5, 176, Setup);
        pause = Btn("暂停检测", 204, 5, 128, () => {
            paused = !paused; Reset();
            status.Text = paused ? "自动检测已暂停" : "等待检测";
        });
        Btn("退出", 344, 5, 104, Quit);
        FormClosing += (_, e) => { if (!closing && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); } };
        Shown += (_, _) => { if (login) Hide(); else ActivatePanel(); Hotkey(); if (File.Exists(FileIn(@"Link\peer"))) Start(false); };
        ResumeLayout(true);
        clock.Tick += (_, _) => Tick(); Reset(30); Tick(); clock.Start();
    }
    void Hotkey()
    {
        UnregisterHotKey(Handle, 1);
        shortcutHint.Text = !cfg.Shortcut ? "快捷键未启用" :
            RegisterHotKey(Handle, 1, 0x4003, 0x53) ? "Ctrl + Alt + S" : "Ctrl + Alt + S 已被占用";
    }
    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        power.Register(Handle);
    }
    protected override void OnHandleDestroyed(EventArgs e)
    {
        power.Dispose();
        base.OnHandleDestroyed(e);
    }
    protected override void WndProc(ref Message m)
    {
        if (power.Changed(m)) Reset(30);
        if (m.Msg == 0x312) Request(guard != null);
        base.WndProc(ref m);
    }
    async void Setup()
    {
        if (busy || tx != "" || guard != null) return;
        var v = Snapshot.Read(); int i = v.External;
        if (!v.Matches(v.Name(i))) { status.Text = "需要笔记本内屏和一块独立扩展的外接屏"; return; }
        busy = true; Reset();
        try
        {
            string label = v.Name(i, label: true);
            var c = v.Name(i) == cfg.Key ? cfg : new Config(v.Name(i), label, Shortcut: cfg.Shortcut);
            using var f = new Form { Text = "共享屏  ·  " + label, Font = Font, StartPosition = FormStartPosition.CenterParent, FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false };
            f.SuspendLayout();
            f.AutoScaleDimensions = new(96, 96);
            f.AutoScaleMode = AutoScaleMode.Dpi;
            f.ClientSize = new(402, 426);
            f.Controls.Add(new Label { Text = "请确认外屏正在显示本机。输入值使用十进制。\n未识别时可保留 0，切换时手动确认画面。", Bounds = new(18, 14, 370, 54) });
            NumericUpDown Number(string s, int y, int value)
            {
                f.Controls.Add(new Label { Text = s, Bounds = new(18, y, 180, 29) });
                var n = new NumericUpDown { Maximum = 255, Value = Math.Clamp(value, 0, 255), Bounds = new(205, y, 80, 28) }; f.Controls.Add(n); return n;
            }
            var local = Number("本机输入值", 76, c.Local); var other = Number("对端输入值", 114, c.Other);
            CheckBox Option(string s, int y, bool on) { var b = new CheckBox { Text = s, Checked = on, Bounds = new(18, y, 370, 30) }; f.Controls.Add(b); return b; }
            var preset = Option("空帧视为切走（仅限已验证的 NVIDIA 接线）", 154, c.EmptyIsAway);
            preset.Enabled = await Task.Run(() => Signal.Bind(v) != 0);
            if (!preset.Enabled) preset.Checked = false;
            var direct = Option("尝试直接切换输入源（实验性 DDC 写入）", 190, c.Direct);
            var hot = Option("启用全局快捷键 Ctrl + Alt + S", 226, c.Shortcut);
            var interval = Number("检测间隔（秒）", 264, Math.Clamp(c.Interval, 1, 5));
            interval.Minimum = 1; interval.Maximum = 5;
            var count = Number("连续确认切走次数", 302, Math.Clamp(c.Confirmations, 3, 8));
            count.Minimum = 3; count.Maximum = 8;
            var detect = new Button { Text = "识别", Bounds = new(300, 74, 78, 30) };
            var ok = new Button { Text = "绑定并保存", Bounds = new(18, 356, 360, 40), DialogResult = DialogResult.OK };
            detect.Click += async (_, _) =>
            {
                detect.Enabled = ok.Enabled = false;
                try
                {
                    int n = await Task.Run(() => Signal.Read(c));
                    bool stable = n > 0 && await Task.Run(() => Signal.Read(c)) == n;
                    if (f.IsDisposed) return;
                    if (stable) local.Value = n;
                    else MessageBox.Show(f, "未能连续读取本机输入，可保留 0。");
                }
                finally { if (!f.IsDisposed) detect.Enabled = ok.Enabled = true; }
            };
            f.Controls.AddRange([ok, detect]);
            f.ResumeLayout(true);
            if (f.ShowDialog(this) != DialogResult.OK || !Snapshot.Read().Matches(c.Key)) return;
            if ((other.Value > 0 && other.Value == local.Value) || (direct.Checked && (local.Value == 0 || other.Value == 0)))
            {
                status.Text = "请设置两个不同且有效的输入值"; return;
            }
            cfg = c with { Local = (int)local.Value, Other = (int)other.Value, EmptyIsAway = preset.Enabled && preset.Checked, Direct = direct.Checked, Shortcut = hot.Checked,
                Interval = (int)interval.Value, Confirmations = (int)count.Value };
            auto.Checked = cfg.Auto; resume.Checked = cfg.Resume;
            Save(); Hotkey(); status.Text = "已绑定 " + label;
        }
        finally { busy = false; Reset(); }
    }
    void Tick()
    {
        var v = Snapshot.Read();
        bool idle = !busy && tx == "" && !closing;
        bool canRequest = RefreshPeer(v);
        // A stuck mode change must also let the independent watchdog expire.
        if (guard != null && !busy)
        {
            try { guard.Beat(); } catch (IOException) { }
            if (v.Matches(cfg.Key))
            {
                guard.Close(); guard = null; manual = false;
                status.Text = "已从系统恢复扩展";
                Reset(30);
            }
            else if (!guard.Alive || !v.Holding(guard.Keep))
            {
                paused = true;
                if (tx != "") Fail();
                if (!busy && guard != null && DateTime.UtcNow >= next) _ = Restore();
                return;
            }
        }
        if (tx != "" && DateTime.UtcNow > deadline) { Fail(); Stop(); Start(false); return; }
        bool online = session != "";
        take.Visible = give.Visible = online; pair.Visible = !online;
        pair.Enabled = idle && (link == null || code != "");
        pair.Width = !online ? give.Right - pair.Left : take.Width;
        bool paired = File.Exists(FileIn(@"Link\peer"));
        forget.Visible = link != null || paired;
        forget.Enabled = idle;
        forget.Text = !online && !paired ? "取消配对" : "解除配对";
        monitor.Text = cfg.Label == "" ? "显示器自动切换" : cfg.Label + (guard == null ? "  ·  共享屏" : "  ·  仅内屏");
        pause.Text = paused ? "继续检测" : "暂停检测";
        pause.Enabled = idle && cfg.Auto;
        take.Text = waiting ? "已看到本机画面" : "切到本机";
        take.Enabled = waiting || (idle && canRequest);
        give.Enabled = idle && canRequest;
        auto.Enabled = resume.Enabled = idle;
        settings.Enabled = idle && guard == null;
        hide.Enabled = idle && guard == null && v.Matches(cfg.Key);
        show.Enabled = idle && guard != null;
        if (!Unlocked()) { samples = 0; return; }
        if (idle && !paused && cfg.Auto && cfg.Local == 0) status.Text = "请先在共享屏设置中识别本机输入";
        else if (idle && !paused && cfg.Auto && guard == null && !v.Matches(cfg.Key)) status.Text = "等待已绑定的共享屏进入扩展模式";
        if (!idle || paused || !cfg.Auto || cfg.Local == 0 || polling || manual || DateTime.UtcNow < next) return;
        if (DateTime.UtcNow - next > TimeSpan.FromSeconds(3)) samples = 0;
        if ((guard == null && !v.Matches(cfg.Key)) || (guard != null && !cfg.Resume))
        {
            samples = 0;
            return;
        }
        if (guard?.Output == 0)
        {
            status.Text = "停用后无法读取输入，请手动恢复或使用联动";
            return;
        }
        Poll();
    }
    async void Poll()
    {
        polling = true; int e = epoch; var owner = guard;
        next = DateTime.UtcNow.AddSeconds(owner == null ? Math.Clamp(cfg.Interval, 1, 5) : 0.8);
        int n;
        try { n = await Task.Run(() => Signal.Read(cfg, owner)); }
        catch (Exception) { n = -1; }
        finally { polling = false; }
        if (closing || paused || owner != guard) return;
        if (e != epoch || busy || tx != "" || !Unlocked() || DateTime.UtcNow > next) { samples = 0; return; }
        await Observe(n);
    }
    async Task Observe(int n)
    {
        string state = Input.Classify(n, cfg.Local, cfg.Other, cfg.EmptyIsAway);
        status.Text = state == "Here" ? "本机信号正常" : state == "Away" ? "显示器已切走" : "输入未知，保持当前布局";
        if (!Input.Transition(ref samples, state, guard != null, cfg.Confirmations)) return;
        if (guard == null) await HideScreen(false);
        else await Restore();
    }
    async Task<bool> HideScreen(bool byHand)
    {
        if (busy || guard != null || !Unlocked() || closing) return false;
        var s = Snapshot.Read(); if (!s.Matches(cfg.Key)) return false;
        busy = true; Reset(); var g = new Recovery();
        try
        {
            if (!await Task.Run(() => g.Arm(s)) || !Unlocked() || !s.StillCurrent(cfg.Key) ||
                !g.Alive || rollback || (!byHand && tx == "" && (paused || !cfg.Auto)))
            {
                g.Close();
                if (!byHand && tx == "") paused = true;
                status.Text = "保护未就绪，保持扩展"; return false;
            }
            guard = g;
            bool sent = await Task.Run(s.Hide);
            await Task.Delay(950);
            if (sent && g.Alive && Snapshot.Read().Holding(g.Keep) && !rollback && Unlocked())
            {
                manual = byHand; status.Text = "仅用内屏"; return true;
            }
            paused = true; status.Text = "收回未确认，正在恢复";
        }
        catch (Exception) { paused = true; status.Text = "保护进程异常，已暂停"; }
        finally { busy = false; Reset(); }
        if (guard != null) await Restore();
        return false;
    }
    async Task<bool> Restore()
    {
        if (busy || guard == null) return false;
        busy = true; Reset();
        try
        {
            var g = guard; await Task.Run(g.Before.Restore); await Task.Delay(1100);
            var after = Snapshot.Read();
            if (after.Matches(cfg.Key))
            {
                g.Close(); guard = null; manual = false;
                if (!after.SameLayout(g.Before)) { paused = true; status.Text = "输出已恢复，请检查排列和分辨率"; return false; }
                status.Text = "已恢复扩展"; return true;
            }
            paused = true; status.Text = "恢复未确认，请检查 Windows 显示设置"; return false;
        }
        finally { busy = false; Reset(10); }
    }
    void Start(bool pairing)
    {
        if (link != null) return;
        var p = new Process
        {
            StartInfo = new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "DeskPilotLink.exe"))
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                StandardInputEncoding = new System.Text.UTF8Encoding(false)
            }
        };
        p.StartInfo.ArgumentList.Add(FileIn("Link")); if (pairing) p.StartInfo.ArgumentList.Add("pair");
        link = p;
        p.OutputDataReceived += (_, e) =>
        {
            if (!closing && IsHandleCreated) BeginInvoke(new Action(() =>
            {
                if (link != p) return;
                if (e.Data != null) Message(e.Data);
                else { Stop(); peer.Text = "未连接  ·  可重新配对"; }
            }));
        };
        try { p.Start(); p.BeginOutputReadLine(); }
        catch { link = null; peer.Text = "请检查 DeskPilotLink.exe"; }
    }
    void Send(string text) { try { link?.StandardInput.WriteLine(text); } catch (IOException) { Stop(); } }
    void Stop()
    {
        var old = link; link = null;
        if (old != null) { try { old.StandardInput.Close(); if (!old.WaitForExit(500)) old.Kill(); } catch (Exception) { } old.Dispose(); }
        session = code = ""; pair.Text = "开始配对"; Abort();
    }
    void Forget()
    {
        if (tx != "" || busy) return;
        if (MessageBox.Show(this, "解除本机配对？对端也需要解除。", "DeskPilot", MessageBoxButtons.OKCancel) != DialogResult.OK || busy || tx != "") return;
        Stop(); File.Delete(FileIn(@"Link\peer")); peer.Text = "局域网联动  ·  未配对";
    }
    void Pair()
    {
        if (code != "") { Send("accept " + code); code = ""; pair.Text = "等待对端确认"; }
        else Start(true);
    }
    void Request(bool local)
    {
        if (session == "") { if (code == "") peer.Text = "对端离线  ·  本机功能可用"; return; }
        if (tx == "" && !busy && Unlocked() && RefreshPeer(Snapshot.Read())) Send((local ? "take " : "give ") + session);
    }
    void Confirm()
    {
        if (waiting && tx != "" && Unlocked() && Snapshot.Read().Matches(cfg.Key))
        {
            waiting = false; Send("ok " + tx + " verify");
        }
    }
    async void Abort()
    {
        if (tx == "") return;
        bool restore = requested; tx = ""; requested = waiting = false; rollback = restore;
        status.Text = "切换未确认，已取消"; Reset(25);
        if (restore && !busy && guard != null) await Restore();
        if (!busy) rollback = false;
    }
    void Fail() { if (tx != "") Send("fail " + tx); Abort(); }
    async void Message(string line)
    {
        string[] a = line.Split(' '); string phase = a[0];
        switch (phase)
        {
            case "code" when a.Length == 3: code = a[1]; peer.Text = "核对两台设备  ·  " + code; pair.Text = "两边一致，确认"; ActivatePanel(); return;
            case "online" when a.Length == 3:
                code = ""; session = a[2]; lastState = "";
                remoteName = a[1] == "darwin" ? "Mac" : "Windows";
                readiness.Reset(Environment.TickCount64);
                RefreshPeer(Snapshot.Read()); return;
            case "status":
                readiness.Receive(a, session, Environment.TickCount64); return;
            case "searching": code = ""; pair.Text = "正在搜索"; peer.Text = "请在另一台设备开始配对"; return;
            case "offline": case "unpaired": session = code = ""; Abort(); peer.Text = "对端离线  ·  本机功能可用"; return;
        }
        if (a.Length != 3) return;
        if (a[2] is not ("source" or "target")) return;
        string id = a[1];
        if (phase == "abort") { if (id == tx) Abort(); return; }
        if (phase == "prepare")
        {
            if (busy || closing || tx != "" || cfg.Key == "" || !Unlocked()) { Send("fail " + id); return; }
            role = a[2]; tx = id; requested = waiting = rollback = false; Reset();
        }
        if (id != tx || role != a[2]) return;
        deadline = DateTime.UtcNow.AddSeconds(21);
        bool target = role == "target";
        if (phase == "commit")
        {
            tx = ""; requested = waiting = false; Reset(8); status.Text = target ? "已切到本机" : "已切到对端"; return;
        }
        if (!Unlocked()) { Fail(); return; }
        bool ok = false;
        var s = Snapshot.Read();
        if (phase == "prepare")
        {
            status.Text = "正在准备目标屏幕";
            while (polling && tx == id) await Task.Delay(100);
            if (tx != id) return;
            s = Snapshot.Read();
            if (target && guard != null) ok = await Restore();
            else ok = s.Matches(cfg.Key) || !target && guard != null && guard.Alive && s.Holding(guard.Keep);
        }
        else if (phase == "release")
        {
            ok = target ? s.Matches(cfg.Key) : guard != null && guard.Alive && s.Holding(guard.Keep);
            if (!target && guard == null && s.Matches(cfg.Key))
            {
                if (cfg.Direct)
                {
                    busy = true; ok = await Task.Run(() => Signal.Direct(cfg)); busy = false;
                }
                else
                {
                    requested = true; ok = await HideScreen(false); rollback = false;
                }
            }
        }
        else if (phase == "verify")
        {
            if (target)
            {
                // Auto-search can briefly unplug the target and take most of the
                // 18-second Link stage. Keep sampling after offering manual confirmation.
                int seen = 0;
                var elapsed = Stopwatch.StartNew();
                bool offered = false;
                status.Text = "等待显示器自动切换输入";
                while (cfg.Local != 0 && elapsed.Elapsed < TimeSpan.FromSeconds(16))
                {
                    await Task.Delay(450);
                    if (tx != id || offered && !waiting) return;
                    if (!Unlocked()) { Fail(); return; }
                    int n = await Task.Run(() => Signal.Read(cfg));
                    if (tx != id || offered && !waiting) return;
                    if (!Unlocked()) { Fail(); return; }
                    if (Input.Transition(ref seen, Input.Classify(n, cfg.Local, cfg.Other, cfg.EmptyIsAway), true))
                    {
                        if (Snapshot.Read().Matches(cfg.Key)) { ok = true; waiting = false; break; }
                    }
                    if (!offered && elapsed.Elapsed >= TimeSpan.FromSeconds(4) && Snapshot.Read().Matches(cfg.Key))
                    {
                        status.Text = "仍在检测，仅在共享屏已显示本机时确认";
                        offered = waiting = true; ActivatePanel();
                    }
                }
                if (!ok && Unlocked() && Snapshot.Read().Matches(cfg.Key))
                {
                    status.Text = "仅在共享屏已显示本机画面时确认"; waiting = true; ActivatePanel(); return;
                }
            }
            else ok = guard != null ? guard.Alive && s.Holding(guard.Keep) : cfg.Direct && s.Matches(cfg.Key);
        }
        if (tx != id) return;
        if (ok && Unlocked()) Send("ok " + id + " " + phase); else Fail();
    }
    async void Quit()
    {
        if (busy || closing) return;
        Stop(); if (busy) return;
        closing = true; clock.Stop();
        if (guard != null) await Restore();
        tray.Visible = false; tray.Dispose(); Close();
    }
}

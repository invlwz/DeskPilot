using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Win32;

record Config(string Key = "", string Label = "", int Local = 0, int Other = 0, bool Hkc = false, bool Direct = false, bool Auto = false, bool Resume = true, bool Shortcut = false);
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
    static bool Unlocked()
    {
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
    NotifyIcon tray = new();
    System.Windows.Forms.Timer clock = new() { Interval = 400 };
    Label status, peer;
    Button take, give, pair, forget, hide, show, settings;
    CheckBox auto, resume;
    static Color navy = Color.FromArgb(24, 50, 75), teal = Color.FromArgb(0, 126, 107);
    Label TextAt(string s, int y, int h = 34)
    {
        var l = new Label { Text = s, Location = new(20, y), Size = new(390, h), TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true };
        Controls.Add(l); return l;
    }
    Button Btn(string s, int x, int y, int w, Action click, bool primary = false)
    {
        var b = new Button { Text = s, Location = new(x, y), Size = new(w, 36), FlatStyle = FlatStyle.Flat, BackColor = primary ? teal : navy, ForeColor = Color.White };
        b.FlatAppearance.BorderSize = 0; b.Click += (_, _) => click(); Controls.Add(b); return b;
    }
    CheckBox Check(string s, int x, int y, bool v, Action<bool> change)
    {
        var c = new CheckBox { Text = s, Checked = v, Location = new(x, y), AutoSize = true };
        c.CheckedChanged += (_, _) => change(c.Checked); Controls.Add(c); return c;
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
        AutoScaleMode = AutoScaleMode.Dpi; AutoScaleDimensions = new(96, 96);
        Font = new("Microsoft YaHei UI", 10); Text = "DeskPilot"; BackColor = Color.FromArgb(241, 245, 248); ForeColor = navy;
        ClientSize = new(430, 435); FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = MinimizeBox = ShowInTaskbar = false;
        Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath);
        tray.Icon = Icon; tray.Text = "DeskPilot"; tray.Visible = true;
        tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) { if (Visible) Hide(); else ActivatePanel(); } };
        tray.ContextMenuStrip = new();
        tray.ContextMenuStrip.Items.Add("打开 DeskPilot", null, (_, _) => ActivatePanel());
        tray.ContextMenuStrip.Items.Add("退出并恢复扩展", null, (_, _) => Quit());
        var title = TextAt("   DeskPilot", 0, 56);
        title.SetBounds(0, 0, 430, 56); title.BackColor = navy; title.ForeColor = Color.White; title.Font = new(Font.FontFamily, 16, FontStyle.Bold);
        using var run = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
        var startup = Check("登录时启动", 292, 16, run?.GetValue("DeskPilotPreview") != null, v =>
        {
            using var k = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
            if (v) k.SetValue("DeskPilotPreview", "\"" + Environment.ProcessPath + "\" --login"); else k.DeleteValue("DeskPilotPreview", false);
        });
        startup.BackColor = navy; startup.ForeColor = Color.White; startup.BringToFront();
        peer = TextAt("局域网联动  ·  未配对", 66); peer.ForeColor = teal;
        pair = Btn("开始配对", 20, 104, 188, Pair, true);
        forget = Btn("取消或解除配对", 222, 104, 188, Forget);
        take = Btn("切到本机", 20, 104, 188, () => { if (waiting) Confirm(); else Request(true); }, true);
        give = Btn("切到对端", 222, 104, 188, () => Request(false));
        status = TextAt(cfg.Key == "" ? "先在扩展模式下设置共享屏" : cfg.Label, 155, 50); status.BackColor = Color.FromArgb(221, 242, 237);
        auto = Check("自动检测输入", 20, 220, cfg.Auto, v => { cfg = cfg with { Auto = v }; paused = false; Save(); Reset(); });
        resume = Check("切回时恢复扩展", 222, 220, cfg.Resume, v => { cfg = cfg with { Resume = v }; Save(); });
        hide = Btn("仅用内屏", 20, 260, 188, () => _ = HideScreen(true));
        show = Btn("恢复扩展", 222, 260, 188, () => _ = Restore());
        settings = Btn("共享屏与快捷键", 20, 316, 188, Setup);
        Btn("解除配对", 222, 316, 188, Forget);
        TextAt("关闭窗口后仍在托盘运行", 373);
        Btn("退出", 320, 373, 90, Quit).BringToFront();
        FormClosing += (_, e) => { if (!closing && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); } };
        Shown += (_, _) => { if (login) Hide(); else ActivatePanel(); Hotkey(); if (File.Exists(FileIn(@"Link\peer"))) Start(false); };
        clock.Tick += (_, _) => Tick(); Reset(); Tick(); clock.Start();
    }
    void Hotkey()
    {
        UnregisterHotKey(Handle, 1);
        if (cfg.Shortcut && !RegisterHotKey(Handle, 1, 0x4003, 0x53)) status.Text = "Ctrl + Alt + S 已被占用";
    }
    protected override void WndProc(ref Message m)
    {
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
            var c = v.Name(i) == cfg.Key ? cfg : new Config(v.Name(i), label);
            using var f = new Form { Text = "共享屏  ·  " + label, ClientSize = new(402, 365), Font = Font, StartPosition = FormStartPosition.CenterParent, FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false };
            f.Controls.Add(new Label { Text = "请确认外屏正在显示本机。输入值使用十进制。\n未识别时可保留 0，切换时手动确认画面。", Bounds = new(18, 14, 370, 54) });
            NumericUpDown Number(string s, int y, int value)
            {
                f.Controls.Add(new Label { Text = s, Bounds = new(18, y, 180, 29) });
                var n = new NumericUpDown { Maximum = 255, Value = value, Bounds = new(205, y, 80, 28) }; f.Controls.Add(n); return n;
            }
            var local = Number("本机输入值", 76, c.Local); var other = Number("对端输入值", 114, c.Other);
            CheckBox Option(string s, int y, bool on) { var b = new CheckBox { Text = s, Checked = on, Bounds = new(18, y, 370, 30) }; f.Controls.Add(b); return b; }
            var preset = Option("HKC G25H4 专用空帧判定（NVIDIA）", 154, c.Hkc);
            preset.Enabled = label.Contains("G25H4", StringComparison.OrdinalIgnoreCase) || c.Key.Contains("HKC2521", StringComparison.OrdinalIgnoreCase);
            var direct = Option("尝试直接切换输入源（实验性 DDC 写入）", 190, c.Direct);
            var hot = Option("启用全局快捷键 Ctrl + Alt + S", 226, c.Shortcut);
            var detect = new Button { Text = "识别", Bounds = new(300, 74, 78, 30) };
            var ok = new Button { Text = "绑定并保存", Bounds = new(18, 292, 360, 40), DialogResult = DialogResult.OK };
            detect.Click += async (_, _) =>
            {
                detect.Enabled = ok.Enabled = false;
                var probe = c with { Hkc = preset.Checked };
                int n = await Task.Run(() => Signal.Read(probe));
                if (n > 0 && await Task.Run(() => Signal.Read(probe)) == n) local.Value = n;
                else if (!f.IsDisposed) MessageBox.Show(f, "未能连续读取本机输入，可保留 0。");
                if (!f.IsDisposed) detect.Enabled = ok.Enabled = true;
            };
            f.Controls.AddRange([ok, detect]);
            if (f.ShowDialog(this) != DialogResult.OK || !Snapshot.Read().Matches(c.Key)) return;
            if ((other.Value > 0 && other.Value == local.Value) || (direct.Checked && (local.Value == 0 || other.Value == 0)))
            {
                status.Text = "请设置两个不同且有效的输入值"; return;
            }
            cfg = c with { Local = (int)local.Value, Other = (int)other.Value, Hkc = preset.Enabled && preset.Checked, Direct = direct.Checked, Shortcut = hot.Checked };
            auto.Checked = cfg.Auto; resume.Checked = cfg.Resume;
            Save(); Hotkey(); status.Text = "已绑定 " + label;
        }
        finally { busy = false; Reset(); }
    }
    void Tick()
    {
        var v = Snapshot.Read();
        bool idle = !busy && tx == "";
        if (guard != null && !busy)
        {
            try { guard.Beat(); } catch (IOException) { }
            if (v.Matches(cfg.Key)) { guard.Close(); guard = null; manual = false; Reset(); }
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
        take.Visible = give.Visible = online; pair.Visible = forget.Visible = !online;
        take.Text = waiting ? "已看到本机画面" : "切到本机";
        take.Enabled = waiting || idle; give.Enabled = auto.Enabled = resume.Enabled = idle;
        settings.Enabled = idle && guard == null;
        hide.Enabled = idle && guard == null && v.Matches(cfg.Key);
        show.Enabled = idle && guard != null;
        if (!Unlocked()) { samples = 0; return; }
        if (!idle || paused || !cfg.Auto || cfg.Local == 0 || polling || manual || DateTime.UtcNow < next) return;
        if (DateTime.UtcNow - next > TimeSpan.FromSeconds(3)) samples = 0;
        if (guard == null && !v.Matches(cfg.Key) || guard != null && !cfg.Resume) return;
        Poll();
    }
    async void Poll()
    {
        polling = true; int e = epoch;
        next = DateTime.UtcNow.AddSeconds(guard == null ? 2 : 1);
        int n = await Task.Run(() => Signal.Read(cfg)); polling = false;
        if (e != epoch || busy || tx != "" || !Unlocked() || DateTime.UtcNow > next) { samples = 0; return; }
        string state = Input.Classify(n, cfg.Local, cfg.Other, cfg.Hkc);
        status.Text = state == "Here" ? "本机信号正常" : state == "Away" ? "显示器已切走" : "输入未知，保持当前布局";
        if (!Input.Transition(ref samples, state, guard != null)) return;
        if (guard == null) await HideScreen(false);
        else await Restore();
    }
    async Task<bool> HideScreen(bool byHand)
    {
        if (busy || guard != null || !Unlocked()) return false;
        var s = Snapshot.Read(); if (!s.Matches(cfg.Key)) return false;
        busy = true; Reset(); var g = new Recovery();
        try
        {
            if (!await Task.Run(() => g.Arm(s)) || !Unlocked() || !Snapshot.Read().Paths.SequenceEqual(s.Paths) || rollback)
            {
                g.Close(); status.Text = "保护未就绪，保持扩展"; return false;
            }
            guard = g;
            bool sent = await Task.Run(s.Hide);
            await Task.Delay(950);
            if (sent && g.Alive && Snapshot.Read().Holding(g.Keep) && !rollback)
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
        if (session != "" && tx == "" && !busy && Unlocked()) Send((local ? "take " : "give ") + session);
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
            case "code": code = a[1]; peer.Text = "核对两台设备  ·  " + code; pair.Text = "两边一致，确认"; ActivatePanel(); return;
            case "online": session = a[2]; peer.Text = (a[1] == "darwin" ? "Mac" : "Windows") + "  ·  已连接"; return;
            case "searching": code = ""; pair.Text = "正在搜索"; peer.Text = "请在另一台设备开始配对"; return;
            case "offline": case "unpaired": session = code = ""; Abort(); peer.Text = "对端离线  ·  本机功能可用"; return;
        }
        if (a.Length != 3) return;
        string id = a[1];
        if (phase == "abort") { if (id == tx) Abort(); return; }
        if (phase == "prepare")
        {
            if (busy || tx != "" || cfg.Key == "" || !Unlocked()) { Send("fail " + id); return; }
            role = a[2]; tx = id; requested = waiting = rollback = false; Reset();
        }
        if (id != tx) return;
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
                int seen = 0;
                for (int j = 0; j < 6 && cfg.Local != 0; j++)
                {
                    await Task.Delay(450); if (tx != id) return;
                    var n = await Task.Run(() => Signal.Read(cfg)); if (tx != id) return;
                    seen = n == cfg.Local ? seen + 1 : 0;
                    if (seen == 2) break;
                }
                ok = Unlocked() && Snapshot.Read().Matches(cfg.Key);
                if (ok && seen < 2)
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

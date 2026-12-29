// Status is a short-lived hint. prepare/release/verify still own every change.
sealed class Readiness
{
    string value = "checking";
    long updated;
    public void Reset(long now) { value = "checking"; updated = now; }
    public void Receive(string[] fields, string session, long now)
    {
        if (fields.Length != 3 || fields[0] != "status" || session == "" || fields[1] != session) return;
        if (fields[2] is not ("ready" or "bind" or "extend" or "locked" or "busy" or "disabled" or "legacy")) return;
        value = fields[2]; updated = now;
    }
    public string At(long now) => value != "legacy" && now - updated > 4000 ? "stale" : value;
    public bool Allows(long now) => At(now) is "ready" or "legacy";
    public static string Label(string state) => state switch {
        "ready" => "已就绪", "bind" => "需绑定共享屏", "extend" => "需恢复扩展",
        "locked" => "需解锁", "busy" => "正在操作", "disabled" => "未启用电脑切换",
        "legacy" => "旧版，切换时核对", "stale" => "等待更新", _ => "待核对"
    };
}

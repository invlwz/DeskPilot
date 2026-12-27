using System.Text.Json;
using var doc = JsonDocument.Parse(File.ReadAllText("Tests/fixtures.json"));
foreach (var f in doc.RootElement.GetProperty("frames").EnumerateArray())
{
    var data = Convert.FromHexString((f.GetProperty("hex").GetString() ?? "").Replace(" ", ""));
    if (Input.Classify(Input.Decode(data), 6, 0, true) != f.GetProperty("expected").GetString()) throw new Exception("frame");
}
foreach (var c in doc.RootElement.GetProperty("sequences").EnumerateArray())
{
    int count = 0, i = 0;
    int? trigger = null;
    string start = c.GetProperty("start").GetString();
    foreach (var item in c.GetProperty("samples").EnumerateArray())
    {
        i++;
        if (start != "manualDisabled" && Input.Transition(ref count, item.GetString(), start == "autoDisabled"))
        {
            trigger = i;
            break;
        }
    }
    if (trigger != c.GetProperty("firstActionAtSample").Deserialize<int?>()) throw new Exception("transition");
}
if (Input.Classify(0, 6, 0, false) != "Unknown" || Input.Classify(5, 6, 5, false) != "Away") throw new Exception("calibration");
Console.WriteLine("PASS Windows input frames, thresholds and calibration");

if (Input.SingleOutput(0) || Input.SingleOutput(3) || !Input.SingleOutput(1u << 17))
    throw new Exception("ambiguous GPU output");
if (Input.Decode([0x6e, 0x80, 0xbe]) != 0 || Input.Decode([0x6e, 0x80, 0x00]) != -1 ||
    Input.Decode([0x6e, 0x80, 0xbe, 0xff]) != -1)
    throw new Exception("null frame length or checksum");
if (Input.Classify(0, 0, 17, true) != "Unknown" || Input.Classify(18, 18, 18, true) != "Unknown" ||
    Input.Classify(0, 17, 18, false) != "Unknown" || Input.Classify(18, 17, 18, false) != "Away" ||
    Input.Classify(-1, 17, 18, true) != "Unknown" || Input.Classify(17, 17, 18, false) != "Here")
    throw new Exception("unbound, invalid or non-default calibration");
int streak = 0;
foreach (int limit in new[] { 1, 3, 6, 8, 24 })
{
    for (int j = 1; j < Math.Clamp(limit, 3, 8); j++)
        if (Input.Transition(ref streak, "Away", false, limit)) throw new Exception("early release");
    if (!Input.Transition(ref streak, "Away", false, limit) || streak != 0)
        throw new Exception("release threshold");
    if (Input.Transition(ref streak, "Here", true, limit) || Input.Transition(ref streak, "Unknown", true, limit) ||
        Input.Transition(ref streak, "Here", true, limit) || !Input.Transition(ref streak, "Here", true, limit))
        throw new Exception("two uninterrupted local readings required");
}
Console.WriteLine("PASS output binding, null frames, custom thresholds and recovery");

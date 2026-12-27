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

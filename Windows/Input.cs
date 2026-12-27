static class Input
{
    public static bool SingleOutput(uint bit) => bit != 0 && (bit & (bit - 1)) == 0;

    public static int Decode(byte[] bytes)
    {
        // Null replies can be padded with stale bytes from the last VCP reply.
        if (bytes.Length is 3 or 11 && bytes.AsSpan().StartsWith(new byte[] { 0x6e, 0x80, 0xbe })) return 0;
        if (bytes.Length == 11 && bytes.AsSpan().StartsWith(new byte[] { 0x6e, 0x88, 2, 0, 0x60, 0 }) &&
            bytes.Aggregate(0x50, (v, x) => v ^ x) == 0 && bytes[8] == 0 && bytes[9] > 0) return bytes[9];
        return -1;
    }
    public static string Classify(int n, int local, int other, bool emptyIsAway)
    {
        if (local is <= 0 or > 255 || n is < 0 or > 255 || local == other) return "Unknown";
        if (n == local) return "Here";
        if (n == 0 ? emptyIsAway : n == other) return "Away";
        return "Unknown";
    }
    public static bool Transition(ref int count, string signal, bool hidden, int confirmations = 3)
    {
        count = signal == (hidden ? "Here" : "Away") ? count + 1 : 0;
        if (count < (hidden ? 2 : Math.Clamp(confirmations, 3, 8))) return false;
        count = 0;
        return true;
    }
}

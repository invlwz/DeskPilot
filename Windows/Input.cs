static class Input
{
    public static int Decode(byte[] bytes)
    {
        if (bytes.AsSpan().StartsWith(new byte[] { 0x6e, 0x80, 0xbe })) return 0;
        if (bytes.Length == 11 && bytes.AsSpan().StartsWith(new byte[] { 0x6e, 0x88, 2, 0, 0x60, 0 }) &&
            bytes.Aggregate(0x50, (v, x) => v ^ x) == 0 && bytes[8] == 0 && bytes[9] > 0) return bytes[9];
        return -1;
    }
    public static string Classify(int n, int local, int other, bool emptyIsAway)
    {
        if (local <= 0 || n < 0) return "Unknown";
        if (n == local) return "Here";
        if (n == 0 ? emptyIsAway : n == other) return "Away";
        return "Unknown";
    }
    public static bool Transition(ref int count, string signal, bool hidden)
    {
        count = signal == (hidden ? "Here" : "Away") ? count + 1 : 0;
        return count >= (hidden ? 2 : 3);
    }
}

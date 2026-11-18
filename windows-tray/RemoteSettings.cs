namespace RemoteLink.Tray;

internal static class RemoteSettings
{
    private static readonly string path = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RemoteLink", "remote-service-address.txt");

    public static string? Origin()
    {
        string? runtime = Environment.GetEnvironmentVariable("REMOTELINK_PILOT_ORIGIN");
        if (!string.IsNullOrWhiteSpace(runtime)) return runtime.Trim();
        string? saved = File.Exists(path) ? File.ReadAllText(path).Trim() : null;
        return !string.IsNullOrWhiteSpace(saved) ? saved : null;
    }

    public static void Save(string address)
    {
        if (!Uri.TryCreate(address, UriKind.Absolute, out var endpoint) ||
            endpoint.GetLeftPart(UriPartial.Authority) != address ||
            (endpoint.Scheme != "https" && !(endpoint.Scheme == "http" && endpoint.IsLoopback)))
            throw new ArgumentException("Enter the RemoteLink HTTPS service address, such as https://remote.example.com.");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, address);
    }
}

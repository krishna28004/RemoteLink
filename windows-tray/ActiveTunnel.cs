using System.Diagnostics;
using System.Net.Http;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace RemoteLink.Tray;

// The pilot launcher owns both tunnel processes. Reopening the tray can reuse
// their addresses for as long as those exact processes are still running.
internal sealed record ActiveTunnel(string ControllerHost, string? SignalingOrigin,
    int ControllerPid, long ControllerStarted, int? SignalingPid, long? SignalingStarted)
{
    internal static void Restore()
    {
        if (!string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("RemoteLink__CloudflareHost")) ||
            !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("RemoteLink__TailscaleHost")))
            return;

        try
        {
            string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "RemoteLink", "active-quick-tunnel.json");
            if (!File.Exists(path)) return;
            var tunnel = JsonSerializer.Deserialize<ActiveTunnel>(File.ReadAllText(path));
            if (tunnel is null || !IsQuickTunnelHost(tunnel.ControllerHost) ||
                !IsSameTunnel(tunnel.ControllerPid, tunnel.ControllerStarted) ||
                !IsHealthy("https://" + tunnel.ControllerHost, requireControlProtocol: true))
                return;

            Environment.SetEnvironmentVariable("RemoteLink__CloudflareHost", tunnel.ControllerHost);
            Environment.SetEnvironmentVariable("RemoteLink__Port", "5080");
            if (tunnel.SignalingOrigin is { } origin &&
                Uri.TryCreate(origin, UriKind.Absolute, out var endpoint) &&
                origin == "https://" + endpoint.Host && IsQuickTunnelHost(endpoint.Host) &&
                tunnel.SignalingPid is { } pid && tunnel.SignalingStarted is { } started &&
                IsSameTunnel(pid, started) && IsHealthy(origin, requireControlProtocol: false))
                Environment.SetEnvironmentVariable("REMOTELINK_PILOT_ORIGIN", origin);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException)
        {
            // A stale or unreadable pilot record should not block local startup.
        }
    }

    private static bool IsQuickTunnelHost(string? host) => host is not null &&
        Regex.IsMatch(host, @"\A[a-z0-9-]+\.trycloudflare\.com\z", RegexOptions.CultureInvariant);

    private static bool IsSameTunnel(int pid, long started)
    {
        try
        {
            using var process = Process.GetProcessById(pid);
            return !process.HasExited && process.ProcessName.Equals("cloudflared", StringComparison.OrdinalIgnoreCase)
                && process.StartTime.ToUniversalTime().Ticks == started;
        }
        catch (Exception error) when (error is ArgumentException or InvalidOperationException
            or System.ComponentModel.Win32Exception or NotSupportedException)
        {
            return false;
        }
    }

    private static bool IsHealthy(string origin, bool requireControlProtocol)
    {
        try
        {
            using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(2) };
            using var response = client.GetAsync(origin + "/health", HttpCompletionOption.ResponseHeadersRead)
                .GetAwaiter().GetResult();
            if (!response.IsSuccessStatusCode) return false;
            using var stream = response.Content.ReadAsStream();
            using var health = JsonDocument.Parse(stream);
            JsonElement root = health.RootElement;
            if (!root.TryGetProperty("status", out var status) || status.GetString() != "ready") return false;
            return !requireControlProtocol ||
                (root.TryGetProperty("protocol", out var protocol) && protocol.GetInt32() == 1);
        }
        catch (Exception error) when (error is HttpRequestException or TaskCanceledException or
            IOException or JsonException or InvalidOperationException)
        {
            return false;
        }
    }
}

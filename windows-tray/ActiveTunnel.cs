using System.Diagnostics;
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
                !IsSameTunnel(tunnel.ControllerPid, tunnel.ControllerStarted))
                return;

            Environment.SetEnvironmentVariable("RemoteLink__CloudflareHost", tunnel.ControllerHost);
            Environment.SetEnvironmentVariable("RemoteLink__Port", "5080");
            if (tunnel.SignalingOrigin is { } origin &&
                Uri.TryCreate(origin, UriKind.Absolute, out var endpoint) &&
                origin == "https://" + endpoint.Host && IsQuickTunnelHost(endpoint.Host) &&
                tunnel.SignalingPid is { } pid && tunnel.SignalingStarted is { } started &&
                IsSameTunnel(pid, started))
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
}

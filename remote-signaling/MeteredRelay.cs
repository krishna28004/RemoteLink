using System.Net.Http.Json;
using System.Text.RegularExpressions;
using Microsoft.Extensions.Hosting;

// One rotation per instance, never an outbound provider request under a room lock.
internal sealed class MeteredRelay : BackgroundService
{
    private readonly Uri endpoint;
    private sealed record Response(string Username, string Password, int ExpiryInSeconds);
    private sealed record Lease(DateTimeOffset Until, object Server);
    private volatile Lease? active;
    private readonly int propagationDelaySeconds;
    private MeteredRelay(string app, string secret, int delay)
    {
        propagationDelaySeconds = delay;
        endpoint = new Uri($"https://{app}.metered.live/api/v1/turn/credential?secretKey={Uri.EscapeDataString(secret)}");
    }

    public static MeteredRelay? Configure(string? app, string? key, string? host, string provision, int propagationDelaySeconds = 125)
    {
        if (string.IsNullOrWhiteSpace(app) && string.IsNullOrWhiteSpace(key)) return null;
        if (host != null || string.IsNullOrWhiteSpace(key) || key == provision ||
            !Regex.IsMatch(app ?? "", @"\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z"))
            throw new InvalidOperationException("Use either coturn or a Metered app slug and separate secret key.");
        if (propagationDelaySeconds is < 0 or > 300) throw new InvalidOperationException("Invalid TURN propagation delay.");
        return new MeteredRelay(app!, key, propagationDelaySeconds);
    }

    public object? Current(DateTimeOffset now) =>
        active is { } lease && now < lease.Until.AddMinutes(-10) ? lease.Server : null;

    internal async Task Rotate(HttpClient client, TimeProvider clock, CancellationToken stop)
    {
        var issued = clock.GetUtcNow();
        using var result = await client.PostAsJsonAsync(endpoint,
            new { expiryInSeconds = 3600, label = "RemoteLink" }, stop);
        result.EnsureSuccessStatusCode();
        var data = await result.Content.ReadFromJsonAsync<Response>(stop);
        if (data?.ExpiryInSeconds != 3600 || string.IsNullOrWhiteSpace(data.Username) ||
            string.IsNullOrWhiteSpace(data.Password)) throw new InvalidDataException();
        // Allow propagation to the provider's edge before handing out the new lease.
        // A successful API response can precede edge activation, including after a cold start.
        await Task.Delay(TimeSpan.FromSeconds(propagationDelaySeconds), clock, stop);
        stop.ThrowIfCancellationRequested();
        active = new Lease(issued.AddHours(1), new {
            urls = new[] { "turn:standard.relay.metered.ca:80?transport=udp",
                "turn:standard.relay.metered.ca:443?transport=udp",
                "turn:standard.relay.metered.ca:80?transport=tcp",
                "turns:standard.relay.metered.ca:443?transport=tcp" },
            username = data.Username, credential = data.Password });
    }

    protected override async Task ExecuteAsync(CancellationToken stop)
    {
        using var client = new HttpClient(new SocketsHttpHandler {
            AllowAutoRedirect = false, ActivityHeadersPropagator = null
        }) { Timeout = TimeSpan.FromSeconds(12), MaxResponseContentBufferSize = 16384 };
        while (!stop.IsCancellationRequested)
        {
            try
            {
                await Rotate(client, TimeProvider.System, stop);
                await Task.Delay(TimeSpan.FromMinutes(35), stop);
            }
            catch (OperationCanceledException) when (stop.IsCancellationRequested) { break; }
            catch (Exception)
            {
                // Neither exception text nor the request URI is safe to log.
                Console.Error.WriteLine("Managed TURN refresh failed. Retrying in three minutes.");
                await Task.Delay(TimeSpan.FromMinutes(3), stop);
            }
        }
    }
}

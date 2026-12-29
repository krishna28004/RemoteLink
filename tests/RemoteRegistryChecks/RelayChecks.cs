using System.Text.Json;

internal sealed class RelayChecks : HttpMessageHandler
{
    private bool outage;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
    {
        if (request.Method != HttpMethod.Post || request.RequestUri?.Host != "sample.metered.live")
            throw new InvalidOperationException();
        if (outage) throw new HttpRequestException();
        return Task.FromResult(new HttpResponseMessage {
            Content = new StringContent("""{"username":"short","password":"temporary","expiryInSeconds":3600,"apiKey":"hidden"}""")
        });
    }

    private sealed class FastClock : TimeProvider
    {
        public int Delays;
        public Action? DuringDelay;
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan due, TimeSpan period)
        {
            DuringDelay?.Invoke();
            Delays++;
            if (due < TimeSpan.FromMinutes(2)) throw new InvalidOperationException();
            return System.CreateTimer(callback, state, TimeSpan.Zero, period);
        }
    }

    public static async Task Run()
    {
        foreach (var slug in new[] { "", "host/path", "host.other", "app@host" })
        {
            try { MeteredRelay.Configure(slug, "not-a-key", null, "other"); }
            catch (InvalidOperationException) { continue; }
            throw new Exception("Invalid TURN app accepted");
        }
        using var relay = MeteredRelay.Configure("sample", "not-a-key", null, "other")!;
        var mock = new RelayChecks();
        using var client = new HttpClient(mock);
        var clock = new FastClock();
        clock.DuringDelay = () => {
            if (relay.Current(clock.GetUtcNow()) != null) throw new Exception("Early credentials");
        };
        await relay.Rotate(client, clock, default);
        if (clock.Delays != 1) throw new Exception("Cold start skipped edge propagation");
        clock.DuringDelay = () => {
            if (relay.Current(clock.GetUtcNow()) == null) throw new Exception("Lost prior lease during rotation");
        };
        await relay.Rotate(client, clock, default);
        if (clock.Delays != 2) throw new Exception("Rotation delay missing");
        mock.outage = true;
        try { await relay.Rotate(client, clock, default); throw new Exception("Expected outage"); }
        catch (HttpRequestException) { }
        string payload = JsonSerializer.Serialize(relay.Current(clock.GetUtcNow()));
        if (payload.Contains("hidden") || payload.Contains("not-a-key") || !payload.Contains("temporary")
            || !payload.Contains("turns:") || !payload.Contains("transport=udp")
            || relay.Current(clock.GetUtcNow().AddMinutes(51)) != null)
            throw new Exception("Unsafe TURN response");
        Console.WriteLine("PASS: managed relay configuration, rotation, outage, expiry and filtering (mock).");
    }
}

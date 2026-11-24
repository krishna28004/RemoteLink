using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using RemoteLink.Companion;

namespace RemoteLink.Tray;

internal sealed record RemoteConnectRequest(string Id, string PhoneId);

// The companion keeps an outbound, authenticated presence lease. No Windows
// input port is opened to the internet by this component.
internal sealed class RemoteInbox : IDisposable
{
    private readonly Uri origin;
    private readonly Action<string> report;
    private readonly Action<RemoteConnectRequest> deliver;
    private readonly CancellationTokenSource stopped = new();
    private readonly HttpClient http = new(new HttpClientHandler { AllowAutoRedirect = false })
        { Timeout = TimeSpan.FromSeconds(10) };
    private readonly HashSet<string> dispatched = [];
    private readonly Task worker;

    public RemoteInbox(string address, Action<string> report, Action<RemoteConnectRequest> deliver)
    {
        if (!Uri.TryCreate(address, UriKind.Absolute, out var endpoint) ||
            endpoint.GetLeftPart(UriPartial.Authority) != address ||
            (endpoint.Scheme != "https" && !(endpoint.Scheme == "http" && endpoint.IsLoopback)))
            throw new ArgumentException("Remote access requires a trusted HTTPS service address.", nameof(address));
        origin = endpoint;
        this.report = report;
        this.deliver = deliver;
        worker = Task.Run(RunAsync);
    }

    private async Task RunAsync()
    {
        string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "RemoteLink", "remote-pilot");
        while (!stopped.IsCancellationRequested)
        {
            try
            {
                using var identity = PilotIdentity.Load(folder, out _);
                string credential = await AuthenticateAsync(identity);
                DateTimeOffset renewed = DateTimeOffset.UtcNow;
                DateTimeOffset nextPresence = DateTimeOffset.MinValue;
                DateTimeOffset nextPhoneSync = DateTimeOffset.MinValue;
                string? phoneSyncIssue = null;
                while (!stopped.IsCancellationRequested)
                {
                    if (DateTimeOffset.UtcNow - renewed >= TimeSpan.FromHours(10))
                    {
                        credential = await AuthenticateAsync(identity);
                        renewed = DateTimeOffset.UtcNow;
                    }
                    if (DateTimeOffset.UtcNow >= nextPresence)
                    {
                        await RequestAsync(HttpMethod.Put, "/v1/devices/pc/presence", credential, new { online = true },
                            "presence heartbeat");
                        nextPresence = DateTimeOffset.UtcNow.AddSeconds(10);
                        report(phoneSyncIssue is null ? "Remote access: online" :
                            "Remote access: online; approved-phone sync pending (" + phoneSyncIssue + ")");
                    }
                    if (DateTimeOffset.UtcNow >= nextPhoneSync)
                    {
                        nextPhoneSync = DateTimeOffset.UtcNow.AddSeconds(10);
                        try
                        {
                            await SyncTrustedPhonesAsync(identity, credential);
                            phoneSyncIssue = null;
                            report("Remote access: online");
                        }
                        catch (OperationCanceledException) when (stopped.IsCancellationRequested) { break; }
                        catch (Exception error) when (IsRecoverableRemoteError(error))
                        {
                            phoneSyncIssue = DescribeFailure(error, "approved-phone sync");
                            report("Remote access: online; approved-phone sync pending (" + phoneSyncIssue + ")");
                        }
                    }
                    var pending = await RequestAsync<RemoteConnectRequest[]>(HttpMethod.Get,
                        "/v1/connections/" + identity.DeviceId + "/pending", credential,
                        operation: "connection polling") ?? [];
                    foreach (var request in pending)
                    {
                        if (request.Id.Length != 32 || request.PhoneId.Length != 32 || !dispatched.Add(request.Id)) continue;
                        deliver(request);
                    }
                    await Task.Delay(2000, stopped.Token);
                }
            }
            catch (OperationCanceledException) when (stopped.IsCancellationRequested) { break; }
            catch (Exception error) when (error is HttpRequestException or IOException or
                UnauthorizedAccessException or System.Security.Cryptography.CryptographicException or JsonException or TaskCanceledException)
            {
                report("Remote access: offline (" + DescribeFailure(error, "signaling request") + ")");
                try { await Task.Delay(5000, stopped.Token); }
                catch (OperationCanceledException) { break; }
            }
        }
    }

    private async Task<string> AuthenticateAsync(PilotIdentity identity)
    {
        var challenge = await RequestAsync<Challenge>(HttpMethod.Post, "/v1/devices/pc/challenge", null,
            new { deviceId = identity.DeviceId, publicKey = identity.PublicKey }, "PC authentication challenge") ??
            throw new InvalidDataException("Missing PC challenge.");
        if (challenge.Nonce is null || challenge.Nonce.Length != 64 || !challenge.Nonce.All(Uri.IsHexDigit))
            throw new InvalidDataException("Invalid PC challenge.");
        string transcript = "remotelink-pc-enroll-v1\n" + identity.DeviceId + "\n" + challenge.Nonce;
        var session = await RequestAsync<CredentialResponse>(HttpMethod.Post, "/v1/devices/pc/complete", null,
            new { deviceId = identity.DeviceId, nonce = challenge.Nonce, signature = identity.Sign(transcript) },
            "PC authentication proof") ??
            throw new InvalidDataException("Missing PC credential.");
        if (session.Credential is null || session.Credential.Length != 64 ||
            !session.Credential.All(Uri.IsHexDigit)) throw new InvalidDataException("Invalid PC credential.");
        return session.Credential;
    }

    private async Task SyncTrustedPhonesAsync(PilotIdentity identity, string credential)
    {
        string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "RemoteLink");
        string pilotFolder = Path.Combine(root, "remote-pilot");
        var approved = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var stores = new List<DeviceStore>();
        foreach (string storePath in new[] { Path.Combine(root, "trusted-devices.dat"),
                     Path.Combine(pilotFolder, "phones.dpapi") })
        {
            var store = new DeviceStore(storePath);
            stores.Add(store);
            foreach (TrustedDevice device in store.List())
                approved[device.Id] = device.PublicKey;
        }

        try
        {
            var revocations = await RequestAsync<Revocations>(HttpMethod.Get,
                "/v1/devices/pc/" + identity.DeviceId + "/revocations", credential,
                operation: "revocation sync");
            foreach (string phoneId in revocations?.PhoneIds ?? [])
            {
                approved.Remove(phoneId);
                foreach (var store in stores) store.Revoke(phoneId);
            }
        }
        catch (HttpRequestException error) when (error.StatusCode == System.Net.HttpStatusCode.NotFound)
        {
            // Older signaling builds do not expose the tombstone list. The
            // server still rejects a revoked key; keep syncing the rest.
        }

        foreach (var phone in approved)
            await RequestAsync(HttpMethod.Post, "/v1/devices/phone", credential,
                new { pcId = identity.DeviceId, deviceId = phone.Key, publicKey = phone.Value },
                "approved-phone sync");

        // This cache contains public device IDs only. It lets the companion remove
        // stale server authorization after a phone is revoked from either tray list.
        string cachePath = Path.Combine(pilotFolder, "synced-phone-ids.json");
        HashSet<string> previous = [];
        if (File.Exists(cachePath))
        {
            try
            {
                previous = JsonSerializer.Deserialize<HashSet<string>>(File.ReadAllText(cachePath)) ?? [];
            }
            catch (JsonException) { }
        }
        foreach (string removed in previous.Except(approved.Keys, StringComparer.OrdinalIgnoreCase))
        {
            try { await RequestAsync<object>(HttpMethod.Delete, "/v1/devices/phone/" + removed, credential,
                operation: "phone removal sync"); }
            catch (HttpRequestException error) when (error.StatusCode == System.Net.HttpStatusCode.NotFound) { }
        }
        Directory.CreateDirectory(pilotFolder);
        string temp = cachePath + ".tmp";
        await File.WriteAllTextAsync(temp, JsonSerializer.Serialize(approved.Keys));
        File.Move(temp, cachePath, true);
    }

    public async Task RevokeAsync(string phoneId)
    {
        if (phoneId.Length != 32 || !phoneId.All(Uri.IsHexDigit))
            throw new ArgumentException("Invalid phone identity.", nameof(phoneId));
        string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "RemoteLink", "remote-pilot");
        _ = new DeviceStore(Path.Combine(folder, "phones.dpapi")).Revoke(phoneId);
        using var identity = PilotIdentity.Load(folder, out _);
        string credential = await AuthenticateAsync(identity);
        try { await RequestAsync<object>(HttpMethod.Delete, "/v1/devices/phone/" + phoneId, credential,
            operation: "phone revocation"); }
        catch (HttpRequestException error) when (error.StatusCode == System.Net.HttpStatusCode.NotFound) { }
    }

    private async Task<T?> RequestAsync<T>(HttpMethod method, string path, string? credential, object? body = null,
        string operation = "signaling request")
    {
        using var request = new HttpRequestMessage(method, new Uri(origin, path));
        if (credential is not null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", credential);
        if (body is not null) request.Content = JsonContent.Create(body);
        using var response = await http.SendAsync(request, stopped.Token);
        if (!response.IsSuccessStatusCode)
            throw new RemoteHttpException(operation, response.StatusCode);
        return response.StatusCode == System.Net.HttpStatusCode.NoContent ? default :
            await response.Content.ReadFromJsonAsync<T>(cancellationToken: stopped.Token);
    }

    private Task RequestAsync(HttpMethod method, string path, string credential, object body,
        string operation = "signaling request") =>
        RequestAsync<object>(method, path, credential, body, operation);

    private static bool IsRecoverableRemoteError(Exception error) => error is HttpRequestException or IOException or
        UnauthorizedAccessException or System.Security.Cryptography.CryptographicException or JsonException or TaskCanceledException;

    private static string DescribeFailure(Exception error, string stage)
    {
        if (error is RemoteHttpException httpError)
            return "HTTP " + (int)httpError.ResponseCode + " during " + httpError.Operation;
        return error.GetType().Name + " during " + stage;
    }

    public void Dispose()
    {
        stopped.Cancel();
        try { worker.Wait(TimeSpan.FromSeconds(2)); } catch (AggregateException) { }
        http.Dispose();
        stopped.Dispose();
    }

    private sealed record Challenge(string Nonce);
    private sealed record CredentialResponse(string Credential);
    private sealed record Revocations(string[] PhoneIds);
    private sealed class RemoteHttpException(string operation, System.Net.HttpStatusCode statusCode)
        : HttpRequestException("Remote signaling request failed.", null, statusCode)
    {
        public string Operation { get; } = operation;
        public System.Net.HttpStatusCode ResponseCode { get; } = statusCode;
    }
}

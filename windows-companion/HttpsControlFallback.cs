using System.Security.Cryptography;
using System.Text;
using RemoteLink.Companion.Input;

namespace RemoteLink.Companion;

// One authenticated HTTPS input lease when a browser cannot establish WSS.
// The normal WebSocket and this fallback compete for the same Pairing lease.
internal sealed class HttpsControlFallback : IDisposable
{
    private readonly Lock gate = new();
    private readonly Pairing pairing;
    private readonly Func<InputCommand, bool> send;
    private readonly Action<string> report;
    private readonly Timer timer;
    private CancellationTokenSource? lease;
    private ControlInputSession? input;
    private byte[]? credentialHash;
    private DateTimeOffset lastActivity;

    public HttpsControlFallback(Pairing pairing, Func<InputCommand, bool> send, Action<string> report)
    {
        this.pairing = pairing;
        this.send = send;
        this.report = report;
        timer = new Timer(_ => { lock (gate) Expire(); }, null, TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(5));
    }

    public bool Start(string? credential)
    {
        lock (gate)
        {
            Expire();
            if (!pairing.IsApproved(credential) || lease is not null) return false;
            var current = pairing.Connect(credential, null, out _);
            if (current is null) return false;
            lease = current;
            credentialHash = Hash(credential!);
            input = new ControlInputSession(
                command => pairing.Apply(current, () => send(command)),
                requestId => pairing.ApplySleep(current, requestId, WindowsPower.TryScheduleSleep));
            lastActivity = DateTimeOffset.UtcNow;
            report("Phone connected over HTTPS fallback.");
            return true;
        }
    }

    public InputResult? Receive(string? credential, ReadOnlyMemory<byte> message)
    {
        lock (gate)
        {
            Expire();
            if (lease is null || !Matches(credential) || !pairing.IsApproved(credential)) return null;
            lastActivity = DateTimeOffset.UtcNow;
            bool isSleep = InputCommand.TryParse(message, out var parsed) && parsed.Kind == InputKind.Sleep;
            var result = input!.Receive(message);
            if (isSleep && result == InputResult.Accepted) Close();
            return result;
        }
    }

    public void Stop(string? credential)
    {
        lock (gate)
            if (Matches(credential)) Close();
    }

    private void Expire()
    {
        if (lease is not null && (lease.IsCancellationRequested ||
            DateTimeOffset.UtcNow - lastActivity > TimeSpan.FromSeconds(15))) Close();
    }

    private void Close()
    {
        if (lease is null) return;
        pairing.Release(lease);
        lease = null;
        input = null;
        credentialHash = null;
        report("Phone disconnected from HTTPS fallback.");
    }

    private bool Matches(string? credential) => credential is not null && credentialHash is not null &&
        CryptographicOperations.FixedTimeEquals(Hash(credential), credentialHash);

    private static byte[] Hash(string credential) => SHA256.HashData(Encoding.UTF8.GetBytes(credential));

    public void Dispose()
    {
        timer.Dispose();
        lock (gate) Close();
    }
}

using System.Security.Cryptography;
using System.Text;

namespace RemoteLink.Companion;

internal sealed class Pairing
{
    private readonly object gate = new();
    private string? inviteHash;
    private DateTimeOffset inviteExpires;
    private Pending? pending;
    private string? sessionHash;
    private DateTimeOffset sessionExpires;
    private string? activeDeviceId;
    private string? ticketHash;
    private DateTimeOffset ticketExpires;
    private CancellationTokenSource? active;
    private bool paused;
    private readonly HashSet<string> completedSleepRequests = new(StringComparer.Ordinal);
    private readonly Queue<string> sleepRequestOrder = new();

    public Pairing(bool startPaused = false) => paused = startPaused;

    public bool Paused
    {
        get { lock (gate) return paused; }
    }

    public string Open()
    {
        lock (gate)
        {
            string code = Token();
            inviteHash = Hash(code);
            inviteExpires = DateTimeOffset.UtcNow.AddMinutes(2);
            pending = null;
            return code;
        }
    }

    public (string Proof, string Confirmation)? Request(string invitation)
    {
        lock (gate)
        {
            if (!Matches(invitation, inviteHash) || DateTimeOffset.UtcNow >= inviteExpires)
                return null;

            inviteHash = null;
            string proof = Token();
            string confirmation = Convert.ToHexString(RandomNumberGenerator.GetBytes(3));
            pending = new(Hash(proof), confirmation, DateTimeOffset.UtcNow.AddMinutes(2), false);
            return (proof, confirmation);
        }
    }

    public string? PendingConfirmation()
    {
        lock (gate)
            return pending is { Approved: false } item && DateTimeOffset.UtcNow < item.Expires
                ? item.Confirmation : null;
    }

    public bool Approve(string confirmation)
    {
        lock (gate)
        {
            if (paused || pending is not { Approved: false } item || DateTimeOffset.UtcNow >= item.Expires
                || !string.Equals(item.Confirmation, confirmation, StringComparison.OrdinalIgnoreCase))
                return false;

            pending = item with { Approved = true };
            return true;
        }
    }

    public bool Deny(string confirmation)
    {
        lock (gate)
        {
            if (pending is not { } item || !string.Equals(item.Confirmation, confirmation, StringComparison.OrdinalIgnoreCase))
                return false;
            pending = null;
            return true;
        }
    }

    public (string State, string? Session) Poll(string? proof)
    {
        lock (gate)
        {
            if (pending is not { } item || DateTimeOffset.UtcNow >= item.Expires || !Matches(proof, item.Hash))
                return ("unavailable", null);
            if (!item.Approved)
                return ("pending", null);

            pending = null;
            RevokeSession();
            string session = Token();
            sessionHash = Hash(session);
            sessionExpires = DateTimeOffset.UtcNow.AddHours(8);
            return ("approved", session);
        }
    }

    public bool IsApproved(string? credential)
    {
        lock (gate)
            return !paused && DateTimeOffset.UtcNow < sessionExpires && Matches(credential, sessionHash);
    }

    public string? CreateDeviceSession(string deviceId)
    {
        lock (gate)
        {
            if (paused) return null;
            RevokeSession();
            string session = Token();
            sessionHash = Hash(session);
            sessionExpires = DateTimeOffset.UtcNow.AddHours(8);
            activeDeviceId = deviceId;
            return session;
        }
    }

    public void AttachDeviceToCurrentSession(string credential, string deviceId)
    {
        lock (gate)
            if (IsApproved(credential)) activeDeviceId = deviceId;
    }

    public void RevokeDevice(string deviceId)
    {
        lock (gate)
            if (activeDeviceId == deviceId) RevokeSession();
    }

    public string? IssueControlTicket(string? credential)
    {
        lock (gate)
        {
            if (!IsApproved(credential)) return null;
            string ticket = Token();
            ticketHash = Hash(ticket);
            ticketExpires = DateTimeOffset.UtcNow.AddSeconds(30);
            return ticket;
        }
    }

    public CancellationTokenSource? Connect(string? credential, string? ticket, out bool duplicate)
    {
        lock (gate)
        {
            duplicate = false;
            if (paused) return null;
            // A one-use upgrade ticket is never a substitute for the approved session.
            if (!IsApproved(credential)) return null;
            bool validTicket = DateTimeOffset.UtcNow < ticketExpires && Matches(ticket, ticketHash);
            if (ticket is not null && !validTicket) return null;
            if (validTicket) ticketHash = null;
            if (active is not null)
            {
                duplicate = true;
                return null;
            }

            active = new CancellationTokenSource(sessionExpires - DateTimeOffset.UtcNow > TimeSpan.Zero
                ? sessionExpires - DateTimeOffset.UtcNow : TimeSpan.Zero);
            return active;
        }
    }

    public bool Apply(CancellationTokenSource lease, Func<bool> send)
    {
        lock (gate)
            return active == lease && !lease.IsCancellationRequested && DateTimeOffset.UtcNow < sessionExpires && send();
    }

    public bool ApplySleep(CancellationTokenSource lease, string requestId, Func<bool> schedule)
    {
        lock (gate)
        {
            if (active != lease || lease.IsCancellationRequested || DateTimeOffset.UtcNow >= sessionExpires || paused)
                return false;
            if (completedSleepRequests.Contains(requestId)) return true;
            if (!schedule()) return false;
            completedSleepRequests.Add(requestId);
            sleepRequestOrder.Enqueue(requestId);
            while (sleepRequestOrder.Count > 1024)
                completedSleepRequests.Remove(sleepRequestOrder.Dequeue());
            return true;
        }
    }

    public void Release(CancellationTokenSource lease)
    {
        lock (gate)
        {
            if (active == lease)
                active = null;
            lease.Dispose();
        }
    }

    public void Revoke()
    {
        lock (gate)
        {
            pending = null;
            inviteHash = null;
            RevokeSession();
        }
    }

    public void Pause()
    {
        lock (gate)
        {
            paused = true;
            RevokeSession();
        }
    }

    public void Resume()
    {
        lock (gate) paused = false;
    }

    private void RevokeSession()
    {
        sessionHash = null;
        activeDeviceId = null;
        ticketHash = null;
        // Retire the old lease before a newly authenticated session connects.
        // Apply() still rejects input from the retired lease, even if its socket
        // takes time to observe cancellation and close.
        var retired = active;
        active = null;
        retired?.Cancel();
    }

    private static string Token() => Convert.ToHexString(RandomNumberGenerator.GetBytes(24));
    private static string Hash(string token) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token)));

    private static bool Matches(string? token, string? expected) =>
        token is { Length: 48 } && expected is not null &&
        CryptographicOperations.FixedTimeEquals(Convert.FromHexString(Hash(token)), Convert.FromHexString(expected));

    private sealed record Pending(string Hash, string Confirmation, DateTimeOffset Expires, bool Approved);
}

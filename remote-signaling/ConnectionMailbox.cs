using System.Security.Cryptography;

// Short-lived routing requests. Authentication is checked by the API on every
// operation; this mailbox never grants Windows input access.
internal sealed class ConnectionMailbox(TimeProvider? timeProvider = null)
{
    private readonly TimeProvider clock = timeProvider ?? TimeProvider.System;
    private readonly object gate = new();
    private readonly Dictionary<string, Request> requests = new(StringComparer.Ordinal);

    public Request? Create(string pcId, string phoneId)
    {
        lock (gate)
        {
            Clean();
            var existing = requests.Values.FirstOrDefault(item => item.PcId == pcId && item.PhoneId == phoneId && item.RoomId is null);
            if (existing is not null) return existing;
            // A completed request contains a single-use invitation; never reuse it on reconnect.
            foreach (var old in requests.Where(entry => entry.Value.PcId == pcId &&
                entry.Value.PhoneId == phoneId).Select(entry => entry.Key).ToArray())
                requests.Remove(old);
            if (requests.Count >= 256) return null;
            var request = new Request(Convert.ToHexString(RandomNumberGenerator.GetBytes(16)),
                pcId, phoneId, clock.GetUtcNow().AddMinutes(2));
            requests.Add(request.Id, request);
            return request;
        }
    }

    public Request[] Pending(string pcId)
    {
        lock (gate)
        {
            Clean();
            return requests.Values.Where(item => item.PcId == pcId && item.RoomId is null).ToArray();
        }
    }

    public bool Complete(string pcId, string id, string roomId, string invitation) =>
        CompleteRequest(pcId, id, roomId, invitation) is not null;

    public Request? CompleteRequest(string pcId, string id, string roomId, string invitation)
    {
        lock (gate)
        {
            Clean();
            if (!requests.TryGetValue(id, out var request) || request.PcId != pcId || request.RoomId is not null)
                return null;
            var completed = request with { RoomId = roomId, Invitation = invitation };
            requests[id] = completed;
            return completed;
        }
    }

    public Request? Get(string pcId, string phoneId, string id)
    {
        lock (gate)
        {
            Clean();
            return requests.TryGetValue(id, out var request) && request.PcId == pcId && request.PhoneId == phoneId
                ? request : null;
        }
    }

    private void Clean()
    {
        var now = clock.GetUtcNow();
        foreach (var id in requests.Where(item => item.Value.Expires <= now).Select(item => item.Key).ToArray())
            requests.Remove(id);
    }

    internal sealed record Request(string Id, string PcId, string PhoneId, DateTimeOffset Expires,
        string? RoomId = null, string? Invitation = null);
}

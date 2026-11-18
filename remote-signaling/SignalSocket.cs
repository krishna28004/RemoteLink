using System.Net.WebSockets;
using System.Text.Json;
using System.Threading.Channels;

internal static class SignalSocket
{
    public const string Protocol = "remotelink.signal.v1";
    private const int MaxMessageSize = 24 * 1024;

    public static async Task Run(HttpContext http, Room room, Peer role)
    {
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(
            http.RequestAborted, room.SignalStopped.Token);
        lifetime.CancelAfter(TimeSpan.FromSeconds(Math.Max(0, (room.Expires - DateTimeOffset.UtcNow).TotalSeconds)));
        try
        {
            using var socket = await http.WebSockets.AcceptWebSocketAsync(Protocol);
            var inbox = role == Peer.Host ? room.ToHost.Reader : room.ToPhone.Reader;
            var outbox = role == Peer.Host ? room.ToPhone.Writer : room.ToHost.Writer;
            var sending = Send(socket, inbox, lifetime.Token);
            var receiving = Receive(socket, outbox, role, lifetime.Token);
            await Task.WhenAny(sending, receiving);
            await lifetime.CancelAsync();
            await Task.WhenAll(sending, receiving);
        }
        catch (Exception error) when (error is OperationCanceledException or WebSocketException)
        {
            // A failed or expired negotiation requires a fresh room.
        }
        finally
        {
            await room.SignalStopped.CancelAsync();
        }
    }

    private static async Task Send(WebSocket socket, ChannelReader<byte[]> inbox, CancellationToken token)
    {
        await foreach (var frame in inbox.ReadAllAsync(token))
            await socket.SendAsync(frame.AsMemory(), WebSocketMessageType.Text, true, token);
    }

    private static async Task Receive(WebSocket socket, ChannelWriter<byte[]> outbox, Peer role, CancellationToken token)
    {
        byte[] buffer = new byte[MaxMessageSize];
        string nextDescription = role == Peer.Phone ? "offer" : "answer";
        int candidates = 0;
        while (!token.IsCancellationRequested)
        {
            int length = 0;
            ValueWebSocketReceiveResult result;
            do
            {
                if (length == buffer.Length) return;
                result = await socket.ReceiveAsync(buffer.AsMemory(length), token);
                if (result.MessageType != WebSocketMessageType.Text) return;
                length += result.Count;
            } while (!result.EndOfMessage);

            var payload = buffer.AsMemory(0, length);
            if (!TryClassify(payload, ref nextDescription, ref candidates)) return;
            if (!outbox.TryWrite(payload.ToArray())) return;
        }
    }

    private static bool TryClassify(ReadOnlyMemory<byte> payload, ref string nextDescription, ref int candidates)
    {
        try
        {
            using var document = JsonDocument.Parse(payload, new JsonDocumentOptions { MaxDepth = 5 });
            var root = document.RootElement;
            if (!root.TryGetProperty("type", out var type)) return false;
            switch (type.GetString())
            {
                case "description":
                    if (!root.TryGetProperty("description", out var description) ||
                        !description.TryGetProperty("type", out var kind) ||
                        kind.GetString() != nextDescription ||
                        !description.TryGetProperty("sdp", out var sdp) ||
                        sdp.GetString() is not { Length: > 0 and <= 16384 }) return false;
                    nextDescription = nextDescription == "offer" ? "answer" : "offer";
                    candidates = 0;
                    return true;
                case "candidate":
                    return candidates < 64 && ++candidates <= 64 &&
                        root.TryGetProperty("candidate", out var candidate) &&
                        candidate.TryGetProperty("candidate", out var line) &&
                        line.GetString() is { Length: > 0 and <= 2048 };
                default:
                    return false;
            }
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException)
        {
            return false;
        }
    }
}

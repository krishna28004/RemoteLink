using System.Net.WebSockets;
using System.Text;
using RemoteLink.Companion.Input;

namespace RemoteLink.Companion;

internal static class ControlChannel
{
    private static readonly byte[] Ready = Encoding.UTF8.GetBytes("""{"v":1,"type":"ready"}""");
    private static readonly byte[] Pong = Encoding.UTF8.GetBytes("""{"v":1,"type":"pong"}""");
    private static readonly byte[] InputUnavailable =
        Encoding.UTF8.GetBytes("""{"v":1,"type":"error","code":"input-unavailable"}""");

    public static async Task Run(HttpContext context, Pairing pairing, CancellationTokenSource lease)
    {
        try
        {
            string? protocol = context.Request.Headers.SecWebSocketProtocol.ToString().Contains("remotelink.v1", StringComparison.Ordinal)
                ? "remotelink.v1" : null;
            using var socket = await context.WebSockets.AcceptWebSocketAsync(protocol);
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(lease.Token, context.RequestAborted);
            deadline.CancelAfter(TimeSpan.FromSeconds(12));
            var buffer = new byte[4096];
            var input = new ControlInputSession(command => pairing.Apply(lease, () => WindowsInput.TrySend(command)));
            await socket.SendAsync(Ready.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);

            while (!deadline.IsCancellationRequested)
            {
                int used = 0;
                ValueWebSocketReceiveResult result;
                do
                {
                    if (used == buffer.Length)
                    {
                        await socket.CloseOutputAsync(WebSocketCloseStatus.MessageTooBig, "message-limit", deadline.Token);
                        return;
                    }
                    result = await socket.ReceiveAsync(buffer.AsMemory(used), deadline.Token);
                    if (result.MessageType == WebSocketMessageType.Close)
                    {
                        await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, "closed", deadline.Token);
                        return;
                    }
                    if (result.MessageType != WebSocketMessageType.Text)
                    {
                        await socket.CloseOutputAsync(WebSocketCloseStatus.InvalidMessageType, "text-required", deadline.Token);
                        return;
                    }
                    used += result.Count;
                } while (!result.EndOfMessage);

                switch (input.Receive(buffer.AsMemory(0, used)))
                {
                    case InputResult.Pong:
                        deadline.CancelAfter(TimeSpan.FromSeconds(12));
                        await socket.SendAsync(Pong.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
                        break;
                    case InputResult.Invalid:
                        await socket.CloseOutputAsync(WebSocketCloseStatus.PolicyViolation, "invalid-input", deadline.Token);
                        return;
                    case InputResult.RateLimited:
                        await socket.CloseOutputAsync(WebSocketCloseStatus.PolicyViolation, "rate-limit", deadline.Token);
                        return;
                    case InputResult.InputUnavailable when !deadline.IsCancellationRequested:
                        await socket.SendAsync(InputUnavailable.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
                        break;
                }
            }
        }
        catch (Exception exception) when (exception is OperationCanceledException or WebSocketException)
        {
            // A revoked session, missed heartbeat, or dropped connection tears down the socket.
        }
        finally
        {
            pairing.Release(lease);
        }
    }

}

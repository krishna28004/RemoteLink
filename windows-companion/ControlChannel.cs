using System.Net.WebSockets;
using System.Text;
using RemoteLink.Companion.Input;

namespace RemoteLink.Companion;

internal static class ControlChannel
{
    private static readonly byte[] Ready = Encoding.UTF8.GetBytes("""{"v":1,"type":"ready"}""");
    private static readonly byte[] InputUnavailable =
        Encoding.UTF8.GetBytes("""{"v":1,"type":"error","code":"input-unavailable"}""");

    public static async Task Run(HttpContext context, Pairing pairing, CancellationTokenSource lease)
    {
        bool readySent = false;
        try
        {
            string? protocol = context.Request.Headers.SecWebSocketProtocol.ToString().Contains("remotelink.v1", StringComparison.Ordinal)
                ? "remotelink.v1" : null;
            using var socket = await context.WebSockets.AcceptWebSocketAsync(protocol);
            Console.WriteLine("Control handshake: WebSocket upgrade accepted.");
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(lease.Token, context.RequestAborted);
            deadline.CancelAfter(TimeSpan.FromSeconds(12));
            var buffer = new byte[4096];
            var input = new ControlInputSession(
                command => pairing.Apply(lease, () => WindowsInput.TrySend(command)),
                requestId => pairing.ApplySleep(lease, requestId, WindowsPower.TryScheduleSleep));
            await socket.SendAsync(Ready.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
            readySent = true;
            Console.WriteLine("Control handshake: Ready frame sent.");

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

                var message = buffer.AsMemory(0, used);
                bool isSleep = InputCommand.TryParse(message, out var parsed) && parsed.Kind == InputKind.Sleep;
                switch (input.Receive(message))
                {
                    case InputResult.Pong:
                        deadline.CancelAfter(TimeSpan.FromSeconds(12));
                        var diagnostics = input.Diagnostics;
                        var pong = System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new
                        {
                            v = 1,
                            type = "pong",
                            received = diagnostics.Events,
                            movesReceived = diagnostics.Moves,
                            serverApplyMs = Math.Round(diagnostics.ApplyMilliseconds, 3)
                        });
                        await socket.SendAsync(pong.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
                        break;
                    case InputResult.Invalid:
                        await socket.CloseOutputAsync(WebSocketCloseStatus.PolicyViolation, "invalid-input", deadline.Token);
                        return;
                    case InputResult.RateLimited:
                        await socket.CloseOutputAsync(WebSocketCloseStatus.PolicyViolation, "rate-limit", deadline.Token);
                        return;
                    case InputResult.Accepted when isSleep:
                        var accepted = System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new
                        {
                            v = 1, type = "power-result", requestId = parsed.RequestId, status = "accepted"
                        });
                        await socket.SendAsync(accepted.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
                        await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, "sleep-requested", deadline.Token);
                        return;
                    case InputResult.InputUnavailable when isSleep:
                        var rejected = System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new
                        {
                            v = 1, type = "power-result", requestId = parsed.RequestId, status = "rejected"
                        });
                        await socket.SendAsync(rejected.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
                        break;
                    case InputResult.InputUnavailable when !deadline.IsCancellationRequested:
                        await socket.SendAsync(InputUnavailable.AsMemory(), WebSocketMessageType.Text, true, deadline.Token);
                        break;
                }
            }
        }
        catch (Exception exception) when (exception is OperationCanceledException or WebSocketException or IOException or InvalidOperationException)
        {
            Console.WriteLine(readySent
                ? $"Control handshake: WebSocket closed after ready ({exception.GetType().Name})."
                : $"Control error: WebSocket ended before ready ({exception.GetType().Name}).");
        }
        finally
        {
            pairing.Release(lease);
        }
    }

}

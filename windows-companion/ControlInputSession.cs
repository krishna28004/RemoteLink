using System.Diagnostics;
using RemoteLink.Companion.Input;

namespace RemoteLink.Companion;

internal enum InputResult { Accepted, Pong, InputUnavailable, Invalid, RateLimited }

// The transport owns the approved lease and passes a callback that checks it before sending input.
// Calls from multiple ingress channels share the same rate limits.
internal sealed class ControlInputSession(Func<InputCommand, bool> apply)
{
    private readonly Lock gate = new();
    private readonly Stopwatch window = Stopwatch.StartNew();
    private int messages;
    private int discrete;
    private bool unavailableReported;

    public InputResult Receive(ReadOnlyMemory<byte> message, bool motionOnly = false)
    {
        lock (gate)
        {
            if (window.Elapsed >= TimeSpan.FromSeconds(1))
            {
                window.Restart();
                messages = discrete = 0;
            }
            if (++messages > 120) return InputResult.RateLimited;
            if (!motionOnly && message.Span.SequenceEqual("""{"v":1,"type":"ping"}"""u8))
                return InputResult.Pong;
            if (!InputCommand.TryParse(message, out var command)) return InputResult.Invalid;
            if (motionOnly && command.Kind != InputKind.Move) return InputResult.Invalid;
            if (command.Kind is not InputKind.Move and not InputKind.Scroll && ++discrete > 30)
                return InputResult.RateLimited;

            if (apply(command))
            {
                unavailableReported = false;
                return InputResult.Accepted;
            }
            if (unavailableReported) return InputResult.Accepted;
            unavailableReported = true;
            return InputResult.InputUnavailable;
        }
    }
}

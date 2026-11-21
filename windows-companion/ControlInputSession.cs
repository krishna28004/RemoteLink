using System.Diagnostics;
using RemoteLink.Companion.Input;

namespace RemoteLink.Companion;

internal enum InputResult { Accepted, Pong, Ignored, InputUnavailable, Invalid, RateLimited }

// The transport owns the approved lease and passes a callback that checks it before sending input.
// Calls from multiple ingress channels share the same rate limits.
internal sealed class ControlInputSession(
    Func<InputCommand, bool> apply,
    Func<string, bool>? applySleep = null)
{
    private readonly Lock gate = new();
    private readonly Stopwatch window = Stopwatch.StartNew();
    private const int MaxMessagesPerSecond = 240;
    private const int MaxDiscretePerSecond = 30;
    private int messages;
    private int discrete;
    private bool unavailableReported;
    private readonly Dictionary<string, InputResult> presentationResults = new(StringComparer.Ordinal);
    private readonly Queue<string> presentationHistory = new();
    private long acceptedEvents;
    private long acceptedMoves;
    private long lastMoveSequence = -1;
    private double lastApplyMilliseconds;

    public (long Events, long Moves, double ApplyMilliseconds) Diagnostics
    {
        get
        {
            lock (gate) return (acceptedEvents, acceptedMoves, lastApplyMilliseconds);
        }
    }

    public InputResult Receive(ReadOnlyMemory<byte> message, bool motionOnly = false)
    {
        lock (gate)
        {
            if (window.Elapsed >= TimeSpan.FromSeconds(1))
            {
                window.Restart();
                messages = discrete = 0;
            }
            if (++messages > MaxMessagesPerSecond)
                return motionOnly ? InputResult.Ignored : InputResult.RateLimited;
            if (!motionOnly && message.Span.SequenceEqual("""{"v":1,"type":"ping"}"""u8))
                return InputResult.Pong;
            if (!InputCommand.TryParse(message, out var command)) return InputResult.Invalid;
            if (motionOnly && command.Kind is not (InputKind.Move or InputKind.LaserPosition))
                return InputResult.Invalid;
            if (command.Kind == InputKind.Move && command.Sequence >= 0)
            {
                if (command.Sequence <= lastMoveSequence) return InputResult.Ignored;
                lastMoveSequence = command.Sequence;
            }
            if (command.Kind == InputKind.LaserPosition)
                return apply(command) ? InputResult.Accepted : InputResult.Ignored;
            if (command.Kind is not InputKind.Move and not InputKind.Scroll && ++discrete > MaxDiscretePerSecond)
                return InputResult.RateLimited;

            if (command.Kind == InputKind.Presentation)
            {
                if (presentationResults.TryGetValue(command.RequestId, out var previous)) return previous;
                var result = apply(command) ? InputResult.Accepted : InputResult.InputUnavailable;
                if (presentationHistory.Count >= 128)
                    presentationResults.Remove(presentationHistory.Dequeue());
                presentationHistory.Enqueue(command.RequestId);
                presentationResults.Add(command.RequestId, result);
                if (result == InputResult.Accepted) acceptedEvents++;
                return result;
            }

            var started = Stopwatch.GetTimestamp();
            var accepted = command.Kind == InputKind.Sleep
                ? applySleep?.Invoke(command.RequestId) ?? false
                : apply(command);
            lastApplyMilliseconds = Stopwatch.GetElapsedTime(started).TotalMilliseconds;
            if (accepted)
            {
                acceptedEvents++;
                if (command.Kind == InputKind.Move) acceptedMoves++;
                unavailableReported = false;
                return InputResult.Accepted;
            }
            if (command.Kind == InputKind.Sleep) return InputResult.InputUnavailable;
            if (unavailableReported) return InputResult.Accepted;
            unavailableReported = true;
            return InputResult.InputUnavailable;
        }
    }
}

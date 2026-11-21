using System.Text.Json;
using System.Text.RegularExpressions;

namespace RemoteLink.Companion.Input;

internal enum InputKind { Move, Click, Scroll, Text, Key, Sleep, Presentation, LaserPosition }

internal readonly record struct InputCommand(
    InputKind Kind, int X = 0, int Y = 0, string Value = "", string RequestId = "", long Sequence = -1)
{
    private static readonly HashSet<string> PresentationActions = new(StringComparer.Ordinal)
    {
        "next", "previous", "laser", "laser-on", "laser-off", "start", "end", "stop"
    };

    internal static bool IsPresentationAction(string action) => PresentationActions.Contains(action);

    private static readonly HashSet<string> Keys = new(StringComparer.Ordinal)
    {
        "Enter", "Backspace", "Escape", "Tab", "Delete",
        "ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown",
        "Home", "End", "PageUp", "PageDown",
        "F1", "F2", "F3", "F4", "F5", "F6",
        "F7", "F8", "F9", "F10", "F11", "F12"
    };

    public static bool TryParse(ReadOnlyMemory<byte> payload, out InputCommand command)
    {
        command = default;
        if (payload.Length is 0 or > 4096)
        {
            return false;
        }

        try
        {
            using var document = JsonDocument.Parse(payload, new JsonDocumentOptions { MaxDepth = 3 });
            var fields = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
            if (document.RootElement.ValueKind != JsonValueKind.Object)
            {
                return false;
            }
            foreach (var field in document.RootElement.EnumerateObject())
            {
                if (!fields.TryAdd(field.Name, field.Value))
                {
                    return false;
                }
            }
            if (!ReadNumber(fields, "v", 1, out int version) || version != 1)
            {
                return false;
            }
            switch (ReadString(fields, "type"))
            {
                case "move" when fields.Count is 4 or 5
                    && (fields.Count == 4 || fields.ContainsKey("seq"))
                    && ReadNumber(fields, "dx", 512, out int dx)
                    && ReadNumber(fields, "dy", 512, out int dy)
                    && ReadSequence(fields, out long sequence):
                    command = new(InputKind.Move, dx, dy, Sequence: sequence);
                    return true;
                case "scroll" when fields.Count == 4
                    && ReadNumber(fields, "x", 16, out int x)
                    && ReadNumber(fields, "y", 16, out int y):
                    command = new(InputKind.Scroll, x, y);
                    return true;
                case "click" when fields.Count == 3 && ReadString(fields, "button") is "left" or "right":
                    command = new(InputKind.Click, Value: ReadString(fields, "button"));
                    return true;
                case "text" when fields.Count == 3 && ReadString(fields, "text") is { Length: > 0 and <= 256 } text
                    && !text.Any(char.IsControl):
                    command = new(InputKind.Text, Value: text);
                    return true;
                case "key" when fields.Count == 3 && Keys.Contains(ReadString(fields, "key")):
                    command = new(InputKind.Key, Value: ReadString(fields, "key"));
                    return true;
                case "sleep" when fields.Count == 3 &&
                    Regex.IsMatch(ReadString(fields, "requestId"), "^[A-Fa-f0-9]{32}$"):
                    command = new(InputKind.Sleep, RequestId: ReadString(fields, "requestId").ToLowerInvariant());
                    return true;
                case "present" when fields.Count == 4 &&
                    IsPresentationAction(ReadString(fields, "action")) &&
                    Regex.IsMatch(ReadString(fields, "requestId"), "^[A-Fa-f0-9]{32}$"):
                    command = new(InputKind.Presentation, Value: ReadString(fields, "action"),
                        RequestId: ReadString(fields, "requestId").ToLowerInvariant());
                    return true;
                case "laser-position" when fields.Count == 4
                    && ReadNumber(fields, "x", 1000, out int laserX)
                    && ReadNumber(fields, "y", 1000, out int laserY)
                    && laserX >= 0 && laserY >= 0:
                    command = new(InputKind.LaserPosition, laserX, laserY);
                    return true;
                default:
                    return false;
            }
        }
        catch (JsonException)
        {
            return false;
        }
        catch (InvalidOperationException)
        {
            return false;
        }
    }

    private static string ReadString(Dictionary<string, JsonElement> fields, string name) =>
        fields.TryGetValue(name, out var field) && field.ValueKind == JsonValueKind.String
            ? field.GetString() ?? "" : "";

    private static bool ReadNumber(Dictionary<string, JsonElement> fields, string name, int limit, out int result)
    {
        result = 0;
        return fields.TryGetValue(name, out var field) && field.ValueKind == JsonValueKind.Number
            && field.TryGetInt32(out result) && result >= -limit && result <= limit;
    }

    private static bool ReadSequence(Dictionary<string, JsonElement> fields, out long sequence)
    {
        sequence = -1;
        if (!fields.TryGetValue("seq", out var field)) return true;
        return field.ValueKind == JsonValueKind.Number && field.TryGetInt64(out sequence) && sequence >= 0;
    }
}

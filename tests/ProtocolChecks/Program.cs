using System.Text;
using System.Runtime.InteropServices;
using RemoteLink.Companion.Input;

var valid = new (string Message, InputCommand Expected)[]
{
    ("""{"v":1,"type":"move","dx":512,"dy":-512}""", new(InputKind.Move, 512, -512)),
    ("""{"v":1,"type":"scroll","x":-16,"y":2}""", new(InputKind.Scroll, -16, 2)),
    ("""{"v":1,"type":"click","button":"left"}""", new(InputKind.Click, Value: "left")),
    ("""{"v":1,"type":"click","button":"right"}""", new(InputKind.Click, Value: "right")),
    ("""{"v":1,"type":"text","text":"नमस्ते 👋"}""", new(InputKind.Text, Value: "नमस्ते 👋")),
    ("""{"v":1,"type":"key","key":"F12"}""", new(InputKind.Key, Value: "F12")),
    ("""{"v":1,"type":"present","action":"next","requestId":"0123456789ABCDEF0123456789ABCDEF"}""",
        new(InputKind.Presentation, Value: "next", RequestId: "0123456789abcdef0123456789abcdef")),
    ("""{"v":1,"type":"present","action":"laser-on","requestId":"0123456789ABCDEF0123456789ABCDEF"}""",
        new(InputKind.Presentation, Value: "laser-on", RequestId: "0123456789abcdef0123456789abcdef")),
    ("""{"v":1,"type":"laser-position","x":0,"y":1000}""", new(InputKind.LaserPosition, 0, 1000))
};

foreach (var (message, expected) in valid)
{
    if (!InputCommand.TryParse(Encoding.UTF8.GetBytes(message), out var actual) || actual != expected)
    {
        throw new InvalidOperationException($"Rejected or misread {expected.Kind}.");
    }
}

string[] invalid =
[
    "", "{", "[]",
    """{"v":2,"type":"click","button":"left"}""",
    """{"v":1,"v":1,"type":"click","button":"left"}""",
    """{"v":1,"type":"move","dx":513,"dy":0}""",
    """{"v":1,"type":"move","dx":0.5,"dy":0}""",
    """{"v":1,"type":"move","dx":true,"dy":0}""",
    """{"v":1,"type":"click","button":"middle"}""",
    """{"v":1,"type":"click","button":"left","extra":true}""",
    """{"v":1,"type":"scroll","x":17,"y":0}""",
    """{"v":1,"type":"text","text":"\ud800"}""",
    """{"v":1,"type":"text","text":"\u001b"}""",
    """{"v":1,"type":"key","key":"Unmapped"}""",
    """{"v":1,"type":"present","action":"jump","requestId":"0123456789ABCDEF0123456789ABCDEF"}""",
    """{"v":1,"type":"present","action":"next"}""",
    """{"v":1,"type":"present","action":"next","requestId":"not-a-request"}""",
    """{"v":1,"type":"present","action":"next","requestId":"0123456789ABCDEF0123456789ABCDEF","extra":true}""",
    """{"v":1,"type":"laser-position","x":1001,"y":0}""",
    """{"v":1,"type":"laser-position","x":-1,"y":0}""",
    "{\"v\":1,\"type\":\"text\",\"text\":\"" + new string('a', 257) + "\"}",
    new string(' ', 4097)
];

foreach (var message in invalid)
{
    if (InputCommand.TryParse(Encoding.UTF8.GetBytes(message), out _))
    {
        throw new InvalidOperationException("Accepted an invalid input message.");
    }
}

Console.WriteLine($"PASS: {valid.Length + invalid.Length} input protocol cases.");

Require(Marshal.SizeOf<WindowsInput.NativeInput>() == (IntPtr.Size == 8 ? 40 : 28),
    "Win32 INPUT layout");
var rightClick = WindowsInput.CreateEvents(new(InputKind.Click, Value: "right"));
Require(rightClick.Length == 2 && rightClick[0].Data.Mouse.Flags == 0x0008
    && rightClick[1].Data.Mouse.Flags == 0x0010, "right-click press and release");
var wheel = WindowsInput.CreateEvents(new(InputKind.Scroll, -1, 2));
Require(wheel.Length == 2 && wheel[0].Data.Mouse.Flags == 0x1000 && wheel[0].Data.Mouse.Data == -120
    && wheel[1].Data.Mouse.Flags == 0x0800 && wheel[1].Data.Mouse.Data == 240, "signed wheels");
var unicode = WindowsInput.CreateEvents(new(InputKind.Text, Value: "👋"));
Require(unicode.Length == 4 && unicode[0].Data.Key.Scan == 0xd83d && unicode[2].Data.Key.Scan == 0xdc4b
    && unicode[1].Data.Key.Flags == 6, "Unicode UTF-16 pairs");
var arrow = WindowsInput.CreateEvents(new(InputKind.Key, Value: "ArrowLeft"));
Require(arrow[0].Data.Key.Code == 0x25 && arrow[0].Data.Key.Flags == 1
    && arrow[1].Data.Key.Flags == 3, "extended key press and release");
Console.WriteLine("PASS: 5 Windows input mapping checks.");

static void Require(bool condition, string check)
{
    if (!condition) throw new InvalidOperationException($"Failed: {check}.");
}

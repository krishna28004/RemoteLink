using System.Runtime.InteropServices;
using System.Text;

namespace RemoteLink.Companion.Input;

internal static class WindowsInput
{
    internal const uint Mouse = 0;
    internal const uint Keyboard = 1;
    private const uint KeyUp = 0x0002;
    private const uint Unicode = 0x0004;
    private const uint Extended = 0x0001;

    public static bool TrySend(InputCommand command)
    {
        if (!OperatingSystem.IsWindows() || !IsDefaultInputDesktop())
        {
            return false;
        }

        NativeInput[] events = CreateEvents(command);
        if (events.Length == 0)
        {
            return true;
        }
        uint sent = SendInput((uint)events.Length, events, Marshal.SizeOf<NativeInput>());

        // Clicks and keystrokes are generated in down/up pairs. If insertion
        // stops after a down event, try to send its matching release.
        if (command.Kind is InputKind.Click or InputKind.Key or InputKind.Text
            && sent < events.Length && sent % 2 != 0)
        {
            SendInput(1, [events[(int)sent]], Marshal.SizeOf<NativeInput>());
        }
        return sent == events.Length;
    }

    internal static NativeInput[] CreateEvents(InputCommand command) => command.Kind switch
    {
        InputKind.Move => [MouseEvent(0x0001, x: command.X, y: command.Y)],
        InputKind.Click when command.Value == "left" => [MouseEvent(0x0002), MouseEvent(0x0004)],
        InputKind.Click when command.Value == "right" => [MouseEvent(0x0008), MouseEvent(0x0010)],
        InputKind.Scroll => ScrollEvents(command.X, command.Y),
        InputKind.Text => TextEvents(command.Value),
        InputKind.Key => KeyEvents(command.Value),
        _ => throw new ArgumentOutOfRangeException(nameof(command))
    };

    private static NativeInput[] ScrollEvents(int x, int y)
    {
        var events = new List<NativeInput>(2);
        if (x != 0) events.Add(MouseEvent(0x1000, data: x * 120));
        if (y != 0) events.Add(MouseEvent(0x0800, data: y * 120));
        return events.ToArray();
    }

    private static NativeInput[] TextEvents(string text)
    {
        var events = new NativeInput[text.Length * 2];
        for (int index = 0; index < text.Length; index++)
        {
            ushort codeUnit = text[index];
            events[index * 2] = KeyEvent(0, codeUnit, Unicode);
            events[index * 2 + 1] = KeyEvent(0, codeUnit, Unicode | KeyUp);
        }
        return events;
    }

    private static NativeInput[] KeyEvents(string key)
    {
        (ushort Code, uint Flags) mapping = key switch
        {
            "Enter" => (0x0D, 0), "Backspace" => (0x08, 0), "Escape" => (0x1B, 0),
            "Tab" => (0x09, 0), "Delete" => (0x2E, Extended),
            "ArrowLeft" => (0x25, Extended), "ArrowUp" => (0x26, Extended),
            "ArrowRight" => (0x27, Extended), "ArrowDown" => (0x28, Extended),
            "Home" => (0x24, Extended), "End" => (0x23, Extended),
            "PageUp" => (0x21, Extended), "PageDown" => (0x22, Extended),
            _ when key.StartsWith('F') && int.TryParse(key.AsSpan(1), out int number)
                && number is >= 1 and <= 12 => ((ushort)(0x6F + number), 0),
            _ => throw new ArgumentOutOfRangeException(nameof(key))
        };
        return [KeyEvent(mapping.Code, 0, mapping.Flags), KeyEvent(mapping.Code, 0, mapping.Flags | KeyUp)];
    }

    private static NativeInput MouseEvent(uint flags, int x = 0, int y = 0, int data = 0) =>
        new() { Type = Mouse, Data = new() { Mouse = new() { X = x, Y = y, Data = data, Flags = flags } } };

    private static NativeInput KeyEvent(ushort code, ushort scan, uint flags) =>
        new() { Type = Keyboard, Data = new() { Key = new() { Code = code, Scan = scan, Flags = flags } } };

    [DllImport("user32.dll", ExactSpelling = true, SetLastError = true)]
    private static extern uint SendInput(uint count, [In] NativeInput[] events, int inputSize);

    internal static bool IsDefaultInputDesktop()
    {
        IntPtr desktop = OpenInputDesktop(0, false, 0x0001);
        if (desktop == IntPtr.Zero)
            return false;
        try
        {
            var name = new StringBuilder(64);
            return GetUserObjectInformation(desktop, 2, name, name.Capacity * sizeof(char), out _) &&
                string.Equals(name.ToString(), "Default", StringComparison.OrdinalIgnoreCase);
        }
        finally
        {
            CloseDesktop(desktop);
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseDesktop(IntPtr desktop);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr OpenInputDesktop(uint flags, [MarshalAs(UnmanagedType.Bool)] bool inherit, uint access);

    [DllImport("user32.dll", EntryPoint = "GetUserObjectInformationW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetUserObjectInformation(
        IntPtr handle, int index, [Out] StringBuilder info, int length, out int required);

    [StructLayout(LayoutKind.Sequential)]
    internal struct NativeInput
    {
        public uint Type;
        public InputData Data;
    }

    [StructLayout(LayoutKind.Explicit)]
    internal struct InputData
    {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyInput Key;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MouseInput
    {
        public int X;
        public int Y;
        public int Data;
        public uint Flags;
        public uint Time;
        public UIntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct KeyInput
    {
        public ushort Code;
        public ushort Scan;
        public uint Flags;
        public uint Time;
        public UIntPtr ExtraInfo;
    }
}

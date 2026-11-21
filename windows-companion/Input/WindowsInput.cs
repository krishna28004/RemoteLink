using System.Diagnostics;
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
        if (command.Kind == InputKind.Presentation)
        {
            // Prefer the foreground PowerPoint window. This also works when
            // Office has not registered its automation object in the ROT yet.
            if (TryPresentationKeys(command.Value, out var shortcut))
            {
                return TrySend(new(InputKind.Key, Value: shortcut));
            }
            string action = command.Value == "end" ? "stop" : command.Value;
            return PresentationController.TryRun(action);
        }
        if (command.Kind == InputKind.LaserPosition) return false;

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

    private static bool TryPresentationKeys(string action, out string key)
    {
        key = action switch { "next" => "PageDown", "previous" => "PageUp", "start" => "F5", "end" or "stop" => "Escape", _ => "" };
        if (key.Length == 0) return false;
        IntPtr foreground = GetForegroundWindow();
        if (action != "start") return IsPresentationSlideShowWindow(foreground);
        GetWindowThreadProcessId(foreground, out uint id);
        try
        {
            using var process = Process.GetProcessById((int)id);
            var className = new StringBuilder(64);
            GetClassName(foreground, className, className.Capacity);
            return process.ProcessName.Equals("POWERPNT", StringComparison.OrdinalIgnoreCase) &&
                className.ToString().Equals("PPTFrameClass", StringComparison.OrdinalIgnoreCase);
        }
        catch (ArgumentException) { return false; }
        catch (InvalidOperationException) { return false; }
    }

    internal static bool IsPresentationSlideShowWindow(IntPtr window)
    {
        if (window == IntPtr.Zero || !IsWindow(window)) return false;
        var className = new StringBuilder(64);
        if (GetClassName(window, className, className.Capacity) == 0) return false;
        if (!string.Equals(className.ToString(), "screenClass", StringComparison.OrdinalIgnoreCase)) return false;
        GetWindowThreadProcessId(window, out uint processId);
        try
        {
            using var process = Process.GetProcessById((int)processId);
            return string.Equals(process.ProcessName, "POWERPNT", StringComparison.OrdinalIgnoreCase);
        }
        catch (ArgumentException) { return false; }
        catch (InvalidOperationException) { return false; }
    }

    internal static bool TrySetPresentationLaser(bool enabled, IntPtr preferredWindow, out IntPtr window)
    {
        window = IntPtr.Zero;
        if (!OperatingSystem.IsWindows() || !IsDefaultInputDesktop()) return false;
        window = FindPresentationWindow(preferredWindow);
        if (!OperatingSystem.IsWindows() || window == IntPtr.Zero || !IsDefaultInputDesktop())
            return false;
        if (GetForegroundWindow() == window)
        {
            ushort letter = enabled ? (ushort)'L' : (ushort)'A';
            NativeInput[] chord = [KeyEvent(0x11, 0, 0), KeyEvent(letter, 0, 0),
                KeyEvent(letter, 0, KeyUp), KeyEvent(0x11, 0, KeyUp)];
            uint sent = SendInput((uint)chord.Length, chord, Marshal.SizeOf<NativeInput>());
            if (sent != chord.Length)
                SendInput(2, [KeyEvent(letter, 0, KeyUp), KeyEvent(0x11, 0, KeyUp)], Marshal.SizeOf<NativeInput>());
            return sent == chord.Length;
        }
        return PresentationController.TryRun(enabled ? "laser-on" : "laser-off");
    }

    internal static bool TryPositionPresentationLaser(IntPtr window, int x, int y)
    {
        if (!OperatingSystem.IsWindows() || !IsDefaultInputDesktop()) return false;
        if (window == IntPtr.Zero || !IsPresentationSlideShowWindow(window)) return false;
        IntPtr foreground = GetForegroundWindow();
        if (foreground != window && GetAncestor(foreground, 2) != window) return false;
        if (!GetClientRect(window, out var rect)) return false;
        int width = rect.Right - rect.Left;
        int height = rect.Bottom - rect.Top;
        if (width <= 0 || height <= 0) return false;
        var point = new Point32
        {
            X = rect.Left + (int)((long)width * Math.Clamp(x, 0, 1000) / 1000),
            Y = rect.Top + (int)((long)height * Math.Clamp(y, 0, 1000) / 1000)
        };
        return ClientToScreen(window, ref point) && SetCursorPos(point.X, point.Y);
    }

    private static IntPtr FindPresentationWindow(IntPtr preferred)
    {
        if (IsPresentationSlideShowWindow(preferred)) return preferred;
        IntPtr found = IntPtr.Zero;
        EnumWindows((window, _) =>
        {
            if (!IsPresentationSlideShowWindow(window)) return true;
            found = window;
            return false;
        }, IntPtr.Zero);
        return found;
    }

    internal static NativeInput[] CreateEvents(InputCommand command) => command.Kind switch
    {
        InputKind.Move => [MouseEvent(0x0001, x: command.X, y: command.Y)],
        InputKind.Click when command.Value == "left" => [MouseEvent(0x0002), MouseEvent(0x0004)],
        InputKind.Click when command.Value == "right" => [MouseEvent(0x0008), MouseEvent(0x0010)],
        InputKind.Scroll => ScrollEvents(command.X, command.Y),
        InputKind.Text => TextEvents(command.Value),
        InputKind.Key => KeyEvents(command.Value),
        InputKind.Presentation or InputKind.LaserPosition =>
            throw new InvalidOperationException("Presentation commands are not keyboard events."),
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

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindow(IntPtr window);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr window, StringBuilder name, int length);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr parameter);

    private delegate bool EnumWindowsProc(IntPtr window, IntPtr parameter);

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr window, uint flags);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetClientRect(IntPtr window, out Rect32 rectangle);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool ClientToScreen(IntPtr window, ref Point32 point);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetCursorPos(int x, int y);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PostMessage(IntPtr window, uint message, nint wParam, nint lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect32
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Point32
    {
        public int X;
        public int Y;
    }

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

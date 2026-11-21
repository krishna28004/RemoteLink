namespace RemoteLink.Companion.Input;

// One instance belongs to one approved control lease.
internal sealed class PresentationInput : IDisposable
{
    private IntPtr laserWindow;

    public bool LaserEnabled { get; private set; }

    public bool TrySend(InputCommand command)
    {
        if (command.Kind == InputKind.LaserPosition)
            return LaserEnabled &&
                WindowsInput.TryPositionPresentationLaser(laserWindow, command.X, command.Y);

        if (command.Kind == InputKind.Presentation)
        {
            switch (command.Value)
            {
                case "laser-on":
                    if (LaserEnabled) return true;
                    if (!WindowsInput.TrySetPresentationLaser(true, laserWindow, out var window))
                        return false;
                    laserWindow = window;
                    LaserEnabled = true;
                    Note("laser-on");
                    return true;
                case "laser-off":
                    return ClearLaser();
                case "end":
                    if (!WindowsInput.TrySend(command)) return false;
                    laserWindow = IntPtr.Zero;
                    LaserEnabled = false;
                    Note("end");
                    return true;
                default:
                    if (!WindowsInput.TrySend(command)) return false;
                    if (command.Value == "start") LaserEnabled = false;
                    Note(command.Value);
                    return true;
            }
        }

        return WindowsInput.TrySend(command);
    }

    private bool ClearLaser()
    {
        if (laserWindow == IntPtr.Zero)
        {
            LaserEnabled = false;
            return true;
        }
        if (WindowsInput.IsPresentationSlideShowWindow(laserWindow) &&
            !WindowsInput.TrySetPresentationLaser(false, laserWindow, out _))
            return false;
        laserWindow = IntPtr.Zero;
        LaserEnabled = false;
        Note("laser-off");
        return true;
    }

    private static void Note(string action)
    {
        if (OperatingSystem.IsWindows()) PresentationController.NoteNativeAction(action, true);
    }

    public void Dispose() => ClearLaser();
}

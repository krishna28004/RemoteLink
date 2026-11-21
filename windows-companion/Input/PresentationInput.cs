namespace RemoteLink.Companion.Input;

// One instance belongs to one approved control lease.
internal sealed class PresentationInput : IDisposable
{
    private IntPtr laserWindow;

    public bool TrySend(InputCommand command)
    {
        if (command.Kind == InputKind.LaserPosition)
            return WindowsInput.TryPositionPresentationLaser(laserWindow, command.X, command.Y);

        if (command.Kind == InputKind.Presentation)
        {
            switch (command.Value)
            {
                case "laser-on":
                    if (!WindowsInput.TrySetPresentationLaser(true, laserWindow, out var window))
                        return false;
                    laserWindow = window;
                    return true;
                case "laser-off":
                    return ClearLaser();
                case "end":
                    if (!WindowsInput.TrySend(command)) return false;
                    laserWindow = IntPtr.Zero;
                    return true;
            }
        }

        return WindowsInput.TrySend(command);
    }

    private bool ClearLaser()
    {
        if (laserWindow == IntPtr.Zero) return true;
        if (WindowsInput.IsPresentationSlideShowWindow(laserWindow) &&
            !WindowsInput.TrySetPresentationLaser(false, laserWindow, out _))
            return false;
        laserWindow = IntPtr.Zero;
        return true;
    }

    public void Dispose() => ClearLaser();
}

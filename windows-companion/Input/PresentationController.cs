using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;

namespace RemoteLink.Companion.Input;

internal readonly record struct PresentationStatus(
    bool Running,
    bool Laser,
    int Slide,
    string? Error);

// Optional local PowerPoint automation for presentation mode. The COM object
// is late-bound so the application does not require an Office interop
// reference, and every call runs on a short-lived STA thread because Office
// automation is not apartment-neutral.
[SupportedOSPlatform("windows")]
internal static class PresentationController
{
    private static readonly Lock gate = new();
    private static PresentationStatus last = new(false, false, 0, null);

    public static bool IsAction(string action) => InputCommand.IsPresentationAction(action);

    public static PresentationStatus LastStatus
    {
        get { lock (gate) return last; }
    }

    public static bool TryRun(string action)
    {
        var status = Run(action);
        lock (gate) last = status;
        return status.Error is null;
    }

    // Native shortcut injection does not go through COM, so it must publish the
    // state it changed; otherwise the phone receives a successful action with a
    // stale laser/slide acknowledgement.
    public static void NoteNativeAction(string action, bool success)
    {
        if (!success) return;
        lock (gate)
        {
            last = action switch
            {
                "start" => last with { Running = true, Slide = 1, Laser = false, Error = null },
                "end" or "stop" => new PresentationStatus(false, false, 0, null),
                "laser-on" => last with { Laser = true, Error = null },
                "laser-off" => last with { Laser = false, Error = null },
                _ => last
            };
        }
    }

    public static PresentationStatus GetStatus()
    {
        var status = Run("status");
        lock (gate) last = status;
        return status;
    }

    private static PresentationStatus Run(string action)
    {
        if (!OperatingSystem.IsWindows())
            return new(false, false, 0, "Presentation mode requires Windows.");
        if (!InputCommand.IsPresentationAction(action))
            return new(false, false, 0, "Unknown presentation action.");
        PresentationStatus result = new(false, false, 0, "PowerPoint did not respond.");
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try { result = Execute(action); }
            catch (Exception error) { failure = error; }
        })
        {
            IsBackground = true,
            Name = "RemoteLink presentation"
        };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        if (!thread.Join(TimeSpan.FromSeconds(4)))
            return new(false, false, 0, "PowerPoint did not respond within four seconds.");
        if (failure is COMException com)
            return new(false, false, 0, ComMessage(com));
        if (failure is TargetInvocationException { InnerException: COMException inner })
            return new(false, false, 0, ComMessage(inner));
        if (failure is not null)
            return new(false, false, 0, failure.GetType().Name);
        return result;
    }

    private static PresentationStatus Execute(string action)
    {
        object? application = null;
        object? presentation = null;
        object? window = null;
        object? view = null;
        try
        {
            application = ActiveObject("PowerPoint.Application");
            dynamic app = application;
            try { presentation = app.ActivePresentation; }
            catch (COMException) { return new(false, false, 0, "Open a PowerPoint presentation first."); }
            if (presentation is null) return new(false, false, 0, "Open a PowerPoint presentation first.");
            dynamic deck = presentation;

            if (action == "start")
            {
                try { deck.SlideShowSettings.Run(); }
                catch (COMException error) { return new(false, false, 0, ComMessage(error)); }
            }

            try { window = deck.SlideShowWindow; }
            catch (COMException) { return new(false, false, 0, "No PowerPoint slide show is running."); }
            if (window is null) return new(false, false, 0, "No PowerPoint slide show is running.");
            dynamic show = window;
            view = show.View;
            dynamic screen = view;

            switch (action)
            {
                case "next": screen.Next(); break;
                case "previous": screen.Previous(); break;
                case "laser": screen.LaserPointerEnabled = !(bool)screen.LaserPointerEnabled; break;
                case "laser-on": screen.LaserPointerEnabled = true; break;
                case "laser-off": screen.LaserPointerEnabled = false; break;
                case "stop":
                case "end":
                    screen.Exit();
                    return new(false, false, 0, null);
                case "status":
                case "start":
                    break;
            }

            bool laser = Convert.ToBoolean(screen.LaserPointerEnabled);
            int slide = Convert.ToInt32(screen.CurrentShowPosition);
            return new(true, laser, slide, null);
        }
        catch (COMException error)
        {
            return new(false, false, 0, ComMessage(error));
        }
        finally
        {
            Release(view);
            Release(window);
            Release(presentation);
            Release(application);
        }
    }

    private static object ActiveObject(string progId)
    {
        Type? type = Type.GetTypeFromProgID(progId);
        if (type is null) throw new COMException("PowerPoint is not installed.");
        Guid clsid = type.GUID;
        GetActiveObject(ref clsid, IntPtr.Zero, out object value);
        return value;
    }

    private static string ComMessage(COMException error) => error.ErrorCode switch
    {
        unchecked((int)0x800401E3) => "PowerPoint is not running.",
        unchecked((int)0x80080005) => "Open Microsoft PowerPoint on the PC and open a presentation, then try again.",
        unchecked((int)0x800A1A23) => "Start the PowerPoint slide show first.",
        _ => "PowerPoint could not perform that action."
    };

    private static void Release(object? value)
    {
        if (value is not null && Marshal.IsComObject(value))
        {
            try { Marshal.ReleaseComObject(value); } catch { }
        }
    }

    [DllImport("oleaut32.dll", PreserveSig = false)]
    private static extern void GetActiveObject(ref Guid rclsid, IntPtr reserved,
        [MarshalAs(UnmanagedType.Interface)] out object value);
}

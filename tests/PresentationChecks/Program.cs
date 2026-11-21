using System.Runtime.InteropServices;
using RemoteLink.Companion.Input;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        object? application = null;
        object? presentation = null;
        try
        {
            Type? type = Type.GetTypeFromProgID("PowerPoint.Application")
                ?? throw new InvalidOperationException("PowerPoint is not installed.");
            application = Activator.CreateInstance(type)
                ?? throw new InvalidOperationException("Could not start PowerPoint.");
            dynamic app = application;
            app.Visible = -1;
            try { app.DisplayAlerts = 0; } catch { }
            presentation = app.Presentations.Add();
            dynamic deck = presentation;
            for (int index = 1; index <= 3; index++) deck.Slides.Add(index, 12);
            bool started = PresentationController.TryRun("start");
            Require(started, $"Start show accepted: {PresentationController.LastStatus.Error}");
            Thread.Sleep(1500);
            Require(PresentationController.LastStatus.Running, "Start show is running");

            Require(PresentationController.TryRun("next"), "Next slide accepted");
            var next = PresentationController.LastStatus;
            Require(next.Running && next.Slide == 2, $"Next reached slide 2 (was {next.Slide}, {next.Error})");

            Require(PresentationController.TryRun("previous"), "Previous slide accepted");
            var previous = PresentationController.LastStatus;
            Require(previous.Running && previous.Slide == 1, $"Previous reached slide 1 (was {previous.Slide})");

            Require(PresentationController.TryRun("laser"), "Laser toggle on accepted");
            Require(PresentationController.LastStatus.Laser, "Laser is on");
            Require(PresentationController.TryRun("laser"), "Laser toggle off accepted");
            Require(!PresentationController.LastStatus.Laser, "Laser is off");

            Require(WindowsInput.TrySend(new(InputKind.Presentation, Value: "next")),
                "Presentation command accepted by WindowsInput");
            Require(PresentationController.LastStatus.Slide == 2,
                $"WindowsInput next reached slide 2 (was {PresentationController.LastStatus.Slide})");
            Require(WindowsInput.TrySend(new(InputKind.Presentation, Value: "previous")),
                "Presentation previous accepted by WindowsInput");
            Require(PresentationController.LastStatus.Slide == 1,
                $"WindowsInput previous reached slide 1 (was {PresentationController.LastStatus.Slide})");
            Require(WindowsInput.TrySend(new(InputKind.Presentation, Value: "laser")),
                "Presentation laser accepted by WindowsInput");
            Require(PresentationController.LastStatus.Laser, "WindowsInput laser is on");
            Require(WindowsInput.TrySetPresentationLaser(true, IntPtr.Zero, out var laserWindow),
                "Laser window found");
            Require(laserWindow != IntPtr.Zero, "Laser window handle is not zero");
            deck.SlideShowWindow.Activate();
            uint foregroundThread = GetWindowThreadProcessId(GetForegroundWindow(), out _);
            uint targetThread = GetWindowThreadProcessId(laserWindow, out _);
            AttachThreadInput(foregroundThread, targetThread, true);
            SetForegroundWindow(laserWindow);
            AttachThreadInput(foregroundThread, targetThread, false);
            Thread.Sleep(500);
            Require(WindowsInput.TryPositionPresentationLaser(laserWindow, 500, 500),
                "Laser position accepted at slide center");
            Require(WindowsInput.TrySetPresentationLaser(false, laserWindow, out _),
                "Laser pointer turned off");

            using (var presenter = new PresentationInput())
            {
                Require(presenter.TrySend(new(InputKind.Presentation, Value: "laser-on",
                    RequestId: "0123456789ABCDEF0123456789ABCDEF")), "PresentationInput laser on");
                Require(presenter.TrySend(new(InputKind.LaserPosition, 500, 500)),
                    "PresentationInput aims at slide center");
                Require(presenter.TrySend(new(InputKind.Presentation, Value: "laser-off",
                    RequestId: "FEDCBA9876543210FEDCBA9876543210")), "PresentationInput laser off");
            }

            Require(PresentationController.TryRun("stop"), "End show accepted");
            Require(!PresentationController.LastStatus.Running, "Show is no longer running");
            deck.Saved = true;
            Console.WriteLine("PASS: PowerPoint next, previous, laser toggle and end show.");
        }
        finally
        {
            if (presentation is not null)
            {
                try
                {
                    dynamic deck = presentation;
                    deck.Saved = true;
                    try { deck.SlideShowWindow.View.Exit(); } catch { }
                }
                catch { }
            }
            if (application is not null)
            {
                try { ((dynamic)application).Quit(); } catch { }
            }
            Release(presentation);
            Release(application);
            GC.Collect();
            GC.WaitForPendingFinalizers();
        }
    }

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException("FAILED: " + message);
    }

    private static void Release(object? value)
    {
        if (value is not null && Marshal.IsComObject(value))
        {
            try { Marshal.ReleaseComObject(value); } catch { }
        }
    }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetForegroundWindow(IntPtr window);

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr window, uint flags);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AttachThreadInput(uint attach, uint attachTo, [MarshalAs(UnmanagedType.Bool)] bool value);
}

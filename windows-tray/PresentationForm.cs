using RemoteLink.Companion.Input;

namespace RemoteLink.Tray;

// Small always-on-top clicker for a PowerPoint slide show. It is intentionally
// separate from the remote-session window so it can sit beside the projector
// output while the PC owner presents.
internal sealed class PresentationForm : Form
{
    private readonly Label status = new()
    {
        Dock = DockStyle.Fill,
        TextAlign = ContentAlignment.MiddleLeft,
        Padding = new Padding(10, 0, 8, 0),
        Text = "Open a PowerPoint slide show, then use these controls."
    };
    private readonly Button previous = new() { Text = "◀ Previous", Dock = DockStyle.Fill, Font = new Font("Segoe UI", 12, FontStyle.Bold) };
    private readonly Button next = new() { Text = "Next ▶", Dock = DockStyle.Fill, Font = new Font("Segoe UI", 12, FontStyle.Bold) };
    private readonly Button laser = new() { Text = "Laser: Off", Dock = DockStyle.Fill, Font = new Font("Segoe UI", 11, FontStyle.Bold) };
    private readonly Button start = new() { Text = "Start show", Dock = DockStyle.Fill };
    private readonly Button stop = new() { Text = "End show", Dock = DockStyle.Fill };
    private readonly System.Windows.Forms.Timer poll = new() { Interval = 2000 };
    private int busy;
    private int polling;

    public PresentationForm()
    {
        Text = "RemoteLink presentation";
        FormBorderStyle = FormBorderStyle.FixedToolWindow;
        StartPosition = FormStartPosition.Manual;
        TopMost = true;
        ShowInTaskbar = false;
        Width = 430;
        Height = 205;
        MinimumSize = new Size(360, 190);
        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 3,
            RowCount = 4,
            Padding = new Padding(8),
        };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 30));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 40));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 30));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 48));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 32));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 32));
        layout.Controls.Add(status, 0, 0);
        layout.SetColumnSpan(status, 3);
        layout.Controls.Add(previous, 0, 1);
        layout.Controls.Add(next, 2, 1);
        layout.Controls.Add(laser, 0, 2);
        layout.SetColumnSpan(laser, 3);
        layout.Controls.Add(start, 0, 3);
        layout.Controls.Add(stop, 2, 3);
        Controls.Add(layout);
        previous.Click += (_, _) => Run("previous");
        next.Click += (_, _) => Run("next");
        laser.Click += (_, _) => Run("laser");
        start.Click += (_, _) => Run("start");
        stop.Click += (_, _) => Run("stop");
        poll.Tick += (_, _) => Poll();
        Shown += (_, _) =>
        {
            var area = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1024, 768);
            Location = new Point(area.Right - Width - 24, area.Bottom - Height - 24);
            poll.Start();
            Poll();
        };
        FormClosed += (_, _) => poll.Dispose();
    }

    public void RefreshStatus() => Poll();

    private async void Run(string action)
    {
        if (Interlocked.Exchange(ref busy, 1) != 0) return;
        try
        {
            bool ok = await Task.Run(() => PresentationController.TryRun(action));
            UpdateStatus(PresentationController.LastStatus, ok);
        }
        finally
        {
            Interlocked.Exchange(ref busy, 0);
        }
    }

    private void Poll()
    {
        if (Interlocked.Exchange(ref polling, 1) != 0) return;
        _ = Task.Run(() =>
        {
            var current = PresentationController.GetStatus();
            try
            {
                if (IsHandleCreated && !IsDisposed)
                    BeginInvoke(() => UpdateStatus(current, current.Error is null));
            }
            catch (InvalidOperationException) { }
            finally { Interlocked.Exchange(ref polling, 0); }
        });
    }

    private void UpdateStatus(PresentationStatus current, bool ok)
    {
        bool on = current.Laser;
        laser.Text = on ? "Laser: On" : "Laser: Off";
        laser.BackColor = on ? Color.FromArgb(255, 220, 120) : SystemColors.Control;
        if (!ok || current.Error is not null)
        {
            status.Text = current.Error ?? "PowerPoint did not accept that action.";
            return;
        }
        status.Text = current.Running
            ? $"PowerPoint · slide {current.Slide} · laser {(on ? "on" : "off")}"
            : "PowerPoint is not showing a slide show. Use Start show or begin it in PowerPoint.";
    }
}

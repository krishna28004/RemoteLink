using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;
using QRCoder;
using RemoteLink.Companion;
using RemoteLink.Companion.Input;

namespace RemoteLink.Tray;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        // Developer/test entry point: run the presentation clicker without the
        // tray so two copies can be tested side by side.
        if (args is ["--presentation"])
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new PresentationForm());
            return;
        }
        using var mutex = new Mutex(true, "Local\\RemoteLink.Tray", out bool first);
        if (!first)
        {
            string running = Process.GetProcessesByName("RemoteLink.Tray")
                .Where(process => process.Id != Environment.ProcessId)
                .Select(process =>
                {
                    try { return process.MainModule?.FileName; }
                    catch { return null; }
                    finally { process.Dispose(); }
                }).FirstOrDefault(path => path is not null) ?? "another RemoteLink package";
            MessageBox.Show("RemoteLink is already running from:\n" + running +
                "\n\nRight-click its tray icon and choose Exit, then open this package again.",
                "RemoteLink is already running", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        if (args is ["--remote-pilot"])
        {
            Application.Run(new RemotePilotForm());
            return;
        }
        if (!args.Contains("--lan", StringComparer.Ordinal)) ActiveTunnel.Restore();
        Application.Run(new TrayContext(args.Contains("--pair", StringComparer.Ordinal)));
    }
}

internal sealed class TrayContext : ApplicationContext
{
    private readonly NotifyIcon icon;
    private readonly Icon trayIcon;
    private readonly ToolStripMenuItem status;
    private readonly ToolStripMenuItem remoteStatus;
    private readonly System.Windows.Forms.Timer monitor;
    private readonly ConcurrentQueue<(int Generation, string Text)> lines = new();
    private int hostGeneration;
    private readonly ConcurrentQueue<string> remoteUpdates = new();
    private readonly ConcurrentQueue<RemoteConnectRequest> remoteRequests = new();
    private RemoteInbox? remoteInbox;
    private readonly List<(string Id, string Label)> approvedDevices = [];
    private RemotePilotForm? remoteForm;
    private PresentationForm? presentationForm;
    private Form? pairingDialog;
    private Process? host;
    private string? url;
    private string? activeAddress;
    private bool exiting;
    private int restartAttempts;
    private DateTimeOffset hostStartedAt;
    private DateTimeOffset? nextRestartAt;
    private bool lanPreviewApproved;
    private bool forceLanPreview;
    private bool startingHost;
    private bool pairingPaused;
    private DateTimeOffset? pairingReplyDue;
    private bool pairingRequested;
    private DateTimeOffset? pairingStartupDue;
    private DateTimeOffset nextReadinessQuery;
    private string? startupProblem;
    private string? controlProblem;
    private string? lastControlEvent;
    private string? lastControlHandshake;
    private string? lastWebSocketFailure;
    private readonly bool tailscaleMode =
        !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("RemoteLink__TailscaleHost"));
    private readonly bool cloudflareQuickTunnelMode =
        !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("RemoteLink__CloudflareHost"));

    public TrayContext(bool pairOnStartup = false)
    {
        status = new ToolStripMenuItem("Starting") { Enabled = false };
        remoteStatus = new ToolStripMenuItem("Remote access: not configured") { Enabled = false };
        try { EnsureStartupDefault(); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        { _ = error; /* Keep startup opt-in available if Windows policy blocks the default. */ }
        var menu = new ContextMenuStrip();
        menu.Items.Add(status);
        menu.Items.Add(remoteStatus);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Open RemoteLink", null, (_, _) => Open());
        menu.Items.Add("Remote Access (preview)", null, (_, _) => OpenRemoteAccess());
        var presentation = new ToolStripMenuItem("Presentation mode");
        presentation.DropDownItems.Add("Open presentation controls", null, (_, _) => ShowPresentation());
        presentation.DropDownItems.Add(new ToolStripSeparator());
        presentation.DropDownItems.Add("Previous slide", null, (_, _) => RunPresentation("previous"));
        presentation.DropDownItems.Add("Next slide", null, (_, _) => RunPresentation("next"));
        presentation.DropDownItems.Add("Toggle laser pointer", null, (_, _) => RunPresentation("laser"));
        presentation.DropDownItems.Add("Start slide show", null, (_, _) => RunPresentation("start"));
        presentation.DropDownItems.Add("End slide show", null, (_, _) => RunPresentation("stop"));
        menu.Items.Add(presentation);
        menu.Items.Add("Remote Service Address", null, (_, _) => ConfigureRemoteService());
        menu.Items.Add("Pair Device", null, (_, _) => PairDevice());
        menu.Items.Add("Connection Details", null, (_, _) => ShowConnectionDetails());
        menu.Items.Add("Retry Connection", null, (_, _) => { restartAttempts = 0; nextRestartAt = null; StartHost(); });
        if (!tailscaleMode && !cloudflareQuickTunnelMode)
            menu.Items.Add("Start LAN Preview", null, (_, _) => StartLanPreview());
        menu.Items.Add("Approved Devices", null, (_, _) => { approvedDevices.Clear(); Send("devices"); });
        menu.Items.Add("Remote Approved Devices", null, (_, _) => ShowRemoteDevices());
        menu.Items.Add("Disconnect", null, (_, _) => Send("pause"));
        menu.Items.Add("Resume", null, (_, _) => Send("resume"));
        var startup = new ToolStripMenuItem("Start at sign-in") { CheckOnClick = true, Checked = StartupEnabled() };
        startup.Click += (_, _) =>
        {
            try { SetStartup(startup.Checked); }
            catch (Exception error) { startup.Checked = !startup.Checked; MessageBox.Show(error.Message, "RemoteLink startup"); }
        };
        menu.Items.Add(startup);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Exit", null, (_, _) => ExitThread());
        trayIcon = CreateIcon();
        icon = new NotifyIcon { Icon = trayIcon, Text = "RemoteLink", ContextMenuStrip = menu, Visible = true };
        icon.DoubleClick += (_, _) => Open();
        monitor = new System.Windows.Forms.Timer { Interval = 500 };
        monitor.Tick += (_, _) =>
        {
            Drain();
            if (pairingRequested && pairingStartupDue is { } startupDue)
            {
                if (DateTimeOffset.UtcNow >= startupDue)
                {
                    pairingRequested = false;
                    pairingStartupDue = null;
                    pairingDialog?.Close();
                    ShowNotice(startupProblem ?? "Secure pairing could not start within 30 seconds. Open Connection Details to check the companion error.");
                }
                else if (host is { HasExited: false } && DateTimeOffset.UtcNow >= nextReadinessQuery)
                {
                    nextReadinessQuery = DateTimeOffset.UtcNow.AddSeconds(2);
                    Send("status");
                }
            }
            while (remoteUpdates.TryDequeue(out var update)) remoteStatus.Text = update;
            while (remoteRequests.TryDequeue(out var request))
            {
                remoteForm?.Close();
                remoteForm = new RemotePilotForm(request.Id, request.PhoneId,
                    id => Send("revoke-device " + id));
                remoteForm.ScreenSharingChanged += UpdateScreenSharing;
                remoteForm.FormClosed += (_, _) => remoteForm = null;
                remoteForm.Show();
            }
            if (pairingReplyDue is { } pairingDue && DateTimeOffset.UtcNow >= pairingDue)
            {
                pairingReplyDue = null;
                pairingDialog?.Close();
                ShowNotice("The companion did not return a pairing link. Choose Retry Connection or restart RemoteLink.");
            }
            if (nextRestartAt is { } due && DateTimeOffset.UtcNow >= due)
            { nextRestartAt = null; StartHost(); }
        };
        monitor.Start();
        string? remoteAddress = RemoteSettings.Origin();
        if (!string.IsNullOrWhiteSpace(remoteAddress))
        {
            try { remoteInbox = new RemoteInbox(remoteAddress, remoteUpdates.Enqueue, remoteRequests.Enqueue); }
            catch (ArgumentException error) { remoteStatus.Text = error.Message; }
        }
        NetworkChange.NetworkAddressChanged += NetworkAddressChanged;
        SystemEvents.PowerModeChanged += PowerModeChanged;
        StartHost();
        if (pairOnStartup) PairDevice();
    }

    private void StartHost()
    {
        if (startingHost || host is { HasExited: false }) return;
        startingHost = true;
        try { StartHostCore(); }
        finally { startingHost = false; }
    }

    private void StartHostCore()
    {
        int generation = ++hostGeneration;
        host?.Dispose();
        host = null;
        url = null;
        pairingReplyDue = null;
        startupProblem = null;
        controlProblem = null;
        lastControlEvent = null;
        lastControlHandshake = null;
        lastWebSocketFailure = null;
        pairingPaused = false;
        string packaged = Path.Combine(AppContext.BaseDirectory, "companion", "RemoteLink.Companion.dll");
        string developer = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..",
            "windows-companion", "bin", "Debug", "net10.0", "RemoteLink.Companion.dll"));
        string assembly = File.Exists(packaged) ? packaged : developer;
        if (!File.Exists(assembly)) { FailStartup("Companion files missing", "Rebuild the RemoteLink tray package."); return; }
        string address = tailscaleMode || cloudflareQuickTunnelMode ? "127.0.0.1" : PrivateAddress() ?? "127.0.0.1";
        bool managedLanTls = !forceLanPreview && address != "127.0.0.1";
        if (!managedLanTls && address != "127.0.0.1" && !lanPreviewApproved)
        {
            var choice = MessageBox.Show("The LAN preview uses unencrypted HTTP. Use only on trusted private Wi-Fi. Enable it for this run?",
                "RemoteLink LAN preview", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2,
                MessageBoxOptions.DefaultDesktopOnly);
            if (choice == DialogResult.Yes) lanPreviewApproved = true;
            else address = "127.0.0.1";
        }
        activeAddress = address;
        string launcher = CompanionLauncher();
        var start = new ProcessStartInfo(launcher)
        {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true,
            RedirectStandardOutput = true, RedirectStandardError = true
        };
        start.ArgumentList.Add(assembly);
        start.Environment["RemoteLink__Address"] = address;
        start.Environment.Remove("RemoteLink__AllowInsecureLan");
        start.Environment.Remove("RemoteLink__Certificate");
        start.Environment.Remove("RemoteLink__CertificatePassword");
        start.Environment["RemoteLink__ManagedLanTls"] = managedLanTls ? "true" : "false";
        start.Environment["RemoteLink__ExitWhenControlInputCloses"] = "true";
        if (managedLanTls)
        {
            start.Environment["RemoteLink__Hostname"] = address;
        }
        else if (address != "127.0.0.1")
            start.Environment["RemoteLink__AllowInsecureLan"] = "true";
        try
        {
            host = new Process { StartInfo = start, EnableRaisingEvents = true };
            host.OutputDataReceived += (_, e) => { if (e.Data is not null) lines.Enqueue((generation, e.Data)); };
            host.ErrorDataReceived += (_, e) => { if (e.Data is not null) lines.Enqueue((generation, "Error: " + e.Data)); };
            var launched = host;
            launched.Exited += (_, _) => lines.Enqueue((generation, "Companion stopped:" + launched.Id));
            host.Start();
            hostStartedAt = DateTimeOffset.UtcNow;
            host.BeginOutputReadLine();
            host.BeginErrorReadLine();
            SetStatus("Starting companion");
        }
        catch (Exception error)
        {
            host?.Dispose();
            host = null;
            FailStartup("Start failed", error.Message);
        }
    }

    private static string CompanionLauncher()
    {
        if (Environment.GetEnvironmentVariable("REMOTELINK_DOTNET") is { Length: > 0 } configured)
            return configured;
        if (string.Equals(Path.GetFileName(Environment.ProcessPath), "dotnet.exe", StringComparison.OrdinalIgnoreCase))
            return Environment.ProcessPath!;
        // A tray started by Explorer may inherit a PATH from before .NET was installed.
        string runtimeRoot = Path.GetFullPath(Path.Combine(RuntimeEnvironment.GetRuntimeDirectory(), "..", "..", ".."));
        string dotnet = Path.Combine(runtimeRoot, "dotnet.exe");
        return File.Exists(dotnet) ? dotnet : "dotnet";
    }

    private void Drain()
    {
        while (lines.TryDequeue(out var message))
        {
            if (message.Generation != 0 && message.Generation != hostGeneration) continue;
            string line = message.Text;
            if (line.StartsWith("Controller: ", StringComparison.Ordinal))
            {
                url = line[12..];
                SetStatus(cloudflareQuickTunnelMode ? "Cloudflare tunnel ready" : tailscaleMode ? "Tailscale ready" :
                    url.Contains("127.0.0.1", StringComparison.Ordinal) ? "Local only" :
                    url.StartsWith("https:", StringComparison.Ordinal) ? "Secure LAN ready" : "LAN preview ready");
                if (pairingRequested)
                {
                    pairingRequested = false;
                    pairingStartupDue = null;
                    PairDevice();
                }
            }
            else if (line.StartsWith("Pairing link: ", StringComparison.Ordinal))
            {
                if (pairingReplyDue is null) continue;
                pairingReplyDue = null;
                ShowLink(line[14..]);
            }
            else if (Regex.Match(line, @"^Pairing request ([A-F0-9]{6})\.") is { Success: true } match)
            {
                string code = match.Groups[1].Value;
                var answer = MessageBox.Show($"Compare {code} with the phone. Approve this phone?", "RemoteLink",
                    MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2,
                    MessageBoxOptions.DefaultDesktopOnly);
                Send((answer == DialogResult.Yes ? "approve " : "deny ") + code);
                pairingDialog?.Close();
            }
            else if (line.StartsWith("Control error: ", StringComparison.Ordinal))
            {
                controlProblem = line["Control error: ".Length..];
                lastWebSocketFailure = controlProblem;
                lastControlEvent = controlProblem;
                SetStatus("Control link rejected");
            }
            else if (line.StartsWith("Control handshake: ", StringComparison.Ordinal))
            {
                lastControlHandshake = line["Control handshake: ".Length..];
                if (lastControlHandshake == "Ready frame sent.") lastWebSocketFailure = null;
            }
            else if (line.StartsWith("Control diagnostic: ", StringComparison.Ordinal))
            {
                controlProblem = line["Control diagnostic: ".Length..];
                lastControlEvent = controlProblem;
                SetStatus("Control link failed");
            }
            else if (line == "Phone connected.")
            {
                controlProblem = null;
                lastControlEvent = "Phone connected.";
                SetStatus("Phone connected");
            }
            else if (line == "Phone connected over HTTPS fallback.")
            {
                controlProblem = null;
                lastControlEvent = line;
                SetStatus("Phone connected (HTTPS)");
            }
            else if (line == "Phone disconnected.")
            {
                lastControlEvent = "Phone disconnected.";
                SetStatus("Phone disconnected");
            }
            else if (line == "Phone disconnected from HTTPS fallback.")
            {
                lastControlEvent = line;
                SetStatus("Phone disconnected");
            }
            else if (line == "Access revoked.") SetStatus("Disconnected");
            else if (line == "Control paused.") { pairingPaused = true; SetStatus("Paused"); }
            else if (line == "Control resumed.") { pairingPaused = false; SetStatus("Ready to reconnect"); }
            else if (line.StartsWith("Power command: ", StringComparison.Ordinal))
            {
                lastControlEvent = line;
                SetStatus(line.Contains("did not accept", StringComparison.Ordinal)
                    ? "Sleep request failed" : "Sleep requested");
            }
            else if (line == "Network changed") RefreshNetwork();
            else if (Regex.Match(line, @"^Device: ([a-f0-9]{32}) (.+) \| last seen (.+)$") is { Success: true } device)
                approvedDevices.Add((device.Groups[1].Value, $"{device.Groups[2].Value} — {device.Groups[3].Value}"));
            else if (line == "Device list complete.") ShowDevices();
            else if (line.StartsWith("Companion stopped:", StringComparison.Ordinal) && !exiting &&
                line[18..] == host?.Id.ToString())
            {
                url = null;
                startupProblem ??= "The companion stopped. Choose Retry Connection to start it again.";
                if (DateTimeOffset.UtcNow - hostStartedAt >= TimeSpan.FromMinutes(1)) restartAttempts = 0;
                if (++restartAttempts <= 5)
                {
                    nextRestartAt = DateTimeOffset.UtcNow.AddSeconds(Math.Min(30, 1 << restartAttempts));
                    SetStatus("Reconnecting companion");
                }
                else SetStatus("Companion stopped: open app to retry");
            }
            else if (line.StartsWith("Error: ", StringComparison.Ordinal) || line.Contains("fail:", StringComparison.OrdinalIgnoreCase))
            {
                if (line.Contains("address already in use", StringComparison.OrdinalIgnoreCase) ||
                    line.Contains("Only one usage of each socket address", StringComparison.OrdinalIgnoreCase))
                    startupProblem = "The port is already in use. Stop the old RemoteLink PowerShell window with Ctrl+C, then choose Retry Connection.";
                SetStatus("Companion error");
            }
        }
    }

    private void ShowLink(string link)
    {
        string pairingLink = link;
        string? remoteOrigin = RemoteSettings.Origin();
        if (Uri.TryCreate(remoteOrigin, UriKind.Absolute, out var remoteEndpoint) &&
            remoteEndpoint.Scheme == "https" && remoteEndpoint.AbsolutePath == "/" &&
            string.IsNullOrEmpty(remoteEndpoint.Query) && string.IsNullOrEmpty(remoteEndpoint.Fragment))
        {
            string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "RemoteLink", "remote-pilot");
            try
            {
                using var identity = PilotIdentity.Load(folder, out _);
                var builder = new UriBuilder(link);
                string fragment = builder.Fragment.TrimStart('#');
                string remoteFields = "remote=" + Uri.EscapeDataString(remoteEndpoint.GetLeftPart(UriPartial.Authority)) +
                    "&pcid=" + identity.DeviceId + "&pc=" + Uri.EscapeDataString(identity.PublicKey);
                builder.Fragment = string.IsNullOrEmpty(fragment) ? remoteFields : fragment + "&" + remoteFields;
                pairingLink = builder.Uri.ToString();
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or CryptographicException)
            {
                ShowNotice("Remote identity is not ready; this QR will pair for local control only. " + error.Message);
            }
        }
        pairingDialog?.Close();
        using var generator = new QRCodeGenerator();
        using var qrData = generator.CreateQrCode(pairingLink, QRCodeGenerator.ECCLevel.M);
        using var qr = new QRCode(qrData);
        var qrImage = qr.GetGraphic(4);
        var dialog = new Form { Text = "Pair Device", Width = 640, Height = 655,
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, MinimizeBox = false, TopMost = true };
        dialog.Controls.Add(new Label { Text = "Scan with your phone camera within 2 minutes:",
            Left = 16, Top = 12, Width = 590 });
        dialog.Controls.Add(new PictureBox { Image = qrImage, Left = 112, Top = 44,
            Width = 400, Height = 400, SizeMode = PictureBoxSizeMode.Zoom,
            AccessibleName = "Pairing QR code",
            BackColor = Color.White, BorderStyle = BorderStyle.FixedSingle });
        dialog.Controls.Add(new Label { Text = link.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
                ? "Temporary HTTP preview: use only on trusted private Wi-Fi."
                : "Compare the approval code on your phone and PC.",
            Left = 16, Top = 456, Width = 590 });
        dialog.Controls.Add(new TextBox { Text = pairingLink, ReadOnly = true, Left = 16, Top = 484, Width = 590 });
        var copy = new Button { Text = "Copy link", Left = 16, Top = 520, Width = 100 };
        copy.Click += (_, _) => Clipboard.SetText(pairingLink);
        dialog.Controls.Add(copy);
        pairingDialog = dialog;
        dialog.FormClosed += (_, _) =>
        {
            if (ReferenceEquals(pairingDialog, dialog)) pairingDialog = null;
            qrImage.Dispose();
            dialog.Dispose();
        };
        dialog.Show();
    }

    private void ShowDevices()
    {
        using var dialog = new Form { Text = "Approved Devices", Width = 480, Height = 285,
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, MinimizeBox = false };
        var list = new ListBox { Left = 16, Top = 16, Width = 440, Height = 170 };
        foreach (var device in approvedDevices) list.Items.Add(device.Label);
        var revoke = new Button { Text = "Revoke Device", Left = 16, Top = 198, Width = 125 };
        revoke.Click += async (_, _) =>
        {
            int selected = list.SelectedIndex;
            if (selected < 0) return;
            if (MessageBox.Show("Remove this phone's access?", "RemoteLink", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
            Send("revoke-device " + approvedDevices[selected].Id);
            if (remoteInbox is not null)
            {
                try { await remoteInbox.RevokeAsync(approvedDevices[selected].Id); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException or
                    CryptographicException or HttpRequestException or TaskCanceledException)
                { ShowNotice("Local access was revoked. Remote access sync needs a retry: " + error.Message); }
            }
            approvedDevices.RemoveAt(selected);
            list.Items.RemoveAt(selected);
        };
        dialog.Controls.AddRange([list, revoke]);
        dialog.ShowDialog();
    }

    private void ShowRemoteDevices()
    {
        string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "RemoteLink", "remote-pilot", "phones.dpapi");
        DeviceStore store;
        try { store = new DeviceStore(path); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or CryptographicException)
        { ShowNotice("Could not load approved remote phones: " + error.Message); return; }
        var devices = store.List().ToList();
        var dialog = new Form { Text = "Remote Approved Devices", Width = 500, Height = 290,
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, MinimizeBox = false };
        var list = new ListBox { Left = 16, Top = 16, Width = 450, Height = 175 };
        foreach (var device in devices) list.Items.Add(device.Name + " — " + device.Id);
        var revoke = new Button { Text = "Revoke Phone", Left = 16, Top = 202, Width = 125 };
        revoke.Click += async (_, _) =>
        {
            int selected = list.SelectedIndex;
            if (selected < 0 || MessageBox.Show("Remove this phone's remote access?", "RemoteLink",
                MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            string id = devices[selected].Id;
            remoteForm?.Close();
            try
            {
                Send("revoke-device " + id);
                if (!store.Revoke(id)) return;
                list.Items.RemoveAt(selected);
                devices.RemoveAt(selected);
                if (remoteInbox is not null) await remoteInbox.RevokeAsync(id);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or
                CryptographicException or HttpRequestException or TaskCanceledException)
            { ShowNotice("Local access was stopped. Server revocation needs a retry: " + error.Message); }
        };
        dialog.Controls.AddRange([list, revoke]);
        dialog.FormClosed += (_, _) => dialog.Dispose();
        dialog.Show();
    }

    private void Open()
    {
        if (url is not null) Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
    }

    private void ConfigureRemoteService()
    {
        using var dialog = new Form { Text = "RemoteLink service address", Width = 520, Height = 175,
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, MinimizeBox = false };
        dialog.Controls.Add(new Label { Text = "RemoteLink HTTPS service address:", Left = 16, Top = 12, Width = 470 });
        var address = new TextBox { Left = 16, Top = 41, Width = 470, Text = RemoteSettings.Origin() ?? "" };
        var save = new Button { Text = "Save", Left = 16, Top = 80, Width = 100, DialogResult = DialogResult.OK };
        dialog.Controls.AddRange([address, save]);
        dialog.AcceptButton = save;
        if (dialog.ShowDialog() != DialogResult.OK) return;
        try
        {
            RemoteSettings.Save(address.Text.Trim());
            remoteInbox?.Dispose();
            remoteInbox = new RemoteInbox(address.Text.Trim(), remoteUpdates.Enqueue, remoteRequests.Enqueue);
            remoteStatus.Text = "Remote access: connecting";
        }
        catch (Exception error) when (error is ArgumentException or IOException or UnauthorizedAccessException)
        { ShowNotice(error.Message); }
    }

    private void OpenRemoteAccess()
    {
        if (remoteForm is { IsDisposed: false })
        {
            remoteForm.WindowState = FormWindowState.Normal;
            remoteForm.Activate();
            return;
        }
        if (string.IsNullOrWhiteSpace(RemoteSettings.Origin()))
        {
            ShowNotice("Remote access needs the RemoteLink HTTPS service address. It is not configured on this development build.");
            return;
        }
        remoteForm = new RemotePilotForm(revokeLocalPhone: id => Send("revoke-device " + id));
        remoteForm.ScreenSharingChanged += UpdateScreenSharing;
        remoteForm.FormClosed += (_, _) => remoteForm = null;
        remoteForm.Show();
    }

    private void UpdateScreenSharing(bool active) =>
        icon.Text = active ? "RemoteLink - screen sharing active" : "RemoteLink";

    private void ShowPresentation()
    {
        if (presentationForm is { IsDisposed: false })
        {
            presentationForm.WindowState = FormWindowState.Normal;
            presentationForm.Activate();
            return;
        }
        presentationForm = new PresentationForm();
        presentationForm.FormClosed += (_, _) => presentationForm = null;
        presentationForm.Show();
    }

    private async void RunPresentation(string action)
    {
        bool accepted = await Task.Run(() => PresentationController.TryRun(action));
        if (!accepted)
        {
            string message = PresentationController.LastStatus.Error ??
                "Open a PowerPoint slide show and try again.";
            ShowNotice(message);
            return;
        }
        if (presentationForm is { IsDisposed: false }) presentationForm.RefreshStatus();
    }

    private void PairDevice()
    {
        if (pairingReplyDue is not null) return;
        if (host is not { HasExited: false } || url is null)
        {
            pairingRequested = true;
            pairingStartupDue ??= DateTimeOffset.UtcNow.AddSeconds(30);
            ShowPairingProgress();
            if (host is not { HasExited: false }) StartHost();
            if (host is { HasExited: false }) Send("status");
            return;
        }
        if (new Uri(url).IsLoopback)
        {
            pairingDialog?.Close();
            ShowNotice("RemoteLink is running on this PC only. Connect the PC to private Wi-Fi; RemoteLink will reconnect automatically, then choose Pair Device.");
            return;
        }
        if (pairingPaused)
        {
            pairingDialog?.Close();
            ShowNotice("RemoteLink is paused. Choose Resume before pairing.");
            return;
        }
        if (Send("pair")) pairingReplyDue = DateTimeOffset.UtcNow.AddSeconds(15);
    }

    private void ShowPairingProgress()
    {
        if (pairingDialog is { IsDisposed: false }) { pairingDialog.Activate(); return; }
        var dialog = new Form { Text = "Preparing pairing", Width = 440, Height = 145,
            StartPosition = FormStartPosition.CenterScreen, TopMost = true,
            FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false };
        dialog.Controls.Add(new Label { Text = "Preparing a secure connection…\nYour pairing QR will appear automatically.",
            Left = 20, Top = 22, Width = 390, Height = 65 });
        pairingDialog = dialog;
        dialog.FormClosed += (_, _) =>
        {
            if (ReferenceEquals(pairingDialog, dialog))
            {
                pairingDialog = null;
                pairingRequested = false;
                pairingStartupDue = null;
                pairingReplyDue = null;
            }
            dialog.Dispose();
        };
        dialog.Show();
    }

    private void StartLanPreview()
    {
        if (startingHost || tailscaleMode || cloudflareQuickTunnelMode) return;
        if (host is { HasExited: false } && url is not null &&
            Uri.TryCreate(url, UriKind.Absolute, out var controller) &&
            controller.Scheme == Uri.UriSchemeHttp && !controller.IsLoopback)
        {
            ShowNotice("LAN Preview is ready. Choose Pair Device and open the new HTTP link.");
            return;
        }
        if (PrivateAddress() is null)
        {
            ShowNotice("Connect this PC to the same private Wi-Fi as your phone first.");
            return;
        }
        if (MessageBox.Show("Switch to the temporary LAN Preview over unencrypted HTTP? Use only on trusted private Wi-Fi.",
            "RemoteLink LAN Preview", MessageBoxButtons.YesNo, MessageBoxIcon.Warning,
            MessageBoxDefaultButton.Button2, MessageBoxOptions.DefaultDesktopOnly) != DialogResult.Yes)
            return;
        if (host is { HasExited: false })
        {
            if (!Send("quit") || !host.WaitForExit(2000))
            {
                ShowNotice("The companion is still stopping. Try again in a moment.");
                return;
            }
        }
        forceLanPreview = true;
        lanPreviewApproved = true;
        pairingReplyDue = null;
        restartAttempts = 0;
        nextRestartAt = null;
        StartHost();
    }

    private void FailStartup(string statusText, string detail)
    {
        startupProblem = detail;
        SetStatus(statusText);
        ShowNotice(detail);
    }

    private void ShowConnectionDetails()
    {
        string controller = url ?? "Companion has not reported a controller address.";
        string recent = lastControlEvent ?? "No control request or rejection has reached this companion yet.";
        ShowNotice($"Package: {AppContext.BaseDirectory}\nStatus: {status.Text}\nController: {controller}\n" +
            $"WebSocket request: {lastControlHandshake ?? "Not observed by this companion yet."}\n" +
            $"Last WebSocket failure: {lastWebSocketFailure ?? "No server rejection recorded."}\n" +
            $"Last control event: {recent}\n" +
            (controlProblem ?? startupProblem ?? "Use the phone diagnostics to compare transport and timing."));
    }

    private static void ShowNotice(string message) =>
        MessageBox.Show(message, "RemoteLink", MessageBoxButtons.OK, MessageBoxIcon.Information,
            MessageBoxDefaultButton.Button1, MessageBoxOptions.DefaultDesktopOnly);

    private bool Send(string command)
    {
        try
        {
            if (host is { HasExited: false })
            {
                host.StandardInput.WriteLine(command);
                host.StandardInput.Flush();
                return true;
            }
            ShowNotice(startupProblem ?? "The companion is stopped. Choose Retry Connection.");
        }
        catch (Exception error) { ShowNotice(error.Message); }
        return false;
    }

    private void SetStatus(string value) { status.Text = value; icon.Text = "RemoteLink: " + value; }

    private void NetworkAddressChanged(object? sender, EventArgs e) => lines.Enqueue((0, "Network changed"));
    private void PowerModeChanged(object sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Resume) lines.Enqueue((0, "Network changed"));
    }

    private void RefreshNetwork()
    {
        if (startingHost || tailscaleMode || cloudflareQuickTunnelMode) return;
        string address = PrivateAddress() ?? "127.0.0.1";
        if (address == activeAddress) return;
        try
        {
            if (host is { HasExited: false })
            {
                host.StandardInput.WriteLine("quit");
                if (!host.WaitForExit(2000)) host.Kill();
            }
        }
        catch { /* The old network may already have stopped the host. */ }
        restartAttempts = 0;
        nextRestartAt = null;
        StartHost();
    }

    private static bool StartupEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
        return key?.GetValue("RemoteLink") is string;
    }

    private static void EnsureStartupDefault()
    {
        string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RemoteLink");
        string preference = Path.Combine(folder, "startup-preference-set.dat");
        string launcher = Path.Combine(AppContext.BaseDirectory, "Open RemoteLink.vbs");
        if (File.Exists(preference) || !File.Exists(launcher)) return;
        SetStartup(true);
        Directory.CreateDirectory(folder);
        File.WriteAllText(preference, "enabled");
    }

    private static void SetStartup(bool enabled)
    {
        using var key = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true);
        if (!enabled) { key.DeleteValue("RemoteLink", false); return; }
        string launcher = Path.Combine(AppContext.BaseDirectory, "Open RemoteLink.vbs");
        if (!File.Exists(launcher)) throw new FileNotFoundException("Build the tray package before enabling startup.", launcher);
        string wscript = Path.Combine(Environment.SystemDirectory, "wscript.exe");
        key.SetValue("RemoteLink", $"\"{wscript}\" \"{launcher}\"");
    }

    private static string? CertificatePassword()
    {
        string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "RemoteLink", "certificate-password.dat");
        if (File.Exists(path))
        {
            byte[] clear = ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser);
            try { return Encoding.UTF8.GetString(clear); }
            finally { CryptographicOperations.ZeroMemory(clear); }
        }
        using var dialog = new Form { Text = "RemoteLink certificate", Width = 400, Height = 160,
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, MinimizeBox = false, TopMost = true };
        dialog.Controls.Add(new Label { Text = "Enter the certificate password once:", Left = 16, Top = 14, Width = 350 });
        var field = new TextBox { Left = 16, Top = 42, Width = 350, UseSystemPasswordChar = true };
        var save = new Button { Text = "Save securely", Left = 16, Top = 77, Width = 120, DialogResult = DialogResult.OK };
        dialog.Controls.AddRange([field, save]);
        dialog.AcceptButton = save;
        if (dialog.ShowDialog() != DialogResult.OK || field.Text.Length == 0) return null;
        string value = field.Text;
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        byte[] clearText = Encoding.UTF8.GetBytes(value);
        try { File.WriteAllBytes(path, ProtectedData.Protect(clearText, null, DataProtectionScope.CurrentUser)); }
        finally { CryptographicOperations.ZeroMemory(clearText); }
        return value;
    }

    private static string? PrivateAddress()
    {
        if (Environment.GetEnvironmentVariable("REMOTELINK_LOOPBACK_ONLY") == "1") return null;
        foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up)
            .OrderBy(n => n.NetworkInterfaceType == NetworkInterfaceType.Wireless80211 ? 0 : 1))
            foreach (var item in adapter.GetIPProperties().UnicastAddresses)
            {
                var ip = item.Address;
                if (ip.AddressFamily != AddressFamily.InterNetwork) continue;
                byte[] b = ip.GetAddressBytes();
                if (b[0] == 10 || b[0] == 172 && b[1] is >= 16 and <= 31 || b[0] == 192 && b[1] == 168)
                    return ip.ToString();
            }
        return null;
    }

    private static Icon CreateIcon()
    {
        using var bitmap = new Bitmap(32, 32);
        using var graphics = Graphics.FromImage(bitmap);
        graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        using var background = new SolidBrush(Color.FromArgb(21, 94, 72));
        using var foreground = new SolidBrush(Color.White);
        using var font = new Font("Segoe UI", 19, FontStyle.Bold, GraphicsUnit.Pixel);
        graphics.FillEllipse(background, 1, 1, 30, 30);
        graphics.DrawString("R", font, foreground, 7, 4);
        IntPtr handle = bitmap.GetHicon();
        try { using var temporary = Icon.FromHandle(handle); return (Icon)temporary.Clone(); }
        finally { DestroyIcon(handle); }
    }

    [DllImport("user32.dll")]
    private static extern bool DestroyIcon(IntPtr iconHandle);

    protected override void ExitThreadCore()
    {
        exiting = true;
        remoteInbox?.Dispose();
        pairingDialog?.Close();
        remoteForm?.Close();
        NetworkChange.NetworkAddressChanged -= NetworkAddressChanged;
        SystemEvents.PowerModeChanged -= PowerModeChanged;
        monitor.Stop();
        icon.Visible = false;
        try { if (host is { HasExited: false }) { host.StandardInput.WriteLine("quit"); if (!host.WaitForExit(2000)) host.Kill(); } }
        catch { /* The child may already have exited. */ }
        host?.Dispose(); monitor.Dispose(); icon.Dispose(); trayIcon.Dispose();
        base.ExitThreadCore();
    }
}

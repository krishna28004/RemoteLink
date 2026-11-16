using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text.RegularExpressions;
using System.Windows.Forms;

namespace RemoteLink.Tray;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using var mutex = new Mutex(true, "Local\\RemoteLink.Tray", out bool first);
        if (!first) return;
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new TrayContext());
    }
}

internal sealed class TrayContext : ApplicationContext
{
    private readonly NotifyIcon icon;
    private readonly ToolStripMenuItem status;
    private readonly System.Windows.Forms.Timer monitor;
    private readonly ConcurrentQueue<string> lines = new();
    private Process? host;
    private string? url;
    private bool exiting;

    public TrayContext()
    {
        status = new ToolStripMenuItem("Starting") { Enabled = false };
        var menu = new ContextMenuStrip();
        menu.Items.Add(status);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Open RemoteLink", null, (_, _) => Open());
        menu.Items.Add("Pair Device", null, (_, _) => Send("pair"));
        menu.Items.Add("Disconnect", null, (_, _) => Send("revoke"));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Exit", null, (_, _) => ExitThread());
        icon = new NotifyIcon { Icon = SystemIcons.Application, Text = "RemoteLink", ContextMenuStrip = menu, Visible = true };
        icon.DoubleClick += (_, _) => Open();
        monitor = new System.Windows.Forms.Timer { Interval = 500 };
        monitor.Tick += (_, _) => Drain();
        monitor.Start();
        StartHost();
    }

    private void StartHost()
    {
        string packaged = Path.Combine(AppContext.BaseDirectory, "companion", "RemoteLink.Companion.dll");
        string developer = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..",
            "windows-companion", "bin", "Debug", "net10.0", "RemoteLink.Companion.dll"));
        string assembly = File.Exists(packaged) ? packaged : developer;
        if (!File.Exists(assembly)) { SetStatus("Companion files missing"); return; }
        string address = PrivateAddress() ?? "127.0.0.1";
        string launcher = Environment.GetEnvironmentVariable("REMOTELINK_DOTNET")
            ?? (string.Equals(Path.GetFileName(Environment.ProcessPath), "dotnet.exe", StringComparison.OrdinalIgnoreCase)
                ? Environment.ProcessPath! : "dotnet");
        var start = new ProcessStartInfo(launcher)
        {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true,
            RedirectStandardOutput = true, RedirectStandardError = true
        };
        start.ArgumentList.Add(assembly);
        start.Environment["RemoteLink__Address"] = address;
        if (address != "127.0.0.1") start.Environment["RemoteLink__AllowInsecureLan"] = "true";
        try
        {
            host = new Process { StartInfo = start, EnableRaisingEvents = true };
            host.OutputDataReceived += (_, e) => { if (e.Data is not null) lines.Enqueue(e.Data); };
            host.ErrorDataReceived += (_, e) => { if (e.Data is not null) lines.Enqueue("Error: " + e.Data); };
            host.Exited += (_, _) => lines.Enqueue("Companion stopped");
            host.Start();
            host.BeginOutputReadLine();
            host.BeginErrorReadLine();
            SetStatus("Starting companion");
        }
        catch (Exception error) { SetStatus("Start failed"); MessageBox.Show(error.Message, "RemoteLink"); }
    }

    private void Drain()
    {
        while (lines.TryDequeue(out string? line))
        {
            if (line.StartsWith("Controller: ", StringComparison.Ordinal))
            { url = line[12..]; SetStatus(url.Contains("127.0.0.1", StringComparison.Ordinal) ? "Local only" : "LAN preview ready"); }
            else if (line.StartsWith("Pairing link: ", StringComparison.Ordinal)) ShowLink(line[14..]);
            else if (Regex.Match(line, @"^Pairing request ([A-F0-9]{6})\.") is { Success: true } match)
            {
                string code = match.Groups[1].Value;
                var answer = MessageBox.Show($"Compare {code} with the phone. Approve this phone?", "RemoteLink",
                    MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                Send((answer == DialogResult.Yes ? "approve " : "deny ") + code);
            }
            else if (line == "Phone connected.") SetStatus("Phone connected");
            else if (line == "Phone disconnected.") SetStatus("Phone disconnected");
            else if (line == "Access revoked.") SetStatus("Disconnected");
            else if (line == "Companion stopped" && !exiting) SetStatus(line);
            else if (line.StartsWith("Error: ", StringComparison.Ordinal) || line.Contains("fail:", StringComparison.OrdinalIgnoreCase))
                SetStatus("Companion error");
        }
    }

    private static void ShowLink(string link)
    {
        using var dialog = new Form { Text = "Pair Device", Width = 480, Height = 165,
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, MinimizeBox = false };
        dialog.Controls.Add(new Label { Text = "Open this link on the phone within 2 minutes:", Left = 16, Top = 12, Width = 430 });
        dialog.Controls.Add(new TextBox { Text = link, ReadOnly = true, Left = 16, Top = 42, Width = 430 });
        var copy = new Button { Text = "Copy link", Left = 16, Top = 78, Width = 100 };
        copy.Click += (_, _) => Clipboard.SetText(link);
        dialog.Controls.Add(copy);
        dialog.ShowDialog();
    }

    private void Open()
    {
        if (url is not null) Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
    }

    private void Send(string command)
    {
        try { if (host is { HasExited: false }) host.StandardInput.WriteLine(command); else SetStatus("Companion stopped"); }
        catch (Exception error) { MessageBox.Show(error.Message, "RemoteLink"); }
    }

    private void SetStatus(string value) { status.Text = value; icon.Text = "RemoteLink: " + value; }

    private static string? PrivateAddress()
    {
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

    protected override void ExitThreadCore()
    {
        exiting = true;
        monitor.Stop();
        icon.Visible = false;
        try { if (host is { HasExited: false }) { host.StandardInput.WriteLine("quit"); if (!host.WaitForExit(2000)) host.Kill(); } }
        catch { /* The child may already have exited. */ }
        host?.Dispose(); monitor.Dispose(); icon.Dispose();
        base.ExitThreadCore();
    }
}

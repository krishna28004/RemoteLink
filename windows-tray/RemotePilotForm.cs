using System.Diagnostics;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Microsoft.Win32;
using RemoteLink.Companion;
using RemoteLink.Companion.Input;

namespace RemoteLink.Tray;

// Developer entry point. The normal LAN tray opens separately.
internal sealed class RemotePilotForm : Form
{
    private readonly string sessionId = Convert.ToHexString(RandomNumberGenerator.GetBytes(8)).ToLowerInvariant();
    private readonly string? requestedConnectionId;
    private readonly string? requestedPhoneId;
    private const string BridgeUrl = "https://remotelink-pc.invalid/receiver.html";
    private readonly Label status = new() { Dock = DockStyle.Top, Height = 55 };
    private readonly TextBox link = new() { Dock = DockStyle.Top, ReadOnly = true };
    private readonly Button copyLink = new() { Dock = DockStyle.Top, Text = "Copy connection link" };
    private readonly TextBox confirmation = new() { Dock = DockStyle.Top, MaxLength = 24 };
    private readonly Button enable = new() { Dock = DockStyle.Top, Text = "Confirm phone connection code", Enabled = false };
    private readonly Button revoke = new() { Dock = DockStyle.Top, Text = "Revoke connected phone", Enabled = false };
    private readonly Button approve = new() { Dock = DockStyle.Top, Text = "Approve matching code", Visible = false };
    private readonly Button decline = new() { Dock = DockStyle.Top, Text = "Decline pairing", Visible = false };
    private readonly TaskCompletionSource<bool> approval = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private WebView2? browser;
    private readonly TaskCompletionSource receiverReady = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly string dataFolder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RemoteLink", "remote-pilot");
    private string startupStage = "form";
    private string rtcStage = "receiver-start";
    private readonly HttpClient http = new(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(10) };
    private readonly CancellationTokenSource stopped = new();
    private readonly System.Windows.Forms.Timer watchdog = new() { Interval = 250 };
    private readonly System.Windows.Forms.Timer sleepStopTimer = new() { Interval = 2200 };
    private System.Threading.Timer? presenceTimer;
    private System.Threading.Timer? authorizationTimer;
    private volatile bool authorizationValid;
    private long lastAuthorizationCheck;
    private int authorizationCheckBusy;
    private readonly Pairing pairing = new();
    private readonly string pauseFile = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RemoteLink", "control-paused");
    private CancellationTokenSource? lease;
    private ControlInputSession? input;
    private PresentationInput? presentationInput;
    private DateTimeOffset expires;
    private long lastHeartbeat;
    private string? expectedCode;
    private string? challenge;
    private string? verifiedChallenge;
    private string? roomId;
    private PilotIdentity? identity;
    private string? pcCredential;
    private string? remoteOrigin;
    private DeviceStore? devices;
    private string? phoneKey;
    private string? phoneDeviceId;
    private string? trustedPhoneId;
    private readonly Action<string>? revokeLocalPhone;
    private bool terminated;
    public event Action<bool>? ScreenSharingChanged;

    public RemotePilotForm(string? connectionId = null, string? phoneId = null,
        Action<string>? revokeLocalPhone = null)
    {
        requestedConnectionId = connectionId;
        requestedPhoneId = phoneId;
        this.revokeLocalPhone = revokeLocalPhone;
        Text = "RemoteLink remote pilot";
        StartPosition = FormStartPosition.CenterScreen;
        Width = 640;
        Height = 560;
        MinimumSize = new Size(560, 480);
        Controls.Add(revoke);
        Controls.Add(enable);
        Controls.Add(confirmation);
        Controls.Add(copyLink);
        Controls.Add(link);
        Controls.Add(decline);
        Controls.Add(approve);
        Controls.Add(status);
        status.Text = "Starting remote pairing…";
        confirmation.Enabled = false;
        approve.Click += (_, _) => approval.TrySetResult(true);
        decline.Click += (_, _) => approval.TrySetResult(false);
        enable.Click += async (_, _) => await AuthorizeAsync();
        copyLink.Click += (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(link.Text)) return;
            try
            {
                Clipboard.SetText(link.Text);
                status.Text = "Connection link copied. Open it in the phone browser within five minutes.";
            }
            catch (ExternalException)
            {
                status.Text = "Could not copy the link. Select the link and copy it manually.";
            }
        };
        revoke.Click += async (_, _) =>
        {
            try
            {
                if (trustedPhoneId is not null)
                {
                    revokeLocalPhone?.Invoke(trustedPhoneId);
                    devices?.Revoke(trustedPhoneId);
                    await Call<object>(HttpMethod.Delete, remoteOrigin + "/v1/devices/phone/" + trustedPhoneId, pcCredential);
                }
                Stop("Phone access revoked.");
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or CryptographicException or HttpRequestException)
            {
                Stop("Control stopped, but the saved phone could not be removed.");
            }
        };
        watchdog.Tick += (_, _) =>
        {
            if (DateTimeOffset.UtcNow >= expires)
                Stop("Pairing room expired. Reopen the remote pilot to reconnect.");
            else if (lease is not null && (Stopwatch.GetElapsedTime(lastHeartbeat) >= TimeSpan.FromSeconds(12) ||
                File.Exists(pauseFile) || lease.IsCancellationRequested))
                Stop("Input stopped. Reopen the remote pilot to reconnect.");
        };
        sleepStopTimer.Tick += (_, _) =>
        {
            sleepStopTimer.Stop();
            Close();
        };
        SystemEvents.SessionSwitch += SessionChanged;
        SystemEvents.PowerModeChanged += PowerChanged;
    }

    protected override async void OnShown(EventArgs e)
    {
        base.OnShown(e);
        Log("form", "shown");
        await Task.Yield();
        if (terminated) return;
        try { await StartAsync(); }
        catch (OperationCanceledException) when (terminated) { }
        catch (Exception error)
        {
            Log(startupStage, "failed", error);
            if (terminated) return;
            string detail = startupStage switch
            {
                "identity" => "Windows could not load the saved identity. Check access to " + dataFolder + ".",
                "pc-authentication" when error is HttpRequestException { StatusCode: null } =>
                    "Could not reach the signaling service. Check that it is running and that its HTTPS certificate is trusted.",
                "pc-authentication" when error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.Conflict } =>
                    "The saved PC identity does not match the signaling registry.",
                "pc-authentication" when error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.Unauthorized } =>
                    "The signaling service rejected the PC identity.",
                "pc-authentication" when error is OperationCanceledException =>
                    "The signaling service timed out while authenticating this PC.",
                "webview" when error is WebView2RuntimeNotFoundException => "Install the Microsoft Edge WebView2 Runtime.",
                "receiver" when error is TimeoutException => "The local WebRTC receiver script did not respond.",
                "room" when error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.Unauthorized } =>
                    "The service denied room creation. Check RemoteLink__EnableDesktopPilot.",
                _ => error.Message
            };
            Stop($"Remote preview failed ({startupStage}). {detail}");
        }
    }

    private async Task StartAsync()
    {
        BeginStage("configuration", "Checking remote preview settings…");
        string? origin = RemoteSettings.Origin();
        if (!Uri.TryCreate(origin, UriKind.Absolute, out var endpoint) ||
            endpoint.AbsolutePath != "/" || endpoint.Query.Length != 0 || endpoint.Fragment.Length != 0 ||
            endpoint.UserInfo.Length != 0 ||
            (endpoint.Scheme != "https" && !(endpoint.Scheme == "http" && endpoint.IsLoopback)))
            throw new InvalidOperationException("Set REMOTELINK_PILOT_ORIGIN to the signaling HTTPS origin, without a path or query.");
        if (File.Exists(pauseFile)) throw new InvalidOperationException("Resume control in the regular tray first.");
        origin = endpoint.GetLeftPart(UriPartial.Authority);
        remoteOrigin = origin;
        Log("configuration", "ready");
        BeginStage("identity", "Loading the Windows device identity…");
        identity = PilotIdentity.Load(dataFolder, out bool created);
        devices = new DeviceStore(Path.Combine(dataFolder, "phones.dpapi"));
        Log("identity", created ? "created" : "loaded");
        BeginStage("pc-authentication", "Authenticating this PC with signaling…");
        pcCredential = await RegisterPcAsync(origin, identity);
        Log("pc-authentication", "ready");
        BeginStage("presence", "Registering online presence…");
        await Call<object>(HttpMethod.Put, origin + "/v1/devices/pc/presence", pcCredential, new { online = true });
        Log("presence", "ready");
        presenceTimer = new System.Threading.Timer(async _ =>
        {
            try { await Call<object>(HttpMethod.Put, origin + "/v1/devices/pc/presence", pcCredential, new { online = true }); }
            catch (Exception error) when (error is HttpRequestException or TaskCanceledException or InvalidOperationException) { }
        }, null, TimeSpan.FromSeconds(10), TimeSpan.FromSeconds(10));

        BeginStage("webview", "Starting Microsoft Edge WebView2…");
        var environment = await CoreWebView2Environment.CreateAsync(userDataFolder: Path.Combine(dataFolder, "WebView2"))
            .WaitAsync(TimeSpan.FromSeconds(20), stopped.Token);
        var receiver = new WebView2 { Dock = DockStyle.Fill };
        browser = receiver;
        Controls.Add(receiver);
        receiver.SendToBack();
        await receiver.EnsureCoreWebView2Async(environment).WaitAsync(TimeSpan.FromSeconds(20), stopped.Token);
        stopped.Token.ThrowIfCancellationRequested();
        var view = receiver.CoreWebView2;
        Log("webview", "ready");
        BeginStage("receiver", "Loading the local WebRTC receiver…");
        view.SetVirtualHostNameToFolderMapping("remotelink-pc.invalid", Path.Combine(AppContext.BaseDirectory, "RemoteWeb"),
            CoreWebView2HostResourceAccessKind.Deny);
        view.Settings.AreDevToolsEnabled = false;
        view.Settings.AreHostObjectsAllowed = false;
        view.Settings.AreDefaultContextMenusEnabled = false;
        view.NavigationStarting += (_, args) => args.Cancel = args.Uri != BridgeUrl;
        view.FrameNavigationStarting += (_, args) => args.Cancel = true;
        view.NewWindowRequested += (_, args) => args.Handled = true;
        view.PermissionRequested += (_, args) => args.State = CoreWebView2PermissionState.Deny;
        view.ScreenCaptureStarting += (_, args) =>
        {
            // Screen capture is permitted only during an approved, active lease.
            // getDisplayMedia still shows the Windows picker, where the owner
            // chooses the exact display/window to share.
            if (terminated || lease is null || input is null ||
                DateTimeOffset.UtcNow >= expires || File.Exists(pauseFile))
                args.Cancel = true;
        };
        view.WebMessageReceived += Receive;
        view.ProcessFailed += (_, eventArgs) =>
        {
            Log("receiver", "process-failed", code: eventArgs.ProcessFailedKind.ToString());
            Stop("Windows WebRTC receiver stopped.");
        };
        var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        view.NavigationCompleted += (_, args) =>
        {
            if (args.IsSuccess) loaded.TrySetResult();
            else loaded.TrySetException(new InvalidOperationException($"Could not load the local WebRTC receiver ({args.WebErrorStatus})."));
        };
        view.Navigate(BridgeUrl);
        var receiverDeadline = Stopwatch.StartNew();
        var receiverTimeout = TimeSpan.FromSeconds(20);
        await loaded.Task.WaitAsync(receiverTimeout, stopped.Token);
        await receiverReady.Task.WaitAsync(receiverTimeout - receiverDeadline.Elapsed > TimeSpan.Zero
            ? receiverTimeout - receiverDeadline.Elapsed : TimeSpan.Zero, stopped.Token);
        Log("receiver", "ready");

        BeginStage("room", "Creating the pairing room…");
        string rooms = origin + "/v1/rooms";
        var room = await Call<Room>(HttpMethod.Post, rooms, pcCredential) ??
            throw new InvalidDataException("Missing signaling room.");
        if (!Regex.IsMatch(room.Id, "^[A-Fa-f0-9]{32}$") || !Regex.IsMatch(room.Invitation, "^[A-Fa-f0-9]{64}$"))
            throw new InvalidDataException("Invalid signaling room.");
        expires = room.Expires;
        roomId = room.Id;
        watchdog.Start();
        string address = rooms + "/" + room.Id;
        if (requestedConnectionId is not null)
        {
            BeginStage("trusted-connection", "Connecting an approved phone…");
            await Call<object>(HttpMethod.Put, origin + "/v1/connections/" + identity.DeviceId + "/" +
                requestedConnectionId + "/room", pcCredential, new { roomId = room.Id, room.HostToken });
            view.PostWebMessageAsJson(JsonSerializer.Serialize(new
            {
                origin, roomId = room.Id, token = room.HostToken,
                relayOnly = Environment.GetEnvironmentVariable("REMOTELINK_PILOT_FORCE_TURN") == "1"
            }));
            status.Text = "Waiting for your approved phone…";
            Log("trusted-connection", "room-ready");
            return;
        }
        link.Text = origin + "/#room=" + room.Id + "&invite=" + room.Invitation +
            "&pcid=" + identity.DeviceId +
            "&pc=" + Uri.EscapeDataString(identity.PublicKey);
        Log("room", "invitation-displayed");
        BeginStage("approval", endpoint.IsLoopback
            ? "Open the link above in a browser on this PC. This loopback address cannot reach your phone."
            : "Copy the link above into the phone browser.");
        while (true)
        {
            var state = await Call<RoomStatus>(HttpMethod.Get, address, room.HostToken);
            if (state?.Code is { } code && Regex.IsMatch(code, "^[0-9]{6}$"))
            {
                Log("approval", "requested");
                status.Text = $"Compare {code} with the browser. Approve only if both codes match.";
                link.Clear();
                approve.Visible = decline.Visible = true;
                bool approved = await approval.Task.WaitAsync(stopped.Token);
                approve.Visible = decline.Visible = false;
                if (!approved)
                {
                    Stop("Pairing declined.");
                    return;
                }
                await Call<object>(HttpMethod.Post, address + "/approve", room.HostToken, new { code });
                stopped.Token.ThrowIfCancellationRequested();
                Log("approval", "confirmed");
                view.PostWebMessageAsJson(JsonSerializer.Serialize(new
                {
                    origin, roomId = room.Id, token = room.HostToken,
                    relayOnly = Environment.GetEnvironmentVariable("REMOTELINK_PILOT_FORCE_TURN") == "1"
                }));
                status.Text = "Connecting to the phone…";
                return;
            }
            await Task.Delay(700, stopped.Token);
        }
    }

    private void BeginStage(string stage, string message)
    {
        startupStage = stage;
        status.Text = message;
        Log(stage, "started");
    }

    private void Log(string stage, string outcome, Exception? error = null, string? code = null)
    {
        var line = JsonSerializer.Serialize(new
        {
            timestamp = DateTimeOffset.UtcNow,
            sessionId,
            processId = Environment.ProcessId,
            stage,
            outcome,
            errorType = error?.GetType().Name,
            code = code ?? (error is HttpRequestException { StatusCode: { } responseCode }
                ? ((int)responseCode).ToString() : error?.HResult.ToString("X8"))
        });
        try
        {
            // Keep diagnostics separate so a configuration failure does not create identity files.
            string diagnostics = Path.Combine(Path.GetDirectoryName(dataFolder)!, "diagnostics");
            Directory.CreateDirectory(diagnostics);
            string path = Path.Combine(diagnostics, "remote-preview.jsonl");
            if (File.Exists(path) && new FileInfo(path).Length >= 256 * 1024)
                File.Move(path, path + ".previous", overwrite: true);
            File.AppendAllText(path, line + Environment.NewLine);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { Trace.WriteLine(line); }
    }

    private async Task<T?> Call<T>(HttpMethod method, string address, string? token, object? body = null)
    {
        using var request = new HttpRequestMessage(method, address);
        if (!string.IsNullOrEmpty(token)) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        if (body is not null) request.Content = JsonContent.Create(body);
        using var response = await http.SendAsync(request, stopped.Token);
        response.EnsureSuccessStatusCode();
        if (response.StatusCode == System.Net.HttpStatusCode.NoContent) return default;
        return await response.Content.ReadFromJsonAsync<T>(cancellationToken: stopped.Token);
    }

    private async Task<string> RegisterPcAsync(string origin, PilotIdentity localIdentity)
    {
        var challenge = await Call<ChallengeResponse>(HttpMethod.Post, origin + "/v1/devices/pc/challenge", null,
            new { deviceId = localIdentity.DeviceId, publicKey = localIdentity.PublicKey }) ??
            throw new InvalidDataException("Signaling did not return a PC identity challenge.");
        if (challenge.Nonce is null || !Regex.IsMatch(challenge.Nonce, "^[A-F0-9]{64}$"))
            throw new InvalidDataException("Signaling returned an invalid PC identity challenge.");
        string transcript = $"remotelink-pc-enroll-v1\n{localIdentity.DeviceId}\n{challenge.Nonce}";
        var session = await Call<CredentialResponse>(HttpMethod.Post, origin + "/v1/devices/pc/complete", null,
            new { deviceId = localIdentity.DeviceId, nonce = challenge.Nonce, signature = localIdentity.Sign(transcript) }) ??
            throw new InvalidDataException("Signaling did not return a PC session credential.");
        if (session.Credential is null || !Regex.IsMatch(session.Credential, "^[A-F0-9]{64}$"))
            throw new InvalidDataException("Signaling returned an invalid PC session credential.");
        return session.Credential;
    }

    private void Receive(object? sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (terminated || args.Source != BridgeUrl) return;
        string frame;
        try { frame = args.TryGetWebMessageAsString(); }
        catch (ArgumentException) { Stop("Invalid local receiver message."); return; }
        if (frame.Length > 4098) { Stop("Receiver message exceeded the limit."); return; }
        if (frame == "receiver-ready") { receiverReady.TrySetResult(); return; }
        if (frame.StartsWith("rtc-stage:", StringComparison.Ordinal) && frame[10..] is
            ("loading-ice" or "opening-signaling" or "signaling-open" or "remote-description" or
             "offer-received" or "answer-received" or "signaling-error" or "signaling-closed" or
             "answer-sent" or "ice-gathered" or "capture-track" or "video-source-attached" or
             "dtls-connected" or "path-direct" or "path-relay" or
             "peer-new" or "peer-connecting" or "peer-connected" or "peer-disconnected" or
             "peer-failed" or "peer-closed"))
        {
            rtcStage = frame[10..];
            Log("webrtc", rtcStage);
            return;
        }
        if (frame.StartsWith("rtc-failure:", StringComparison.Ordinal) && frame[12..] is
            ("cancelled" or "setup-timeout" or "peer-operation" or "peer-failed" or
             "control-channel-closed" or "signaling-error" or "signaling-closed"))
        {
            Log("webrtc", "failure", code: frame[12..]);
            return;
        }
        if (frame == "rtc-setup-failed")
        {
            Log("webrtc", "setup-failed", code: rtcStage);
            Stop(rtcStage switch
            {
                "loading-ice" or "opening-signaling" => "Could not open video signaling. Check that the RemoteLink startup window is running.",
                "signaling-open" => "Windows opened the signaling socket but did not receive the phone offer.",
                "offer-received" or "remote-description" => "Windows received the phone offer but could not finish applying or answering it.",
                "signaling-error" or "signaling-closed" => "The signaling socket stopped before the WebRTC link was ready.",
                _ => "Could not establish the video link. Try both devices on the same Wi-Fi. Some networks require a TURN relay."
            });
            return;
        }
        if (frame.StartsWith("code:", StringComparison.Ordinal) && lease is null && expectedCode is null &&
            Regex.IsMatch(frame[5..], "^[A-F0-9]{4}(-[A-F0-9]{4}){4}$"))
        {
            expectedCode = frame[5..];
            challenge = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
            status.Text = "Verifying the phone identity…";
            Send(JsonSerializer.Serialize(new { v = 1, type = "challenge", nonce = challenge,
                signature = identity!.Sign(Transcript("host", challenge)) }));
            return;
        }
        if (frame.StartsWith("proof:", StringComparison.Ordinal) && challenge is not null)
        {
            VerifyPhone(frame[6..]);
            return;
        }
        if (frame == "closed")
        {
            Log("webrtc", "receiver-closed", code: lease is null ? "before-authorization" : "after-authorization");
            Stop("The WebRTC control channel closed.");
            return;
        }
        if (input is null || lease is null || DateTimeOffset.UtcNow >= expires) return;
        if (frame == "screen-share-request")
        {
            status.Text = "Your approved phone requested screen sharing. Select Share this PC screen, then choose a display or window in Windows.";
            if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
            Show();
            Activate();
            return;
        }
        if (Regex.IsMatch(frame, "^video-sending:(video/[A-Za-z0-9.-]{1,24}|unknown)$"))
        {
            Log("video", "frames-encoded-and-packets-sent", code: frame[14..]);
            return;
        }
        if (frame == "screen-share-started")
        {
            status.Text = "Screen is being shared with the approved phone. Select Stop sharing to end it.";
            Send("""{"v":1,"type":"screen-share-started"}""");
            ScreenSharingChanged?.Invoke(true);
            return;
        }
        if (frame == "screen-share-stopped")
        {
            status.Text = "Screen sharing stopped.";
            ScreenSharingChanged?.Invoke(false);
            Send("""{"v":1,"type":"screen-share-stopped"}""");
            return;
        }
        if (frame == "screen-share-unavailable")
        {
            status.Text = "Screen sharing was cancelled or could not start.";
            Send("""{"v":1,"type":"screen-share-unavailable"}""");
            return;
        }
        if (!frame.StartsWith("r:", StringComparison.Ordinal) && !frame.StartsWith("m:", StringComparison.Ordinal)) return;

        var payload = Encoding.UTF8.GetBytes(frame[2..]);
        InputCommand command = default;
        bool parsedCommand = InputCommand.TryParse(payload, out command);
        bool sleepCommand = frame[0] == 'r' && parsedCommand &&
            command.Kind == InputKind.Sleep;
        bool presentCommand = frame[0] == 'r' && parsedCommand &&
            command.Kind == InputKind.Presentation;
        var result = input.Receive(payload, motionOnly: frame[0] == 'm');
        if (presentCommand)
        {
            var presentation = PresentationController.LastStatus;
            Send(JsonSerializer.Serialize(new
            {
                v = 1,
                type = "present-result",
                requestId = command.RequestId,
                action = command.Value,
                status = result == InputResult.Accepted ? "accepted" : "rejected",
                running = presentation.Running,
                laser = presentationInput?.LaserEnabled ?? presentation.Laser,
                slide = presentation.Slide,
                error = presentation.Error
            }));
            return;
        }
        if (sleepCommand)
        {
            Send(JsonSerializer.Serialize(new
            {
                v = 1,
                type = "power-result",
                requestId = command.RequestId,
                status = result == InputResult.Accepted ? "accepted" : "rejected"
            }));
            if (result == InputResult.Accepted)
            {
                status.Text = "Sleep accepted. Windows is preparing to sleep; reconnect after waking the PC.";
                sleepStopTimer.Start();
            }
            else status.Text = "Windows could not accept the sleep request. Check that the PC is awake and unlocked.";
            return;
        }
        switch (result)
        {
            case InputResult.Pong:
                lastHeartbeat = Stopwatch.GetTimestamp();
                Send("""{"v":1,"type":"pong"}""");
                break;
            case InputResult.InputUnavailable:
                Send("""{"v":1,"type":"error","code":"input-unavailable"}""");
                break;
            case InputResult.Invalid or InputResult.RateLimited:
                Log("control", "input-rejected", code: result.ToString());
                Stop("Input stopped after an invalid message or rate limit.");
                break;
        }
    }

    private async Task AuthorizeAsync()
    {
        if (terminated || lease is not null || DateTimeOffset.UtcNow >= expires || File.Exists(pauseFile)) return;
        if (expectedCode is null || !string.Equals(confirmation.Text.Trim(), expectedCode, StringComparison.OrdinalIgnoreCase))
        {
            Stop("The connection code did not match. Reopen the remote pilot and pair again.");
            return;
        }
        if (phoneKey is null || phoneDeviceId is null || devices is null || pcCredential is null || remoteOrigin is null) return;
        try
        {
            trustedPhoneId ??= devices.Add("Remote phone", phoneKey, phoneDeviceId);
            if (trustedPhoneId is null) { Stop("Could not remember the approved phone."); return; }
            await Call<object>(HttpMethod.Post, remoteOrigin + "/v1/devices/phone", pcCredential,
                new { pcId = identity!.DeviceId, deviceId = phoneDeviceId, publicKey = phoneKey });
            Log("phone-identity", "registered");
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or CryptographicException or HttpRequestException)
        {
            Stop("The phone was not authorized on the RemoteLink service. " + error.Message);
            return;
        }
        OpenLease();
    }

    private string Transcript(string role, string nonce) =>
        $"remotelink-{role}-v1\n{roomId}\n{expectedCode}\n{nonce}";

    private void VerifyPhone(string json)
    {
        string nonce = challenge!;
        challenge = null;
        try
        {
            var proof = JsonSerializer.Deserialize<PhoneProof>(json, JsonSerializerOptions.Web);
            if (proof?.PublicKey is null || proof.Signature is null || proof.DeviceId is null ||
                !Regex.IsMatch(proof.DeviceId, "^[A-Fa-f0-9]{32}$") ||
                !PilotIdentity.Verify(proof.PublicKey, Transcript("phone", nonce), proof.Signature))
            {
                Stop("Phone identity verification failed.");
                return;
            }
            phoneKey = proof.PublicKey;
            phoneDeviceId = proof.DeviceId;
            trustedPhoneId = devices!.List().FirstOrDefault(device => device.Id == phoneDeviceId && device.PublicKey == phoneKey)?.Id;
            if (trustedPhoneId is null)
            {
                string localStorePath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "RemoteLink", "trusted-devices.dat");
                trustedPhoneId = new DeviceStore(localStorePath).List()
                    .FirstOrDefault(device => device.Id == phoneDeviceId && device.PublicKey == phoneKey)?.Id;
            }
            if (requestedConnectionId is not null && (phoneDeviceId != requestedPhoneId || trustedPhoneId is null))
            {
                Stop("The connecting phone is not the approved device that requested this session.");
                return;
            }
            verifiedChallenge = nonce;
            if (trustedPhoneId is not null) OpenLease();
            else
            {
                status.Text = "Enter the WebRTC connection code shown on your phone.";
                confirmation.Enabled = true;
                enable.Enabled = true;
            }
        }
        catch (JsonException) { Stop("Invalid phone identity proof."); }
    }

    private void OpenLease()
    {
        if (terminated || lease is not null || DateTimeOffset.UtcNow >= expires || File.Exists(pauseFile)) return;
        if (verifiedChallenge is null)
        {
            Stop("The phone did not complete the signed Windows identity check.");
            return;
        }
        string credential = pairing.CreateDeviceSession(trustedPhoneId!)!;
        lease = pairing.Connect(credential, null, out _) ?? throw new InvalidOperationException("Could not open input lease.");
        // Room invitations expire quickly; an authenticated control session has
        // its own bounded lifetime after the WebRTC channel is established.
        expires = DateTimeOffset.UtcNow.AddHours(8);
        var approved = lease;
        presentationInput?.Dispose();
        var presenter = new PresentationInput();
        presentationInput = presenter;
        authorizationValid = true;
        lastAuthorizationCheck = Stopwatch.GetTimestamp();
        input = new ControlInputSession(command => DateTimeOffset.UtcNow < expires && authorizationValid &&
            !File.Exists(pauseFile) && pairing.Apply(approved, () => presenter.TrySend(command)));
        lastHeartbeat = Stopwatch.GetTimestamp();
        enable.Enabled = false;
        revoke.Enabled = true;
        confirmation.Clear();
        confirmation.Enabled = false;
        link.Clear();
        status.Text = "Phone connected. Close this window to stop control.";
        Log("control", "connected");
        authorizationTimer ??= new System.Threading.Timer(
            async _ => await CheckAuthorizationAsync(),
            null,
            TimeSpan.Zero,
            TimeSpan.FromSeconds(2));
        Send(JsonSerializer.Serialize(new
        {
            v = 1,
            type = "ready",
            nonce = verifiedChallenge
        }));
        verifiedChallenge = null;
    }

    private async Task CheckAuthorizationAsync()
    {
        if (terminated || trustedPhoneId is null || pcCredential is null || remoteOrigin is null || identity is null)
            return;
        if (Interlocked.CompareExchange(ref authorizationCheckBusy, 1, 0) != 0) return;
        try
        {
            var revocations = await Call<Revocations>(HttpMethod.Get,
                remoteOrigin + "/v1/devices/pc/" + identity.DeviceId + "/revocations", pcCredential);
            if (revocations?.PhoneIds.Contains(trustedPhoneId, StringComparer.OrdinalIgnoreCase) == true)
            {
                StopOnUiThread("Phone access was revoked on the RemoteLink service.");
                return;
            }
            authorizationValid = true;
            lastAuthorizationCheck = Stopwatch.GetTimestamp();
        }
        catch (HttpRequestException error) when (error.StatusCode is
            System.Net.HttpStatusCode.Unauthorized or System.Net.HttpStatusCode.Forbidden or System.Net.HttpStatusCode.NotFound)
        {
            StopOnUiThread("The RemoteLink service no longer authorizes this phone.");
        }
        catch (Exception error) when (error is HttpRequestException or TaskCanceledException or IOException or InvalidOperationException)
        {
            // A short network interruption is tolerated; remote input fails
            // closed after 30 seconds without a successful authoritative check.
            if (Stopwatch.GetElapsedTime(lastAuthorizationCheck) >= TimeSpan.FromSeconds(30))
                StopOnUiThread("Could not confirm phone authorization. Remote control stopped.");
        }
        finally { Interlocked.Exchange(ref authorizationCheckBusy, 0); }
    }

    private void StopOnUiThread(string reason)
    {
        if (terminated) return;
        if (IsHandleCreated) BeginInvoke(() => Stop(reason));
        else Stop(reason);
    }

    private void Send(string message) => browser!.CoreWebView2.PostWebMessageAsString(message);

    private void Stop(string reason)
    {
        if (terminated) return;
        terminated = true;
        ScreenSharingChanged?.Invoke(false);
        watchdog.Stop();
        sleepStopTimer.Stop();
        pairing.Pause();
        if (lease is not null) pairing.Release(lease);
        lease = null;
        input = null;
        authorizationValid = false;
        authorizationTimer?.Dispose();
        authorizationTimer = null;
        verifiedChallenge = null;
        presentationInput?.Dispose();
        presentationInput = null;
        stopped.Cancel();
        presenceTimer?.Dispose();
        browser?.Dispose();
        Log("session", "stopped");
        enable.Enabled = false;
        revoke.Enabled = false;
        approve.Visible = decline.Visible = false;
        confirmation.Enabled = false;
        link.Clear();
        status.Text = reason;
    }

    private void SessionChanged(object sender, SessionSwitchEventArgs args)
    {
        if (args.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.SessionLogoff && IsHandleCreated)
            BeginInvoke(() => Stop("Windows locked. The remote session ended."));
    }

    private void PowerChanged(object sender, PowerModeChangedEventArgs args)
    {
        if (args.Mode == PowerModes.Suspend && IsHandleCreated)
            BeginInvoke(() => Stop("Windows is sleeping. The remote session ended."));
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        SystemEvents.SessionSwitch -= SessionChanged;
        SystemEvents.PowerModeChanged -= PowerChanged;
        Stop("Disconnected.");
        watchdog.Dispose();
        sleepStopTimer.Dispose();
        presenceTimer?.Dispose();
        authorizationTimer?.Dispose();
        http.Dispose();
        identity?.Dispose();
        stopped.Dispose();
        base.OnFormClosed(e);
    }

    private sealed record Room(string Id, string Invitation, string HostToken, DateTimeOffset Expires);
    private sealed record RoomStatus(string? Code);
    private sealed record ChallengeResponse(string Nonce);
    private sealed record CredentialResponse(string Credential);
    private sealed record PhoneProof(string DeviceId, string PublicKey, string Signature);
    private sealed record Revocations(string[] PhoneIds);
}

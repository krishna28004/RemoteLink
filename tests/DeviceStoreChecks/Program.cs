using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Text;
using System.Diagnostics;
using RemoteLink.Companion;
using RemoteLink.Companion.Input;

string path = Path.Combine(Path.GetTempPath(), "remotelink-devices-" + Guid.NewGuid().ToString("N") + ".dat");
try
{
    using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    using var wrongKey = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    var store = new DeviceStore(path);
    string id = store.Add("Test Phone", Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()))!;
    if (id.Length != 32) throw new Exception("Device ID missing.");
    string nonce = store.Challenge(id)!;
    byte[] message = Encoding.UTF8.GetBytes(id + ":" + nonce);
    string wrongSignature = Convert.ToBase64String(wrongKey.SignData(message, HashAlgorithmName.SHA256));
    if (store.Authenticate(id, nonce, wrongSignature)) throw new Exception("Wrong key was accepted.");
    if (store.Authenticate(id, nonce, Convert.ToBase64String(key.SignData(message, HashAlgorithmName.SHA256))))
        throw new Exception("Consumed challenge was reused.");
    nonce = store.Challenge(id)!;
    message = Encoding.UTF8.GetBytes(id + ":" + nonce);
    string signature = Convert.ToBase64String(key.SignData(message, HashAlgorithmName.SHA256));
    if (!store.Authenticate(id, nonce, signature)) throw new Exception("Valid signature was rejected.");
    byte[] encrypted = File.ReadAllBytes(path);
    if (Encoding.UTF8.GetString(encrypted).Contains(id, StringComparison.Ordinal))
        throw new Exception("Device registry was stored as plaintext.");
    var restarted = new DeviceStore(path);
    nonce = restarted.Challenge(id)!;
    signature = Convert.ToBase64String(key.SignData(Encoding.UTF8.GetBytes(id + ":" + nonce), HashAlgorithmName.SHA256));
    if (!restarted.Authenticate(id, nonce, signature)) throw new Exception("Device lost after restart.");
    if (!restarted.Revoke(id)) throw new Exception("Revoke failed.");
    if (new DeviceStore(path).Challenge(id) is not null) throw new Exception("Revoked device reconnected.");
    var pairing = new Pairing();
    var pending = pairing.Request(pairing.Open())!.Value;
    if (!pairing.Approve(pending.Confirmation)) throw new Exception("Approval failed.");
    string session = pairing.Poll(pending.Proof).Session!;
    pairing.AttachDeviceToCurrentSession(session, id);
    var lease = pairing.Connect(session, null, out _)!;
    pairing.RevokeDevice(id);
    if (pairing.IsApproved(session) || !lease.IsCancellationRequested)
        throw new Exception("Revoked device kept its active session.");
    pairing.Release(lease);
    pairing.Pause();
    if (pairing.CreateDeviceSession(id) is not null) throw new Exception("Paused PC accepted a session.");
    pairing.Resume();
    string resumed = pairing.CreateDeviceSession(id)!;
    if (!pairing.IsApproved(resumed)) throw new Exception("Resume did not restore access.");
    var oldLease = pairing.Connect(resumed, null, out _)!;
    string renewed = pairing.CreateDeviceSession(id)!;
    if (!oldLease.IsCancellationRequested) throw new Exception("Renewal left the old connection active.");
    var newLease = pairing.Connect(renewed, null, out bool duplicate);
    if (newLease is null || duplicate) throw new Exception("The old connection blocked the renewed session.");
    pairing.Release(oldLease);
    if (!pairing.IsApproved(renewed)) throw new Exception("The old connection revoked the renewed session.");
    pairing.Release(newLease);
    pairing.Pause();
    if (pairing.IsApproved(resumed)) throw new Exception("Pause left an active session.");
    if (new Pairing(startPaused: true).CreateDeviceSession(id) is not null)
        throw new Exception("Initial paused state accepted a session.");
    var httpPairing = new Pairing();
    string httpSession = httpPairing.CreateDeviceSession("test-phone")!;
    int sent = 0;
    using var fallback = new HttpsControlFallback(httpPairing, _ => { }, _ => { sent++; return true; });
    if (!fallback.Start(httpSession)) throw new Exception("Approved HTTPS control could not start.");
    if (fallback.Receive("wrong-session", """{"v":1,"type":"click","button":"left"}"""u8.ToArray()) is not null)
        throw new Exception("Wrong session controlled the fallback.");
    if (fallback.Receive(httpSession, """{"v":1,"type":"unknown"}"""u8.ToArray()) != InputResult.Invalid)
        throw new Exception("Malformed HTTPS input was accepted.");
    if (fallback.Receive(httpSession, """{"v":1,"type":"move","dx":3,"dy":-2}"""u8.ToArray()) != InputResult.Accepted)
        throw new Exception("Valid HTTPS movement did not use the authorized input pipeline.");
    if (httpPairing.Connect(httpSession, null, out bool alreadyConnected) is not null || !alreadyConnected)
        throw new Exception("WebSocket and HTTPS fallback both acquired input leases.");
    httpPairing.Revoke();
    if (fallback.Receive(httpSession, """{"v":1,"type":"click","button":"left"}"""u8.ToArray()) is not null)
        throw new Exception("Revoked phone retained HTTPS input access.");
    string renewedHttpSession = httpPairing.CreateDeviceSession("test-phone")!;
    if (!fallback.Start(renewedHttpSession)) throw new Exception("Revoked HTTPS lease blocked a fresh session.");
    fallback.Stop(renewedHttpSession);
    if (fallback.Receive(renewedHttpSession, """{"v":1,"type":"click","button":"left"}"""u8.ToArray()) is not null)
        throw new Exception("Disconnected HTTPS control still accepted input.");
    var slides = new List<string>();
    var presentation = new ControlInputSession(command =>
    {
        slides.Add(command.Value);
        return true;
    });
    byte[] next = """{"v":1,"type":"present","action":"next","requestId":"11111111111111111111111111111111"}"""u8.ToArray();
    if (presentation.Receive(next, motionOnly: true) != InputResult.Invalid ||
        presentation.Receive(next) != InputResult.Accepted ||
        presentation.Receive(next) != InputResult.Accepted ||
        !slides.SequenceEqual(["next"]))
        throw new Exception("Presentation command was replayed, misrouted, or mapped incorrectly.");
    var laser = new ControlInputSession(command => command.Kind == InputKind.Presentation);
    byte[] enableLaser = """{"v":1,"type":"present","action":"laser-on","requestId":"22222222222222222222222222222222"}"""u8.ToArray();
    byte[] off = """{"v":1,"type":"present","action":"laser-off","requestId":"33333333333333333333333333333333"}"""u8.ToArray();
    byte[] aim = """{"v":1,"type":"laser-position","x":0,"y":1000}"""u8.ToArray();
    byte[] invalidAim = """{"v":1,"type":"laser-position","x":1001,"y":500}"""u8.ToArray();
    if (laser.Receive(enableLaser, motionOnly: true) != InputResult.Invalid ||
        laser.Receive(enableLaser) != InputResult.Accepted ||
        laser.Receive(aim, motionOnly: true) != InputResult.Ignored ||
        laser.Receive(invalidAim, motionOnly: true) != InputResult.Invalid ||
        laser.Receive(off) != InputResult.Accepted)
        throw new InvalidOperationException("Laser control did not enforce reliable toggling and bounded aiming.");

    var moves = new List<(int X, int Y)>();
    var motion = new ControlInputSession(command =>
    {
        if (command.Kind == InputKind.Move) moves.Add((command.X, command.Y));
        return true;
    });
    byte[] move2 = """{"v":1,"type":"move","dx":2,"dy":0,"seq":2}"""u8.ToArray();
    byte[] move1 = """{"v":1,"type":"move","dx":1,"dy":0,"seq":1}"""u8.ToArray();
    byte[] move3 = """{"v":1,"type":"move","dx":3,"dy":0,"seq":3}"""u8.ToArray();
    if (motion.Receive(move2, motionOnly: true) != InputResult.Accepted ||
        motion.Receive(move1, motionOnly: true) != InputResult.Ignored ||
        motion.Receive(move3, motionOnly: true) != InputResult.Accepted ||
        motion.Receive("""{"v":1,"type":"move","dx":1,"dy":0,"x":1}"""u8.ToArray(), motionOnly: true) != InputResult.Invalid ||
        !moves.SequenceEqual([(2, 0), (3, 0)]))
        throw new InvalidOperationException("Motion sequencing did not reject a stale pointer packet.");
    Console.WriteLine("PASS: stale pointer packets are dropped without closing control.");

    var burst = new ControlInputSession(_ => true);
    byte[] burstMove = """{"v":1,"type":"move","dx":1,"dy":0}"""u8.ToArray();
    for (var i = 0; i < 240; i++)
    {
        if (burst.Receive(burstMove, motionOnly: true) != InputResult.Accepted)
            throw new InvalidOperationException("Motion burst was rejected too early.");
    }
    if (burst.Receive(burstMove, motionOnly: true) != InputResult.Ignored)
        throw new InvalidOperationException("Excess optional motion should be dropped, not terminate the session.");
    Console.WriteLine("PASS: excess optional motion is dropped without terminating control.");

    Console.WriteLine("PASS: presentation mapping, foreground policy, ordered-only toggles, bounded laser positions and duplicate prevention.");

    if (OperatingSystem.IsWindows())
    {
        string identityPath = path + ".lan";
        try
        {
            var firstAddress = IPAddress.Parse("192.168.27.20");
            var nextAddress = IPAddress.Parse("192.168.27.21");
            using var first = LanTlsIdentity.Open(firstAddress, identityPath);
            using var second = LanTlsIdentity.Open(nextAddress, identityPath);
            if (!first.PublicCertificate.AsSpan().SequenceEqual(second.PublicCertificate))
                throw new Exception("Changing the LAN address replaced the trust anchor.");
            using var authority = X509CertificateLoader.LoadCertificate(first.PublicCertificate);
            if (authority.HasPrivateKey) throw new Exception("The QR trust anchor included its private key.");
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            using var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            Task serve = Task.Run(async () =>
            {
                using var incoming = await listener.AcceptTcpClientAsync(deadline.Token);
                using var stream = new SslStream(incoming.GetStream());
                await stream.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
                {
                    ServerCertificate = second.Server,
                }, deadline.Token);
                await stream.WriteAsync(new byte[] { 42 }, deadline.Token);
            });
            using var outgoing = new TcpClient();
            await outgoing.ConnectAsync(IPAddress.Loopback, ((IPEndPoint)listener.LocalEndpoint).Port, deadline.Token);
            using var clientTls = new SslStream(outgoing.GetStream());
            var trust = new X509ChainPolicy { TrustMode = X509ChainTrustMode.CustomRootTrust, RevocationMode = X509RevocationMode.NoCheck };
            trust.CustomTrustStore.Add(authority);
            await clientTls.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = nextAddress.ToString(),
                CertificateChainPolicy = trust,
            }, deadline.Token);
            var received = new byte[1];
            await clientTls.ReadExactlyAsync(received, deadline.Token);
            await serve;
            if (received[0] != 42) throw new Exception("Managed LAN TLS did not transport data.");
            Console.WriteLine("PASS: managed Windows TLS handshake under the saved QR trust anchor after an IP change.");
        }
        finally { File.Delete(identityPath); }
    }
    Console.WriteLine("PASS: DPAPI store, signed challenges, replay rejection, restart, revocation, session replacement, pause/resume, authenticated HTTPS control and duplicate-lease rejection.");
    if (args is ["--companion", var companion])
        await CheckManagedStartup(companion, path + ".startup");
}
finally
{
    if (File.Exists(path)) File.Delete(path);
    if (File.Exists(path + ".tmp")) File.Delete(path + ".tmp");
}

static async Task CheckManagedStartup(string companion, string identityPath)
{
    if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("Managed LAN TLS uses Windows DPAPI.");
    var address = Dns.GetHostAddresses(Dns.GetHostName()).First(ip =>
    {
        var b = ip.GetAddressBytes();
        return b.Length == 4 && (b[0] == 10 || b[0] == 172 && b[1] is >= 16 and <= 31 || b[0] == 192 && b[1] == 168);
    });
    int port;
    using (var reserve = new TcpListener(address, 0))
    {
        reserve.Start();
        port = ((IPEndPoint)reserve.LocalEndpoint).Port;
    }
    using var identity = LanTlsIdentity.Open(address, identityPath);
    using var authority = X509CertificateLoader.LoadCertificate(identity.PublicCertificate);
    var policy = new X509ChainPolicy { TrustMode = X509ChainTrustMode.CustomRootTrust, RevocationMode = X509RevocationMode.NoCheck };
    policy.CustomTrustStore.Add(authority);
    using var handler = new SocketsHttpHandler { UseProxy = false,
        SslOptions = new SslClientAuthenticationOptions { CertificateChainPolicy = policy } };
    using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(2) };
    var start = new ProcessStartInfo("dotnet") { UseShellExecute = false, CreateNoWindow = true,
        RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true };
    start.ArgumentList.Add(Path.GetFullPath(companion));
    start.Environment["RemoteLink__Address"] = address.ToString();
    start.Environment["RemoteLink__Port"] = port.ToString();
    start.Environment["RemoteLink__ManagedLanTls"] = "true";
    start.Environment["RemoteLink__ExitWhenControlInputCloses"] = "true";
    start.Environment["RemoteLink__ManagedLanIdentityPath"] = identityPath;
    start.Environment["RemoteLink__Certificate"] = identityPath + ".obsolete.pfx";
    start.Environment.Remove("RemoteLink__CloudflareHost");
    start.Environment.Remove("RemoteLink__TailscaleHost");
    start.Environment.Remove("RemoteLink__AllowInsecureLan");
    using var process = Process.Start(start)!;
    try
    {
        for (int attempt = 0; attempt < 60; attempt++)
        {
            if (process.HasExited) throw new Exception("Managed TLS companion startup failed.");
            try
            {
                string health = await client.GetStringAsync($"https://{address}:{port}/health");
                if (!health.Contains("ready", StringComparison.Ordinal)) throw new Exception("Companion is not ready.");
                Console.WriteLine("PASS: real companion starts managed HTTPS with obsolete PFX configuration and validates against the persisted public trust anchor.");
                using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(15));
                async Task<string> ReadPrefix(string prefix)
                {
                    while (await process.StandardOutput.ReadLineAsync(deadline.Token) is { } line)
                        if (line.StartsWith(prefix, StringComparison.Ordinal)) return line[prefix.Length..];
                    throw new Exception("Companion closed before the requested response.");
                }
                await ReadPrefix("Controller: ");
                await process.StandardInput.WriteLineAsync("status");
                await process.StandardInput.FlushAsync();
                var restored = await ReadPrefix("Controller: ");
                if (restored != $"https://{address}:{port}") throw new Exception("Readiness response used a different origin.");
                await process.StandardInput.WriteLineAsync("pair");
                await process.StandardInput.FlushAsync();
                var link = await ReadPrefix("Pairing link: ");
                if (!Uri.TryCreate(link, UriKind.Absolute, out var invitation) || invitation.Scheme != "https" ||
                    invitation.Host != address.ToString() || !invitation.Fragment.Contains("pair=", StringComparison.Ordinal) ||
                    !invitation.Fragment.Contains("&ca=", StringComparison.Ordinal))
                    throw new Exception("Companion did not return a secure certificate-pinned pairing invitation.");
                Console.WriteLine("PASS: readiness replay and secure pairing reply over the actual tray command pipe.");
                process.StandardInput.Close();
                await process.WaitForExitAsync(deadline.Token);
                if (process.ExitCode != 0) throw new Exception("Companion did not stop cleanly with its control owner.");
                Console.WriteLine("PASS: companion exits when its tray control pipe closes.");
                return;
            }
            catch (Exception error) when (error is HttpRequestException or TaskCanceledException)
            { await Task.Delay(250); }
        }
        throw new Exception("Managed TLS companion did not become ready.");
    }
    finally
    {
        if (!process.HasExited) process.Kill(entireProcessTree: true);
        await process.WaitForExitAsync();
        File.Delete(identityPath);
    }
}

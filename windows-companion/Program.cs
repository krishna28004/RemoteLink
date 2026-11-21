using System.Net;
using System.Security.Cryptography.X509Certificates;
using Microsoft.AspNetCore.RateLimiting;
using RemoteLink.Companion;
using RemoteLink.Companion.Input;

var builder = WebApplication.CreateBuilder(new WebApplicationOptions
{
    Args = args,
    ContentRootPath = AppContext.BaseDirectory
});
builder.Logging.ClearProviders();
builder.Logging.AddSimpleConsole(options =>
{
    options.SingleLine = true;
    options.TimestampFormat = "HH:mm:ss ";
});
builder.Logging.SetMinimumLevel(LogLevel.Warning);
var settings = builder.Configuration.GetSection("RemoteLink");
int port = settings.GetValue("Port", 5078);
if (port is < 1024 or > 65535)
    throw new InvalidOperationException("RemoteLink:Port must be between 1024 and 65535.");

if (!IPAddress.TryParse(settings["Address"] ?? "127.0.0.1", out var address) ||
    address.AddressFamily != System.Net.Sockets.AddressFamily.InterNetwork)
    throw new InvalidOperationException("RemoteLink:Address requires an explicit IPv4 address.");

bool local = IPAddress.IsLoopback(address);
string? tailscaleHost = settings["TailscaleHost"];
bool tailscale = !string.IsNullOrWhiteSpace(tailscaleHost);
string? cloudflareHost = settings["CloudflareHost"];
bool cloudflareQuickTunnel = !string.IsNullOrWhiteSpace(cloudflareHost);
if (tailscale && cloudflareQuickTunnel)
    throw new InvalidOperationException("Choose only one external tunnel mode.");
if (tailscale && (!IPAddress.Loopback.Equals(address) ||
    Uri.CheckHostName(tailscaleHost) != UriHostNameType.Dns ||
    !tailscaleHost!.EndsWith(".ts.net", StringComparison.OrdinalIgnoreCase)))
    throw new InvalidOperationException("Tailscale Serve requires a loopback listener and the laptop's exact .ts.net hostname.");
if (cloudflareQuickTunnel && (!local || Uri.CheckHostName(cloudflareHost) != UriHostNameType.Dns ||
    !cloudflareHost!.EndsWith(".trycloudflare.com", StringComparison.OrdinalIgnoreCase)))
    throw new InvalidOperationException("Cloudflare Quick Tunnel mode requires a loopback listener and the exact temporary .trycloudflare.com hostname.");
int tailscalePort = settings.GetValue("TailscaleHttpsPort", 8443);
if (tailscale && tailscalePort is < 1 or > 65535)
    throw new InvalidOperationException("Invalid Tailscale HTTPS port.");
bool allowInsecureLan = settings.GetValue("AllowInsecureLan", false);
bool localTls = !local && !allowInsecureLan;
bool https = localTls || tailscale || cloudflareQuickTunnel;
string? certificate = settings["Certificate"];
string? hostname = settings["Hostname"];
bool managedLanTls = localTls && settings.GetValue("ManagedLanTls", false);
if (managedLanTls) hostname = address.ToString();
if (!local && (!IsPrivateAddress(address) ||
    (https && ((!managedLanTls && string.IsNullOrWhiteSpace(certificate)) || hostname is null ||
    Uri.CheckHostName(hostname) == UriHostNameType.Unknown || hostname.Contains(':')))))
    throw new InvalidOperationException("LAN mode requires a private IPv4 address and, unless temporary HTTP test mode is enabled, a TLS certificate and matching DNS name or IPv4 address.");
if (localTls && !managedLanTls)
{
    using var identity = X509CertificateLoader.LoadPkcs12FromFile(certificate!, settings["CertificatePassword"]);
    var names = identity.Extensions.OfType<X509SubjectAlternativeNameExtension>().FirstOrDefault();
    bool nameMatches = IPAddress.TryParse(hostname, out var expectedIp)
        ? names?.EnumerateIPAddresses().Any(ip => ip.Equals(expectedIp)) == true
        : names?.EnumerateDnsNames().Any(name => string.Equals(name, hostname, StringComparison.OrdinalIgnoreCase)) == true;
    if (!identity.HasPrivateKey || DateTime.UtcNow < identity.NotBefore.ToUniversalTime() ||
        DateTime.UtcNow > identity.NotAfter.ToUniversalTime() || !nameMatches)
        throw new InvalidOperationException("LAN certificate must have a private key, be valid now, and match the configured host name or IP address.");
}

string? pairingTrustAnchor = null;
using var managedIdentity = managedLanTls && OperatingSystem.IsWindows()
    ? LanTlsIdentity.Open(address, settings["ManagedLanIdentityPath"] ?? Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RemoteLink", "lan-identity.dpapi"))
    : null;
if (managedLanTls && managedIdentity is null)
    throw new PlatformNotSupportedException("Managed LAN TLS requires Windows DPAPI.");
if (managedIdentity is not null)
    pairingTrustAnchor = Convert.ToBase64String(managedIdentity.PublicCertificate).TrimEnd('=').Replace('+', '-').Replace('/', '_');
if (localTls && !managedLanTls)
{
    string publicCa = Path.Combine(Path.GetDirectoryName(certificate!)!, "remotelink-test-ca.cer");
    if (File.Exists(publicCa))
    {
        using var authority = X509CertificateLoader.LoadCertificateFromFile(publicCa);
        bool isCertificateAuthority = authority.Extensions.OfType<X509BasicConstraintsExtension>()
            .Any(extension => extension.CertificateAuthority);
        if (!isCertificateAuthority || authority.SubjectName.RawData.AsSpan().SequenceEqual(authority.IssuerName.RawData) == false ||
            DateTime.UtcNow < authority.NotBefore.ToUniversalTime() || DateTime.UtcNow > authority.NotAfter.ToUniversalTime())
            throw new InvalidOperationException("The pairing CA certificate is invalid or expired.");
        pairingTrustAnchor = Convert.ToBase64String(authority.RawData).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }
}

var origin = cloudflareQuickTunnel
    ? new UriBuilder("https", cloudflareHost!).Uri
    : tailscale
    ? new UriBuilder("https", tailscaleHost!, tailscalePort).Uri
    : new UriBuilder(https ? "https" : "http", localTls ? hostname! : address.ToString(), port).Uri;
string url = origin.GetLeftPart(UriPartial.Authority);
builder.WebHost.ConfigureKestrel(options =>
{
    options.AddServerHeader = false;
    options.Limits.MaxRequestBodySize = 4096;
    options.Listen(address, port, endpoint =>
    {
        if (managedIdentity is not null)
            endpoint.UseHttps(managedIdentity.Server);
        else if (localTls)
            endpoint.UseHttps(certificate!, settings["CertificatePassword"]);
    });
});
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = 429;
    options.AddFixedWindowLimiter("pair", rule =>
    {
        rule.Window = TimeSpan.FromMinutes(1);
        rule.PermitLimit = 12;
        rule.QueueLimit = 0;
    });
});

var app = builder.Build();
string pauseMarker = settings["PauseMarkerPath"] ?? Path.Combine(
    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RemoteLink", "control-paused");
var pairing = new Pairing(File.Exists(pauseMarker));
var devices = new DeviceStore(settings["DeviceStorePath"]);
using var httpsFallback = new HttpsControlFallback(pairing, Console.WriteLine);
const string pendingCookie = "remotelink_pending";
const string sessionCookie = "remotelink_session";

app.Use(async (context, next) =>
{
    // Log only the stage reached, never the pairing cookie or one-use socket ticket.
    // This distinguishes a failed browser/TLS upgrade from an endpoint rejection.
    if (string.Equals(context.Request.Path.Value, "/ws/v1/control", StringComparison.OrdinalIgnoreCase))
        Console.WriteLine("Control handshake: WebSocket " +
            (HttpMethods.IsConnect(context.Request.Method) ? "CONNECT" :
                HttpMethods.IsGet(context.Request.Method) ? "GET" : "other method") +
            " reached the companion HTTP pipeline.");
    bool trustedCloudflareRequest = !cloudflareQuickTunnel ||
        IPAddress.IsLoopback(context.Connection.RemoteIpAddress ?? IPAddress.None) &&
        string.Equals(context.Request.Headers["X-Forwarded-Proto"], "https", StringComparison.Ordinal) &&
        !string.IsNullOrWhiteSpace(context.Request.Headers["CF-Ray"]) &&
        !string.IsNullOrWhiteSpace(context.Request.Headers["CF-Connecting-IP"]);
    if (!trustedCloudflareRequest ||
        !string.Equals(context.Request.Host.Host, origin.Host, StringComparison.OrdinalIgnoreCase) ||
        (context.Request.Host.Port ?? (https ? 443 : 80)) != origin.Port ||
        (tailscale && (!string.Equals(context.Request.Headers["X-Forwarded-Proto"], "https", StringComparison.Ordinal) ||
            context.Request.Headers.ContainsKey("Tailscale-Funnel-Request"))))
    {
        if (string.Equals(context.Request.Path.Value, "/ws/v1/control", StringComparison.OrdinalIgnoreCase))
            Console.WriteLine("Control error: WebSocket request used a different host or port than the controller address.");
        context.Response.StatusCode = 400;
        return;
    }
    context.Response.Headers.CacheControl = "no-store";
    context.Response.Headers.ContentSecurityPolicy =
        "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'; object-src 'none'; connect-src 'self' " +
        (https ? "wss" : "ws") + "://" + origin.Authority;
    context.Response.Headers.XContentTypeOptions = "nosniff";
    context.Response.Headers["Referrer-Policy"] = "no-referrer";
    await next(context);
});
app.UseWebSockets();
app.UseDefaultFiles();
app.UseStaticFiles();
app.UseRateLimiter();

app.MapGet("/health", () => Results.Json(new { status = "ready", protocol = 1 }));
app.MapGet("/api/v1/session", (HttpContext context) =>
    pairing.IsApproved(SessionCredential(context)) ? Results.NoContent() : Results.Unauthorized());

app.MapPost("/api/v1/pair", async (HttpContext context) =>
{
    if (!OriginMatches(context))
        return Results.StatusCode(403);
    if (!context.Request.HasJsonContentType())
        return Results.StatusCode(415);
    PairRequest? request;
    try
    {
        request = await context.Request.ReadFromJsonAsync<PairRequest>(context.RequestAborted);
    }
    catch (System.Text.Json.JsonException)
    {
        return Results.BadRequest();
    }

    if (request?.Invitation is null || pairing.Request(request.Invitation) is not { } pending)
        return Results.BadRequest(new { state = "invalid-invitation" });
    context.Response.Cookies.Append(pendingCookie, pending.Proof, Cookie(TimeSpan.FromMinutes(2)));
    Console.WriteLine($"Pairing request {pending.Confirmation}. Compare the phone code, then run approve {pending.Confirmation}.");
    return Results.Ok(new { state = "pending", confirmation = pending.Confirmation });
}).RequireRateLimiting("pair");

app.MapPost("/api/v1/pair/status", (HttpContext context) =>
{
    if (!OriginMatches(context))
        return Results.StatusCode(403);
    var result = pairing.Poll(context.Request.Cookies[pendingCookie]);
    if (result.State != "pending")
        context.Response.Cookies.Delete(pendingCookie, Cookie(null));
    if (result.Session is not null)
        context.Response.Cookies.Append(sessionCookie, result.Session, Cookie(TimeSpan.FromHours(8)));
    return Results.Ok(new { state = result.State, session = result.Session });
});

app.MapPost("/api/v1/device/register", async (HttpContext context) =>
{
    if (!https || !OriginMatches(context)) return Results.StatusCode(403);
    if (!pairing.IsApproved(SessionCredential(context))) return Results.Unauthorized();
    if (!context.Request.HasJsonContentType()) return Results.StatusCode(415);
    DeviceRegistration? registration;
    try { registration = await context.Request.ReadFromJsonAsync<DeviceRegistration>(context.RequestAborted); }
    catch (System.Text.Json.JsonException) { return Results.BadRequest(); }
    string? id = devices.Add(registration?.Name ?? "Phone", registration?.PublicKey);
    if (id is null) return Results.BadRequest();
    pairing.AttachDeviceToCurrentSession(SessionCredential(context)!, id);
    return Results.Ok(new { id });
}).RequireRateLimiting("pair");

app.MapPost("/api/v1/device/challenge", async (HttpContext context) =>
{
    if (!https || !OriginMatches(context)) return Results.StatusCode(403);
    if (!context.Request.HasJsonContentType()) return Results.StatusCode(415);
    DeviceChallenge? request;
    try { request = await context.Request.ReadFromJsonAsync<DeviceChallenge>(context.RequestAborted); }
    catch (System.Text.Json.JsonException) { return Results.BadRequest(); }
    string? nonce = devices.Challenge(request?.Id);
    return nonce is null ? Results.Unauthorized() : Results.Ok(new { nonce });
}).RequireRateLimiting("pair");

app.MapPost("/api/v1/device/session", async (HttpContext context) =>
{
    if (!https || !OriginMatches(context)) return Results.StatusCode(403);
    if (!context.Request.HasJsonContentType()) return Results.StatusCode(415);
    DeviceLogin? login;
    try { login = await context.Request.ReadFromJsonAsync<DeviceLogin>(context.RequestAborted); }
    catch (System.Text.Json.JsonException) { return Results.BadRequest(); }
    if (login is null || !devices.Authenticate(login.Id, login.Nonce, login.Signature)) return Results.Unauthorized();
    string? session = pairing.CreateDeviceSession(login.Id!);
    if (session is null) return Results.StatusCode(423);
    context.Response.Cookies.Append(sessionCookie, session, Cookie(TimeSpan.FromHours(8)));
    return Results.Ok(new { session });
}).RequireRateLimiting("pair");

app.MapPost("/api/v1/control-ticket", (HttpContext context) =>
{
    if (!OriginMatches(context)) return Results.StatusCode(403);
    string? ticket = pairing.IssueControlTicket(SessionCredential(context));
    return ticket is null ? Results.Unauthorized() : Results.Ok(new { ticket });
});
app.MapPost("/api/v1/control-diagnostic", (HttpContext context) =>
{
    if (!OriginMatches(context)) return Results.StatusCode(403);
    if (!pairing.IsApproved(SessionCredential(context))) return Results.Unauthorized();
    Console.WriteLine("Control diagnostic: Phone reached HTTPS, but its WebSocket failed before the control endpoint accepted it. Check Android certificate trust and network filtering.");
    return Results.NoContent();
}).RequireRateLimiting("pair");
app.MapPost("/api/v1/control-http/start", (HttpContext context) =>
{
    if (!https || !OriginMatches(context)) return Results.StatusCode(403);
    string? credential = SessionCredential(context);
    if (!pairing.IsApproved(credential)) return Results.Unauthorized();
    return httpsFallback.Start(credential) ? Results.NoContent() : Results.StatusCode(409);
}).RequireRateLimiting("pair");
app.MapPost("/api/v1/control-http/input", async (HttpContext context) =>
{
    if (!https || !OriginMatches(context)) return Results.StatusCode(403);
    string? credential = SessionCredential(context);
    if (!pairing.IsApproved(credential)) return Results.Unauthorized();
    if (!context.Request.HasJsonContentType()) return Results.StatusCode(415);
    using var buffer = new MemoryStream();
    await context.Request.Body.CopyToAsync(buffer, context.RequestAborted);
    var processing = System.Diagnostics.Stopwatch.StartNew();
    var inputResult = httpsFallback.Receive(credential, buffer.ToArray());
    processing.Stop();
    context.Response.Headers["Server-Timing"] =
        "input;dur=" + processing.Elapsed.TotalMilliseconds.ToString("F2", System.Globalization.CultureInfo.InvariantCulture);
    return inputResult switch
    {
        InputResult.Accepted or InputResult.Pong => Results.NoContent(),
        InputResult.InputUnavailable => Results.StatusCode(423),
        InputResult.Invalid => Results.BadRequest(),
        InputResult.RateLimited => Results.StatusCode(429),
        _ => Results.Unauthorized()
    };
});
app.MapPost("/api/v1/control-http/stop", (HttpContext context) =>
{
    if (!https || !OriginMatches(context)) return Results.StatusCode(403);
    if (!pairing.IsApproved(SessionCredential(context))) return Results.Unauthorized();
    httpsFallback.Stop(SessionCredential(context));
    return Results.NoContent();
});
// Chrome can negotiate WebSockets over HTTP/2, which uses CONNECT instead of GET.
// Restrict this endpoint to the two WebSocket methods; both still require a
// valid browser session, one-use ticket, and the existing input lease.
app.MapMethods("/ws/v1/control", ["GET", "CONNECT"], async (HttpContext context) =>
{
    if (!OriginMatches(context))
    {
        Console.WriteLine("Control error: The browser opened the controller from a different address. Open the exact link shown by Pair Device.");
        context.Response.StatusCode = 403;
        return;
    }
    if (!context.WebSockets.IsWebSocketRequest)
    {
        Console.WriteLine("Control error: The browser connection did not upgrade to WebSocket. Open the pairing link directly in your phone browser.");
        context.Response.StatusCode = 400;
        return;
    }
    string? ticket = context.Request.Headers.SecWebSocketProtocol.ToString()
        .Split(',', StringSplitOptions.TrimEntries)
        .FirstOrDefault(value => value.StartsWith("ticket.", StringComparison.Ordinal))?[7..];
    string? browserSession = context.Request.Cookies[sessionCookie];
    if (!pairing.IsApproved(browserSession))
    {
        Console.WriteLine("Control error: WebSocket request has no approved browser session cookie.");
        context.Response.StatusCode = 401;
        return;
    }
    if (ticket is null)
    {
        Console.WriteLine("Control error: WebSocket request has no one-use upgrade ticket.");
        context.Response.StatusCode = 401;
        return;
    }
    var lease = pairing.Connect(browserSession, ticket, out bool duplicate);
    if (lease is null)
    {
        Console.WriteLine(duplicate
            ? "Control error: Another RemoteLink tab or device is still connected. Close it and retry."
            : "Control error: The one-use WebSocket ticket expired or was already used.");
        context.Response.StatusCode = duplicate ? 409 : 401;
        return;
    }
    Console.WriteLine("Phone connected.");
    try { await ControlChannel.Run(context, pairing, lease); }
    finally { Console.WriteLine("Phone disconnected."); }
});

app.Lifetime.ApplicationStarted.Register(() =>
{
    if (allowInsecureLan)
        Console.WriteLine("WARNING: temporary unencrypted LAN test mode. Use only on a trusted private Wi-Fi network.");
    if (cloudflareQuickTunnel)
        Console.WriteLine("WARNING: temporary public Cloudflare tunnel. Keep the pairing link private; the PC must stay awake and online.");
    Console.WriteLine($"Controller: {url}");
    if (pairing.Paused) Console.WriteLine("Control paused.");
    Console.WriteLine("Commands: pair, approve <code>, deny <code>, revoke, quit");
    new Thread(ReadCommands) { IsBackground = true, Name = "Local approval console" }.Start();
});
app.Run();

string? SessionCredential(HttpContext context)
{
    string authorization = context.Request.Headers.Authorization.ToString();
    return authorization.StartsWith("Bearer ", StringComparison.Ordinal)
        ? authorization[7..] : context.Request.Cookies[sessionCookie];
}
bool OriginMatches(HttpContext context) =>
    string.Equals(context.Request.Headers.Origin.ToString(), url, StringComparison.Ordinal);

CookieOptions Cookie(TimeSpan? lifetime) => new()
{
    HttpOnly = true,
    Secure = https,
    SameSite = SameSiteMode.Strict,
    Path = "/",
    MaxAge = lifetime
};

void ReadCommands()
{
    while (Console.ReadLine() is { } line)
    {
        string[] parts = line.Split(' ', 2, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (parts.Length == 0)
            continue;
        switch (parts[0].ToLowerInvariant())
        {
            case "status":
                Console.WriteLine($"Controller: {url}");
                break;
            case "pair":
                string ca = pairingTrustAnchor is null ? string.Empty : $"&ca={pairingTrustAnchor}";
                Console.WriteLine($"Pairing link: {url}/#pair={pairing.Open()}{ca}");
                break;
            case "approve" when parts.Length == 2:
                Console.WriteLine(pairing.Approve(parts[1]) ? "Phone approved." : "No matching pending request.");
                break;
            case "deny" when parts.Length == 2:
                Console.WriteLine(pairing.Deny(parts[1]) ? "Pairing denied." : "No matching pending request.");
                break;
            case "revoke":
                pairing.Revoke();
                Console.WriteLine("Access revoked.");
                break;
            case "pause":
                try
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(pauseMarker)!);
                    File.WriteAllText(pauseMarker, "paused");
                    pairing.Pause();
                    Console.WriteLine("Control paused.");
                }
                catch (IOException) { Console.WriteLine("Could not save the paused state."); }
                catch (UnauthorizedAccessException) { Console.WriteLine("Could not save the paused state."); }
                break;
            case "resume":
                try
                {
                    if (File.Exists(pauseMarker)) File.Delete(pauseMarker);
                    pairing.Resume();
                    Console.WriteLine("Control resumed.");
                }
                catch (IOException) { Console.WriteLine("Could not clear the paused state."); }
                catch (UnauthorizedAccessException) { Console.WriteLine("Could not clear the paused state."); }
                break;
            case "devices":
                foreach (var device in devices.List())
                    Console.WriteLine($"Device: {device.Id} {device.Name} | last seen {device.LastSeen:u}");
                Console.WriteLine("Device list complete.");
                break;
            case "revoke-device" when parts.Length == 2:
                if (devices.Revoke(parts[1]))
                {
                    pairing.RevokeDevice(parts[1]);
                    Console.WriteLine($"Device revoked: {parts[1]}");
                }
                else Console.WriteLine("No matching device.");
                break;
            case "quit":
                app.Lifetime.StopApplication();
                return;
            default:
                Console.WriteLine("Commands: pair, approve <code>, deny <code>, revoke, quit");
                break;
        }
    }
    if (settings.GetValue("ExitWhenControlInputCloses", false))
        app.Lifetime.StopApplication();
}

static bool IsPrivateAddress(IPAddress value)
{
    byte[] octets = value.GetAddressBytes();
    return octets[0] == 10 || octets[0] == 172 && octets[1] is >= 16 and <= 31 ||
        octets[0] == 192 && octets[1] == 168;
}

internal sealed record PairRequest(string? Invitation);
internal sealed record DeviceRegistration(string? Name, string? PublicKey);
internal sealed record DeviceChallenge(string? Id);
internal sealed record DeviceLogin(string? Id, string? Nonce, string? Signature);

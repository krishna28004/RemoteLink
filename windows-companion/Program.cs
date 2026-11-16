using System.Net;
using Microsoft.AspNetCore.RateLimiting;
using RemoteLink.Companion;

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
bool allowInsecureLan = settings.GetValue("AllowInsecureLan", false);
bool https = !local && !allowInsecureLan;
string? certificate = settings["Certificate"];
string? hostname = settings["Hostname"];
if (!local && (!IsPrivateAddress(address) ||
    (https && (string.IsNullOrWhiteSpace(certificate) || hostname is null ||
    Uri.CheckHostName(hostname) == UriHostNameType.Unknown || hostname.Contains(':')))))
    throw new InvalidOperationException("LAN mode requires a private IPv4 address and, unless temporary HTTP test mode is enabled, a TLS certificate and matching DNS name or IPv4 address.");

var origin = new UriBuilder(https ? "https" : "http", local ? address.ToString() : https ? hostname! : address.ToString(), port).Uri;
string url = origin.GetLeftPart(UriPartial.Authority);
builder.WebHost.ConfigureKestrel(options =>
{
    options.AddServerHeader = false;
    options.Limits.MaxRequestBodySize = 4096;
    options.Listen(address, port, endpoint =>
    {
        if (https)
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
var pairing = new Pairing();
const string pendingCookie = "remotelink_pending";
const string sessionCookie = "remotelink_session";

app.Use(async (context, next) =>
{
    if (!string.Equals(context.Request.Host.Host, origin.Host, StringComparison.OrdinalIgnoreCase) ||
        (context.Request.Host.Port ?? (local ? 80 : 443)) != origin.Port)
    {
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

app.MapPost("/api/v1/control-ticket", (HttpContext context) =>
{
    if (!OriginMatches(context)) return Results.StatusCode(403);
    string? ticket = pairing.IssueControlTicket(SessionCredential(context));
    return ticket is null ? Results.Unauthorized() : Results.Ok(new { ticket });
});
app.MapGet("/ws/v1/control", async (HttpContext context) =>
{
    if (!OriginMatches(context))
    {
        app.Logger.LogWarning("Rejected WebSocket from origin {Origin}; expected {ExpectedOrigin}.",
            context.Request.Headers.Origin.ToString(), url);
        context.Response.StatusCode = 403;
        return;
    }
    if (!context.WebSockets.IsWebSocketRequest)
    {
        context.Response.StatusCode = 400;
        return;
    }
    string? ticket = context.Request.Headers.SecWebSocketProtocol.ToString()
        .Split(',', StringSplitOptions.TrimEntries)
        .FirstOrDefault(value => value.StartsWith("ticket.", StringComparison.Ordinal))?[7..];
    var lease = pairing.Connect(context.Request.Cookies[sessionCookie], ticket, out bool duplicate);
    if (lease is null)
    {
        app.Logger.LogWarning("Rejected WebSocket. Session cookie approved: {Approved}. Control ticket present: {TicketPresent}. Duplicate session: {Duplicate}.",
            pairing.IsApproved(context.Request.Cookies[sessionCookie]), ticket is not null, duplicate);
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
    Console.WriteLine($"Controller: {url}");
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
            case "pair":
                Console.WriteLine($"Pairing link: {url}/#pair={pairing.Open()}");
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
            case "quit":
                app.Lifetime.StopApplication();
                return;
            default:
                Console.WriteLine("Commands: pair, approve <code>, deny <code>, revoke, quit");
                break;
        }
    }
}

static bool IsPrivateAddress(IPAddress value)
{
    byte[] octets = value.GetAddressBytes();
    return octets[0] == 10 || octets[0] == 172 && octets[1] is >= 16 and <= 31 ||
        octets[0] == 192 && octets[1] == 168;
}

internal sealed record PairRequest(string? Invitation);

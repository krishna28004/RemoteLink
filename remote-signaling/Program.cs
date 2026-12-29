using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Channels;
using Microsoft.AspNetCore.RateLimiting;

var builder = WebApplication.CreateBuilder(new WebApplicationOptions { Args = args, ContentRootPath = AppContext.BaseDirectory });
var config = builder.Configuration.GetSection("RemoteLink");
var provision = Secret("ProvisionKey");
string? turnHost = string.IsNullOrWhiteSpace(config["TurnHost"]) ? null : config["TurnHost"];
string? turnSecret = string.IsNullOrWhiteSpace(turnHost) ? null : Secret("TurnSecret");
if (turnSecret is not null && provision == turnSecret)
    throw new InvalidOperationException("Use different provisioning and TURN secrets.");
if (turnHost is not null && Uri.CheckHostName(turnHost) != UriHostNameType.Dns)
    throw new InvalidOperationException("Configure RemoteLink__TurnHost as a DNS host name.");
var metered = MeteredRelay.Configure(config["MeteredApp"], config["MeteredSecretKey"], turnHost, provision);
if (metered != null) builder.Services.AddHostedService(_ => metered);
bool turnConfigured = turnHost is not null || metered != null;
bool renderContainer = string.Equals(Environment.GetEnvironmentVariable("RENDER"), "true", StringComparison.OrdinalIgnoreCase);
string? renderPort = Environment.GetEnvironmentVariable("PORT");
int listenPort = config.GetValue("SignalingPort", 5090);
if (renderContainer && (!int.TryParse(renderPort, out listenPort) || listenPort is < 1 or > 65535))
    throw new InvalidOperationException("Render must provide a valid TCP PORT.");
string? registryConnectionString = config["RegistryConnectionString"];
if (renderContainer && builder.Environment.IsProduction() && string.IsNullOrWhiteSpace(registryConnectionString))
    throw new InvalidOperationException("Hosted container startup requires RemoteLink__RegistryConnectionString; local JSON storage is not durable in ephemeral containers.");
builder.WebHost.ConfigureKestrel(options =>
{
    options.Limits.MaxRequestBodySize = 64 * 1024;
    if (renderContainer) options.Listen(IPAddress.Any, listenPort);
    else options.ListenLocalhost(listenPort);
});
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = 429;
    options.AddFixedWindowLimiter("create", limit =>
    {
        limit.PermitLimit = 30;
        limit.Window = TimeSpan.FromMinutes(1);
    });
    options.AddFixedWindowLimiter("identity", limit =>
    {
        limit.PermitLimit = 60;
        limit.Window = TimeSpan.FromMinutes(1);
    });
});
var app = builder.Build();
var rooms = new RoomTable();
var connections = new ConnectionMailbox();
using var registryPersistence = string.IsNullOrWhiteSpace(registryConnectionString)
    ? null
    : new PostgresDeviceRegistryPersistence(registryConnectionString, config["RegistryPath"]);
var deviceRegistry = registryPersistence is null
    ? new DeviceRegistry(config["RegistryPath"] ?? Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RemoteLink", "signaling-devices.json"))
    : new DeviceRegistry(registryPersistence);
const string desktopOrigin = "https://remotelink-pc.invalid";
bool desktopPilot = config.GetValue("EnableDesktopPilot", false);
bool requireSignalOrigin = config.GetValue("RequireSignalOrigin", false);
string browserOrigin = config["BrowserOrigin"] ?? $"http://127.0.0.1:{listenPort}";
if (!Uri.TryCreate(browserOrigin, UriKind.Absolute, out var browserUri) ||
    browserOrigin != browserUri.GetLeftPart(UriPartial.Authority) ||
    (browserUri.Scheme != "https" && !(browserUri.Scheme == "http" && browserUri.IsLoopback)))
    throw new InvalidOperationException("Set RemoteLink__BrowserOrigin to an HTTPS origin or local development origin.");
app.Use(async (context, next) =>
{
    context.Response.Headers.CacheControl = "no-store";
    context.Response.Headers["Referrer-Policy"] = "no-referrer";
    context.Response.Headers["X-Content-Type-Options"] = "nosniff";
    // Only configured origins are trusted. Do not derive an allowlist from the
    // request Host or X-Forwarded-Host: a compromised proxy or spoofed header
    // must not become a WebSocket admission rule.
    var webSocketOrigins = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        (browserUri.Scheme == "https" ? "wss://" : "ws://") + browserUri.Authority
    };
    if (desktopPilot) webSocketOrigins.Add("wss://remotelink-pc.invalid");
    context.Response.Headers.ContentSecurityPolicy =
        "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'; " +
        "connect-src 'self' " + string.Join(' ', webSocketOrigins);
    if (desktopPilot && context.Request.Headers.Origin.ToString() == desktopOrigin &&
        context.Request.Path.StartsWithSegments("/v1/rooms"))
    {
        context.Response.Headers.AccessControlAllowOrigin = desktopOrigin;
        context.Response.Headers.Vary = "Origin";
        if (HttpMethods.IsOptions(context.Request.Method))
        {
            context.Response.Headers.AccessControlAllowMethods = "GET, POST";
            context.Response.Headers.AccessControlAllowHeaders = "Authorization";
            context.Response.StatusCode = 204;
            return;
        }
    }
    await next(context);
});
app.UseRateLimiter();
app.UseWebSockets();
app.UseDefaultFiles();
app.UseStaticFiles();
app.MapGet("/health", () => deviceRegistry.IsPersistenceHealthy
    ? Results.Ok(new { status = "ready", registry = "ready", turnConfigured, managedTurn = metered != null, managedCredentialsReady = metered?.Current(DateTimeOffset.UtcNow) != null })
    : Results.Json(new { status = "unavailable", registry = "unavailable", turnConfigured, managedTurn = metered != null, managedCredentialsReady = metered?.Current(DateTimeOffset.UtcNow) != null },
        statusCode: StatusCodes.Status503ServiceUnavailable));
// Record only rejected endpoint categories; never headers, bodies, IDs or secrets.
app.Use(async (context, next) =>
{
    await next(context);
    if (context.Response.StatusCode is not (401 or 403)) return;
    string path = context.Request.Path.Value ?? "";
    string stage = path.EndsWith("/challenge") ? "identity-challenge" :
        path.EndsWith("/complete") ? "identity-proof" :
        path.EndsWith("/join") ? "room-join" :
        path.EndsWith("/ice") ? "ice-config" :
        path.EndsWith("/signal-ticket") ? "signal-ticket" :
        path.EndsWith("/signal") ? "signal-socket" : "other";
    try
    {
        string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "RemoteLink", "diagnostics");
        Directory.CreateDirectory(folder);
        string file = Path.Combine(folder, "signaling-auth.jsonl");
        lock (rooms)
        {
            if (File.Exists(file) && new FileInfo(file).Length >= 128 * 1024)
                File.Move(file, file + ".previous", overwrite: true);
            File.AppendAllText(file, System.Text.Json.JsonSerializer.Serialize(new
            {
                timestamp = DateTimeOffset.UtcNow, stage, status = context.Response.StatusCode,
                originCategory = stage != "signal-socket" ? null : OriginCategory(context, browserOrigin, desktopOrigin)
            }) + Environment.NewLine);
        }
    }
    catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
});
app.MapPost("/v1/devices/pc/challenge", (IdentityRequest body) =>
{
    var result = deviceRegistry.BeginPc(body.DeviceId ?? "", body.PublicKey ?? "");
    return result.Status switch
    {
        RegistryStatus.Ok => Results.Ok(new { nonce = result.Nonce }),
        RegistryStatus.Conflict => Results.Conflict(),
        RegistryStatus.Invalid => Results.BadRequest(),
        _ => Results.Unauthorized()
    };
}).RequireRateLimiting("identity");
app.MapPost("/v1/devices/pc/complete", (IdentityProof body) =>
{
    var result = deviceRegistry.CompletePc(body.DeviceId ?? "", body.Nonce ?? "", body.Signature ?? "", out var credential);
    return result.Status == RegistryStatus.Ok ? Results.Ok(new { credential }) : Results.Unauthorized();
}).RequireRateLimiting("identity");
app.MapPost("/v1/devices/phone/challenge", (PhoneIdentityRequest body) =>
{
    var result = deviceRegistry.BeginPhone(body.PcId ?? "", body.DeviceId ?? "", body.PublicKey ?? "");
    return result.Status == RegistryStatus.Ok ? Results.Ok(new { nonce = result.Nonce }) : Results.Unauthorized();
}).RequireRateLimiting("identity");
app.MapPost("/v1/devices/phone/complete", (PhoneIdentityProof body) =>
{
    var result = deviceRegistry.CompletePhone(body.PcId ?? "", body.DeviceId ?? "", body.Nonce ?? "", body.Signature ?? "", out var credential);
    return result.Status == RegistryStatus.Ok ? Results.Ok(new { credential }) : Results.Unauthorized();
}).RequireRateLimiting("identity");
app.MapPost("/v1/devices/phone", (PhoneIdentityRequest body, HttpContext http) =>
{
    var result = deviceRegistry.AuthorizePhone(Bearer(http) ?? "", body.DeviceId ?? "", body.PublicKey ?? "");
    return RegistryResponse(result);
});
app.MapDelete("/v1/devices/phone/{phoneId}", (string phoneId, HttpContext http) =>
{
    var result = deviceRegistry.RevokePhone(Bearer(http) ?? "", phoneId, out var pcId);
    if (result.Status == RegistryStatus.Ok && pcId is not null) rooms.RevokePhone(pcId, phoneId);
    return RegistryResponse(result);
});
app.MapDelete("/v1/devices/pc/{pcId}", (string pcId, HttpContext http) =>
{
    // PC revocation is an operator action, authenticated by the provisioning
    // secret rather than by the compromised PC credential itself.
    if (!Room.Match(Bearer(http), provision)) return Results.Unauthorized();
    var result = deviceRegistry.RevokePc(pcId);
    if (result.Status == RegistryStatus.Ok) rooms.RevokePc(pcId);
    return RegistryResponse(result);
});
app.MapGet("/v1/devices/pc/{pcId}/revocations", (string pcId, HttpContext http) =>
{
    var result = deviceRegistry.RevokedPhones(Bearer(http) ?? "", pcId, out var phoneIds);
    return result.Status == RegistryStatus.Ok ? Results.Ok(new { phoneIds }) : Results.Unauthorized();
});
app.MapPut("/v1/devices/pc/presence", (PresenceRequest body, HttpContext http) =>
    RegistryResponse(deviceRegistry.SetPresence(Bearer(http) ?? "", body.Online)));
app.MapGet("/v1/devices/pc/{pcId}/presence", (string pcId, HttpContext http) =>
{
    var result = deviceRegistry.CheckPhone(Bearer(http) ?? "", pcId, out bool online);
    return result.Status == RegistryStatus.Ok ? Results.Ok(new { online }) : Results.Unauthorized();
});
app.MapPost("/v1/connections/{pcId}", (string pcId, HttpContext http) =>
{
    if (!deviceRegistry.TryPhoneSession(Bearer(http), pcId, out var phoneId)) return Results.Unauthorized();
    if (!deviceRegistry.IsOnline(pcId)) return Results.StatusCode(503);
    var request = connections.Create(pcId, phoneId!);
    return request is null ? Results.StatusCode(503) : Results.Ok(new { request.Id, request.Expires });
}).RequireRateLimiting("create");
app.MapGet("/v1/connections/{pcId}/pending", (string pcId, HttpContext http) =>
    deviceRegistry.IsPcSession(Bearer(http), pcId)
        ? Results.Ok(connections.Pending(pcId).Select(item => new { item.Id, item.PhoneId, item.Expires }))
        : Results.Unauthorized());
app.MapPut("/v1/connections/{pcId}/{requestId}/room", (string pcId, string requestId,
    ConnectionRoom body, HttpContext http) =>
{
    if (!deviceRegistry.IsPcSession(Bearer(http), pcId)) return Results.Unauthorized();
    if (body.RoomId is null || body.HostToken is null) return Results.BadRequest();
    return rooms.Access(body.RoomId, room =>
    {
        if (room.Role(body.HostToken) != Peer.Host || room.Invitation is null) return Results.StatusCode(403);
        if (connections.CompleteRequest(pcId, requestId, body.RoomId, room.Invitation) is not { } completed)
            return Results.NotFound();
        room.BindRequest(pcId, completed.PhoneId);
        // The request already authenticated the approved phone to this PC.
        // The WebRTC receiver must still verify its signed device proof before input.
        room.ApproveSession();
        return Results.NoContent();
    });
});
app.MapGet("/v1/connections/{pcId}/{requestId}", (string pcId, string requestId, HttpContext http) =>
{
    if (!deviceRegistry.TryPhoneSession(Bearer(http), pcId, out var phoneId)) return Results.Unauthorized();
    var request = connections.Get(pcId, phoneId!, requestId);
    return request is null ? Results.NotFound() : Results.Ok(new
    {
        state = request.RoomId is null ? "pending" : "ready",
        roomId = request.RoomId, invitation = request.Invitation, request.Expires
    });
});
app.MapPost("/v1/rooms", (HttpContext http) =>
    (Room.Match(Bearer(http), provision) || desktopPilot && deviceRegistry.IsPcCredential(Bearer(http)))
        ? rooms.Create() : Results.Unauthorized()).RequireRateLimiting("create");
app.MapPost("/v1/rooms/{id}/join", (string id, HttpContext http) => rooms.Access(id, room =>
{
    if (!Room.Match(Bearer(http), room.Invitation)) return Results.Unauthorized();
    room.Invitation = null;
    room.PhoneToken = Room.Token();
    room.Code = RandomNumberGenerator.GetInt32(1_000_000).ToString("D6");
    return Results.Ok(new { phoneToken = room.PhoneToken, code = room.Code });
}));
app.MapGet("/v1/rooms/{id}", (string id, HttpContext http) => WithPeer(id, http, (room, _) =>
    Results.Ok(new { approved = room.Approved, code = room.Code })));
app.MapPost("/v1/rooms/{id}/approve", (string id, Approval body, HttpContext http) => WithPeer(id, http, (room, role) =>
{
    if (role != Peer.Host) return Results.StatusCode(403);
    if (room.Code is null || room.Code != body.Code) return Results.BadRequest();
    room.ApproveSession();
    return Results.NoContent();
}));
app.MapDelete("/v1/rooms/{id}", (string id, HttpContext http) => rooms.Delete(id, Bearer(http)));
app.MapGet("/v1/rooms/{id}/ice", (string id, HttpContext http) => Approved(id, http, (_, role) =>
{
    var servers = new List<object>
    {
        new { urls = new[] { "stun:stun.l.google.com:19302" } }
    };
    if (turnHost is not null && turnSecret is not null)
    {
        var expiry = DateTimeOffset.UtcNow.AddMinutes(15).ToUnixTimeSeconds();
        string username = $"{expiry}:{id}-{role.ToString().ToLowerInvariant()}";
        string credential = Convert.ToBase64String(HMACSHA1.HashData(
            Encoding.UTF8.GetBytes(turnSecret), Encoding.UTF8.GetBytes(username)));
        servers.Add(new { urls = new[]
            {
                $"turn:{turnHost}:3478?transport=udp", $"turn:{turnHost}:3478?transport=tcp",
                $"turns:{turnHost}:5349?transport=tcp"
            }, username, credential });
    }
    var relay = metered?.Current(DateTimeOffset.UtcNow);
    if (relay != null) servers.Add(relay);
    http.Response.Headers.CacheControl = "no-store";
    return Results.Ok(new { iceServers = servers, relayPending = metered != null && relay == null });
}));
app.MapPut("/v1/rooms/{id}/description", (string id, Description body, HttpContext http) =>
    Approved(id, http, (room, role) =>
    {
        if (body.Sdp is not { Length: > 0 and <= 16384 } ||
            body.Type != (role == Peer.Phone ? "offer" : "answer")) return Results.BadRequest();
        if (role == Peer.Phone && (room.Offer is null || room.Offer == body)) room.Offer = body;
        else if (role == Peer.Host && room.Offer is not null && (room.Answer is null || room.Answer == body))
            room.Answer = body;
        else return Results.Conflict();
        return Results.NoContent();
    }));
app.MapGet("/v1/rooms/{id}/description", (string id, HttpContext http) => Approved(id, http, (room, role) =>
{
    var description = role == Peer.Host ? room.Offer : room.Answer;
    return description is null ? Results.NoContent() : Results.Ok(description);
}));

app.MapPost("/v1/rooms/{id}/signal-ticket", (string id, HttpContext http) => Approved(id, http, (room, role) =>
{
    if (room.SignalStopped.IsCancellationRequested) return Results.StatusCode(410);
    var ticket = new SignalTicket(Room.Token(), DateTimeOffset.UtcNow.AddSeconds(20));
    room.Tickets[role] = ticket;
    return Results.Ok(new { ticket = ticket.Value });
}));

app.MapGet("/v1/rooms/{id}/signal", async (string id, HttpContext http) =>
{
    if (!http.WebSockets.IsWebSocketRequest) { http.Response.StatusCode = 400; return; }
    if (!SignalOriginAllowed(http, browserOrigin, desktopOrigin, desktopPilot, requireSignalOrigin))
    {
        http.Response.StatusCode = 403;
        return;
    }
    var protocols = http.WebSockets.WebSocketRequestedProtocols;
    var ticket = protocols.FirstOrDefault(value => value.StartsWith("ticket.", StringComparison.Ordinal));
    if (!protocols.Contains(SignalSocket.Protocol) || ticket is null ||
        rooms.ClaimSignal(id, ticket[7..]) is not { } connection)
    {
        http.Response.StatusCode = 401;
        return;
    }
    await SignalSocket.Run(http, connection.Room, connection.Role);
});

// The room ticket and signed peer proof remain the primary authentication.
// This check is defense in depth against browser cross-site WebSocket attempts.
static bool SignalOriginAllowed(HttpContext http, string browserOrigin, string desktopOrigin, bool desktopPilot,
    bool requireOrigin)
{
    var origin = http.Request.Headers.Origin;
    // Native WebSocket clients may omit Origin; production can require it with
    // RemoteLink__RequireSignalOrigin=true. They still need a one-use room
    // ticket, approved room, and signed peer proof. Any supplied browser origin
    // must match an explicitly configured origin.
    if (origin.Count == 0) return !requireOrigin;
    if (origin.Count != 1) return false;
    string value = origin.ToString();
    if (string.Equals(value, browserOrigin, StringComparison.OrdinalIgnoreCase)) return true;
    return desktopPilot && string.Equals(value, desktopOrigin, StringComparison.OrdinalIgnoreCase);
}

static string OriginCategory(HttpContext http, string browserOrigin, string desktopOrigin)
{
    var origin = http.Request.Headers.Origin;
    if (origin.Count == 0) return "missing";
    if (origin.Count != 1) return "multiple";
    string value = origin.ToString();
    if (value == "null") return "null";
    if (!Uri.TryCreate(value, UriKind.Absolute, out var parsed) ||
        parsed.UserInfo.Length != 0 || parsed.AbsolutePath != "/" ||
        parsed.Query.Length != 0 || parsed.Fragment.Length != 0 ||
        parsed.Scheme is not ("http" or "https")) return "malformed";
    if (string.Equals(value, browserOrigin, StringComparison.OrdinalIgnoreCase)) return "configured";
    if (string.Equals(value, desktopOrigin, StringComparison.OrdinalIgnoreCase)) return "desktop";
    return "other-origin";
}

app.Run();

static IResult RegistryResponse(RegistryResult result) => result.Status switch
{
    RegistryStatus.Ok => Results.NoContent(),
    RegistryStatus.Invalid => Results.BadRequest(),
    RegistryStatus.NotFound => Results.NotFound(),
    RegistryStatus.Conflict => Results.Conflict(),
    _ => Results.Unauthorized()
};

IResult WithPeer(string id, HttpContext http, Func<Room, Peer, IResult> action) =>
    rooms.Access(id, room =>
    {
        var role = room.Role(Bearer(http));
        return role == Peer.Unknown ? Results.Unauthorized() : action(room, role);
    });

IResult Approved(string id, HttpContext http, Func<Room, Peer, IResult> action) =>
    WithPeer(id, http, (room, role) => room.Approved ? action(room, role) : Results.StatusCode(403));

string Secret(string name) => config[name] is { Length: >= 32 } value ? value :
    throw new InvalidOperationException($"Configure RemoteLink__{name} with a random secret of at least 32 characters.");

static string? Bearer(HttpContext http)
{
    string header = http.Request.Headers.Authorization.ToString();
    return header.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase) ? header[7..] : null;
}

internal enum Peer { Unknown, Host, Phone }
internal sealed record Approval(string Code);
internal sealed record IdentityRequest(string? DeviceId, string? PublicKey);
internal sealed record IdentityProof(string? DeviceId, string? Nonce, string? Signature);
internal sealed record PhoneIdentityRequest(string? PcId, string? DeviceId, string? PublicKey);
internal sealed record PhoneIdentityProof(string? PcId, string? DeviceId, string? Nonce, string? Signature);
internal sealed record PresenceRequest(bool Online);
internal sealed record ConnectionRoom(string? RoomId, string? HostToken);
internal sealed record Description(string Type, string Sdp);
internal sealed record SignalTicket(string Value, DateTimeOffset Expires);

internal sealed class Room
{
    public string HostToken { get; } = Token();
    public string? Invitation { get; set; } = Token();
    public string? PhoneToken { get; set; }
    public string? Code { get; set; }
    public string? PcId { get; private set; }
    public string? PhoneId { get; private set; }
    public bool Approved { get; private set; }
    public Description? Offer { get; set; }
    public Description? Answer { get; set; }
    public DateTimeOffset Expires { get; private set; } = DateTimeOffset.UtcNow.AddMinutes(5);
    public Dictionary<Peer, SignalTicket> Tickets { get; } = [];
    public HashSet<Peer> Attached { get; } = [];
    public CancellationTokenSource SignalStopped { get; } = new();
    public Channel<byte[]> ToHost { get; } = CreateMailbox();
    public Channel<byte[]> ToPhone { get; } = CreateMailbox();

    private static Channel<byte[]> CreateMailbox() => Channel.CreateBounded<byte[]>(80);

    public Peer Role(string? token) => Match(token, HostToken) ? Peer.Host :
        Match(token, PhoneToken) ? Peer.Phone : Peer.Unknown;

    public static string Token() => Convert.ToHexString(RandomNumberGenerator.GetBytes(32));

    public void BindRequest(string pcId, string phoneId)
    {
        PcId = pcId;
        PhoneId = phoneId;
    }

    public void ApproveSession()
    {
        Approved = true;
        // Keep the authenticated signaling socket alive for later, owner-driven
        // WebRTC renegotiation (for example, starting screen share) while still
        // bounding every session room to eight hours.
        Expires = DateTimeOffset.UtcNow.AddHours(8);
    }

    public static bool Match(string? supplied, string? expected) =>
        supplied is not null && expected is not null && supplied.Length == expected.Length &&
        CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(supplied), Encoding.UTF8.GetBytes(expected));
}

internal sealed class RoomTable
{
    private readonly Dictionary<string, Room> rooms = new(StringComparer.Ordinal);
    private readonly object gate = new();

    public IResult Create()
    {
        lock (gate)
        {
            var now = DateTimeOffset.UtcNow;
            foreach (var id in rooms.Where(entry => entry.Value.Expires <= now).Select(entry => entry.Key).ToArray())
            {
                rooms[id].SignalStopped.Cancel();
                rooms.Remove(id);
            }
            if (rooms.Count >= 256) return Results.StatusCode(503);
            string idNew = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
            var room = new Room();
            rooms.Add(idNew, room);
            return Results.Ok(new { id = idNew, room.HostToken, room.Invitation, room.Expires });
        }
    }

    public IResult Access(string id, Func<Room, IResult> action)
    {
        lock (gate)
            return rooms.TryGetValue(id, out var room) && room.Expires > DateTimeOffset.UtcNow
                ? action(room) : Results.NotFound();
    }

    public IResult Delete(string id, string? token) => Access(id, room =>
    {
        if (room.Role(token) != Peer.Host) return Results.StatusCode(403);
        room.SignalStopped.Cancel();
        rooms.Remove(id);
        return Results.NoContent();
    });

    public void RevokePhone(string pcId, string phoneId)
    {
        lock (gate)
        {
            foreach (string id in rooms.Where(entry =>
                         entry.Value.PcId == pcId && entry.Value.PhoneId == phoneId)
                     .Select(entry => entry.Key).ToArray())
            {
                rooms[id].SignalStopped.Cancel();
                rooms.Remove(id);
            }
        }
    }

    public void RevokePc(string pcId)
    {
        lock (gate)
        {
            foreach (string id in rooms.Where(entry => entry.Value.PcId == pcId)
                         .Select(entry => entry.Key).ToArray())
            {
                rooms[id].SignalStopped.Cancel();
                rooms.Remove(id);
            }
        }
    }

    public (Room Room, Peer Role)? ClaimSignal(string id, string ticket)
    {
        lock (gate)
        {
            var now = DateTimeOffset.UtcNow;
            if (!rooms.TryGetValue(id, out var room) || room.Expires <= now || !room.Approved ||
                room.SignalStopped.IsCancellationRequested) return null;
            foreach (var role in new[] { Peer.Host, Peer.Phone })
            {
                if (!room.Tickets.TryGetValue(role, out var issued) || issued.Expires <= now ||
                    !Room.Match(ticket, issued.Value) || !room.Attached.Add(role)) continue;
                room.Tickets.Remove(role);
                return (room, role);
            }
            return null;
        }
    }
}

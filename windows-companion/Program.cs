using System.Net;

var builder = WebApplication.CreateBuilder(args);
int port = builder.Configuration.GetValue("RemoteLink:Port", 5078);
if (port < 1024 || port > 65535)
{
    throw new InvalidOperationException("RemoteLink:Port must be between 1024 and 65535.");
}

builder.WebHost.ConfigureKestrel(options => options.Listen(IPAddress.Loopback, port));

var app = builder.Build();
app.MapGet("/health", () => Results.Json(new { status = "ready", protocol = 1 }));
app.Run();

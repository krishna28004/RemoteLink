using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

if (args.Length != 2 || !IPAddress.TryParse(args[0], out var address) ||
    address.AddressFamily != System.Net.Sockets.AddressFamily.InterNetwork)
{
    Console.Error.WriteLine("Usage: LanCertificate <private IPv4 address> <new output directory>");
    return 1;
}
byte[] ip = address.GetAddressBytes();
if (!(ip[0] == 10 || ip[0] == 172 && ip[1] is >= 16 and <= 31 || ip[0] == 192 && ip[1] == 168))
{
    Console.Error.WriteLine("Use the PC's private Wi-Fi IPv4 address.");
    return 1;
}
string directory = Path.GetFullPath(args[1]);
if (Directory.Exists(directory) || File.Exists(directory))
{
    Console.Error.WriteLine("Choose a new output directory.");
    return 1;
}

Console.Write("PFX password (12 or more characters): ");
var secret = new StringBuilder();
if (Console.IsInputRedirected)
{
    secret.Append(Console.ReadLine());
}
else
{
    while (true)
    {
        var key = Console.ReadKey(intercept: true);
        if (key.Key == ConsoleKey.Enter) break;
        if (key.Key == ConsoleKey.Backspace && secret.Length > 0) secret.Length--;
        else if (!char.IsControl(key.KeyChar)) secret.Append(key.KeyChar);
    }
}
Console.WriteLine();
if (secret.Length < 12)
{
    Console.Error.WriteLine("Choose a longer password.");
    return 1;
}

var now = DateTimeOffset.UtcNow;
using var authorityKey = RSA.Create(3072);
var authorityRequest = new CertificateRequest("CN=RemoteLink temporary test CA", authorityKey, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
authorityRequest.CertificateExtensions.Add(new X509BasicConstraintsExtension(true, true, 0, true));
authorityRequest.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.KeyCertSign, true));
authorityRequest.CertificateExtensions.Add(new X509SubjectKeyIdentifierExtension(authorityRequest.PublicKey, false));
using var authority = authorityRequest.CreateSelfSigned(now.AddMinutes(-5), now.AddDays(7));

using var serverKey = RSA.Create(2048);
var serverRequest = new CertificateRequest($"CN={address}", serverKey, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
serverRequest.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
serverRequest.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.KeyEncipherment, true));
serverRequest.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection { new("1.3.6.1.5.5.7.3.1") }, true));
var names = new SubjectAlternativeNameBuilder();
names.AddIpAddress(address);
serverRequest.CertificateExtensions.Add(names.Build());
using var issued = serverRequest.Create(authority, now.AddMinutes(-4), now.AddDays(6), RandomNumberGenerator.GetBytes(16));
using var server = issued.CopyWithPrivateKey(serverKey);
var chain = new X509Certificate2Collection(server);
using var publicAuthority = X509CertificateLoader.LoadCertificate(authority.RawData);
chain.Add(publicAuthority);
string password = secret.ToString();
secret.Clear();

Directory.CreateDirectory(directory);
File.WriteAllBytes(Path.Combine(directory, "remotelink-test-server.pfx"), chain.Export(X509ContentType.Pfx, password)!);
File.WriteAllBytes(Path.Combine(directory, "remotelink-test-ca.cer"), publicAuthority.RawData);

Console.WriteLine("Created a password-protected Windows server certificate and the public Android test CA.");
Console.WriteLine("The CA private key was not exported. Remove the temporary CA from Android after the test.");
return 0;

using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Runtime.Versioning;

namespace RemoteLink.Companion;

// The public CA is shared only in the pairing QR. Its private key stays in the
// current Windows user's DPAPI store. A new leaf can follow the LAN address.
internal sealed class LanTlsIdentity : IDisposable
{
    private LanTlsIdentity(X509Certificate2 server, byte[] publicCertificate)
    {
        Server = server;
        PublicCertificate = publicCertificate;
    }

    public X509Certificate2 Server { get; }
    public byte[] PublicCertificate { get; }

    [SupportedOSPlatform("windows")]
    public static LanTlsIdentity Open(IPAddress address, string path)
    {
        var now = DateTimeOffset.UtcNow;
        string password = Convert.ToHexString(RandomNumberGenerator.GetBytes(24));
        using var authority = LoadOrCreateAuthority(path, now);
        var expires = new DateTimeOffset(authority.NotAfter.ToUniversalTime());
        if (expires <= now.AddMinutes(10))
            throw new CryptographicException("The RemoteLink LAN identity has expired.");

        using var serverKey = RSA.Create(2048);
        var request = Request("CN=RemoteLink LAN", serverKey);
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(
            X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.KeyEncipherment, true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(
            new OidCollection { new("1.3.6.1.5.5.7.3.1") }, true));
        var names = new SubjectAlternativeNameBuilder();
        names.AddIpAddress(address);
        request.CertificateExtensions.Add(names.Build());
        var end = now.AddDays(30) < expires ? now.AddDays(30) : expires;
        using var issued = request.Create(authority, now.AddMinutes(-1), end, RandomNumberGenerator.GetBytes(16));
        using var leaf = issued.CopyWithPrivateKey(serverKey);
        byte[] pfx = leaf.Export(X509ContentType.Pfx, password);
        try
        {
            var server = X509CertificateLoader.LoadPkcs12(pfx, password, X509KeyStorageFlags.UserKeySet);
            return new LanTlsIdentity(server, authority.RawData);
        }
        finally { CryptographicOperations.ZeroMemory(pfx); }
    }

    [SupportedOSPlatform("windows")]
    private static X509Certificate2 LoadOrCreateAuthority(string path, DateTimeOffset now)
    {
        if (!File.Exists(path))
        {
            using var key = RSA.Create(3072);
            var request = Request("CN=RemoteLink Device CA", key);
            request.CertificateExtensions.Add(new X509BasicConstraintsExtension(true, true, 0, true));
            request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.KeyCertSign, true));
            request.CertificateExtensions.Add(new X509SubjectKeyIdentifierExtension(request.PublicKey, false));
            using var created = request.CreateSelfSigned(now.AddHours(-1), now.AddYears(10));
            byte[] clear = created.Export(X509ContentType.Pfx);
            string? temporary = null;
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                File.WriteAllBytes(temporary, ProtectedData.Protect(clear, null, DataProtectionScope.CurrentUser));
                try { File.Move(temporary, path); }
                catch (IOException) when (File.Exists(path)) { }
            }
            finally
            {
                CryptographicOperations.ZeroMemory(clear);
                if (temporary is not null) File.Delete(temporary);
            }
        }

        byte[] pfx = ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser);
        try { return X509CertificateLoader.LoadPkcs12(pfx, null, X509KeyStorageFlags.EphemeralKeySet); }
        finally { CryptographicOperations.ZeroMemory(pfx); }
    }

    private static CertificateRequest Request(string subject, RSA key) =>
        new(subject, key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);

    public void Dispose() => Server.Dispose();
}

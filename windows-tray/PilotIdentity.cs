using System.Security.Cryptography;
using System.Text;

namespace RemoteLink.Tray;

internal sealed class PilotIdentity : IDisposable
{
    private static readonly object creationGate = new();
    private readonly ECDsa key;
    private PilotIdentity(ECDsa key, string deviceId) { this.key = key; DeviceId = deviceId; }

    public string DeviceId { get; }
    public string PublicKey => Convert.ToBase64String(key.ExportSubjectPublicKeyInfo());
    public string Sign(string message) => Convert.ToBase64String(
        key.SignData(Encoding.UTF8.GetBytes(message), HashAlgorithmName.SHA256,
            DSASignatureFormat.IeeeP1363FixedFieldConcatenation));

    public static PilotIdentity Load(string folder, out bool created)
    {
        lock (creationGate) return LoadCore(folder, out created);
    }

    private static PilotIdentity LoadCore(string folder, out bool created)
    {
        created = false;
        Directory.CreateDirectory(folder);
        string path = Path.Combine(folder, "pc-identity.dpapi");
        string idPath = Path.Combine(folder, "pc-device-id");
        var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        try
        {
            if (File.Exists(path))
            {
                byte[] clear = ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser);
                try
                {
                    key.ImportPkcs8PrivateKey(clear, out int read);
                    if (read != clear.Length || key.KeySize != 256) throw new CryptographicException("Invalid PC identity.");
                }
                finally { CryptographicOperations.ZeroMemory(clear); }
            }
            else
            {
                byte[] clear = key.ExportPkcs8PrivateKey();
                string temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                try
                {
                    File.WriteAllBytes(temporary, ProtectedData.Protect(clear, null, DataProtectionScope.CurrentUser));
                    File.Move(temporary, path);
                    created = true;
                }
                finally
                {
                    CryptographicOperations.ZeroMemory(clear);
                    File.Delete(temporary);
                }
            }
            string deviceId;
            if (File.Exists(idPath))
            {
                byte[] protectedId = File.ReadAllBytes(idPath);
                byte[] clearId = ProtectedData.Unprotect(protectedId, null, DataProtectionScope.CurrentUser);
                try { deviceId = Encoding.ASCII.GetString(clearId); }
                finally { CryptographicOperations.ZeroMemory(clearId); }
                if (deviceId.Length != 32 || !deviceId.All(Uri.IsHexDigit))
                    throw new CryptographicException("Invalid Windows installation identity.");
            }
            else
            {
                deviceId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
                byte[] clearId = Encoding.ASCII.GetBytes(deviceId);
                try { File.WriteAllBytes(idPath, ProtectedData.Protect(clearId, null, DataProtectionScope.CurrentUser)); }
                finally { CryptographicOperations.ZeroMemory(clearId); }
            }
            return new PilotIdentity(key, deviceId);
        }
        catch
        {
            key.Dispose();
            throw;
        }
    }

    public static bool Verify(string publicKey, string message, string signature)
    {
        if (publicKey.Length > 256 || signature.Length > 128) return false;
        try
        {
            using var phone = ECDsa.Create();
            byte[] bytes = Convert.FromBase64String(publicKey);
            phone.ImportSubjectPublicKeyInfo(bytes, out int read);
            if (read != bytes.Length || phone.ExportParameters(false).Curve.Oid.Value != "1.2.840.10045.3.1.7") return false;
            return phone.VerifyData(Encoding.UTF8.GetBytes(message), Convert.FromBase64String(signature),
                HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        }
        catch (Exception error) when (error is FormatException or CryptographicException) { return false; }
    }

    public void Dispose() => key.Dispose();
}

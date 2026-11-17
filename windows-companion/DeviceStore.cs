using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace RemoteLink.Companion;

internal sealed record TrustedDevice(string Id, string Name, string PublicKey, DateTimeOffset AddedAt,
    DateTimeOffset LastSeen);

internal sealed class DeviceStore
{
    private readonly object gate = new();
    private readonly string path;
    private readonly List<TrustedDevice> devices;
    private readonly Dictionary<string, (string Nonce, DateTimeOffset Expires)> challenges = [];

    public DeviceStore(string? storagePath = null)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("Trusted devices require Windows DPAPI.");
        path = storagePath ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "RemoteLink", "trusted-devices.dat");
        if (!File.Exists(path)) { devices = []; return; }
        byte[] clear = ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser);
        try { devices = JsonSerializer.Deserialize<List<TrustedDevice>>(clear) ?? throw new InvalidDataException("Device store is empty."); }
        finally { CryptographicOperations.ZeroMemory(clear); }
    }

    public string? Add(string name, string? publicKey, string? deviceId = null)
    {
        if (publicKey is null || publicKey.Length > 512) return null;
        try
        {
            byte[] bytes = Convert.FromBase64String(publicKey);
            using var key = ECDsa.Create();
            key.ImportSubjectPublicKeyInfo(bytes, out int read);
            if (read != bytes.Length || key.KeySize != 256) return null;
        }
        catch (CryptographicException) { return null; }
        catch (FormatException) { return null; }
        lock (gate)
        {
            if (devices.FirstOrDefault(device => device.PublicKey == publicKey) is { } known)
                return deviceId is null || deviceId == known.Id ? known.Id : null;
            string id = deviceId ?? Guid.NewGuid().ToString("N");
            if (id.Length != 32 || !id.All(Uri.IsHexDigit) || devices.Any(device => device.Id == id)) return null;
            var entry = new TrustedDevice(id, SafeName(name), publicKey, DateTimeOffset.UtcNow, DateTimeOffset.UtcNow);
            devices.Add(entry);
            try { Save(); }
            catch { devices.Remove(entry); throw; }
            return id;
        }
    }

    public string? Challenge(string? id)
    {
        if (id is not { Length: 32 }) return null;
        lock (gate)
        {
            if (!devices.Any(d => d.Id == id)) return null;
            string nonce = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));
            challenges[id] = (nonce, DateTimeOffset.UtcNow.AddSeconds(30));
            return nonce;
        }
    }

    public bool Authenticate(string? id, string? nonce, string? signature)
    {
        if (id is not { Length: 32 } || nonce is not { Length: <= 64 } || signature is not { Length: <= 128 }) return false;
        lock (gate)
        {
            if (!challenges.Remove(id, out var challenge) || challenge.Nonce != nonce ||
                DateTimeOffset.UtcNow >= challenge.Expires) return false;
            int index = devices.FindIndex(d => d.Id == id);
            if (index < 0) return false;
            try
            {
                using var key = ECDsa.Create();
                key.ImportSubjectPublicKeyInfo(Convert.FromBase64String(devices[index].PublicKey), out _);
                byte[] message = Encoding.UTF8.GetBytes(id + ":" + nonce);
                if (!key.VerifyData(message, Convert.FromBase64String(signature), HashAlgorithmName.SHA256)) return false;
                devices[index] = devices[index] with { LastSeen = DateTimeOffset.UtcNow };
                Save();
                return true;
            }
            catch (CryptographicException) { return false; }
            catch (FormatException) { return false; }
        }
    }

    public IReadOnlyList<TrustedDevice> List()
    {
        lock (gate) return devices.ToArray();
    }

    public bool Revoke(string id)
    {
        lock (gate)
        {
            int index = devices.FindIndex(d => d.Id == id);
            if (index < 0) return false;
            var removed = devices[index];
            devices.RemoveAt(index);
            challenges.Remove(id);
            try { Save(); }
            catch { devices.Insert(index, removed); throw; }
            return true;
        }
    }

    private void Save()
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("Trusted devices require Windows DPAPI.");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        byte[] clear = JsonSerializer.SerializeToUtf8Bytes(devices);
        try
        {
            byte[] encrypted = ProtectedData.Protect(clear, null, DataProtectionScope.CurrentUser);
            string temporary = path + ".tmp";
            File.WriteAllBytes(temporary, encrypted);
            File.Move(temporary, path, true);
        }
        finally { CryptographicOperations.ZeroMemory(clear); }
    }

    private static string SafeName(string value)
    {
        string name = new(value.Trim().Where(c => char.IsLetterOrDigit(c) || c is ' ' or '-' or '_').Take(48).ToArray());
        return name.Length > 0 ? name : "Phone";
    }
}

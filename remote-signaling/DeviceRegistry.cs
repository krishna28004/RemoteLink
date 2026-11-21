using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

// Stores only public device material. Private keys remain on the companion or in
// the phone's non-exportable browser key store. Bearer sessions are short lived
// and intentionally held in memory only.
internal sealed class DeviceRegistry(string path, TimeProvider? timeProvider = null)
{
    private readonly TimeProvider clock = timeProvider ?? TimeProvider.System;
    private readonly object gate = new();
    private readonly Dictionary<string, PcRecord> pcs = Load(path);
    private readonly Dictionary<string, Pending> challenges = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Session> sessions = new(StringComparer.Ordinal);
    private readonly Dictionary<string, DateTimeOffset> presence = new(StringComparer.Ordinal);

    public RegistryResult BeginPc(string pcId, string publicKey)
    {
        lock (gate)
        {
            if (!ValidId(pcId) || !ValidPublicKey(publicKey)) return RegistryResult.Invalid;
            CleanExpired();
            if (!pcs.ContainsKey(pcId) && pcs.Count >= 10_000) return RegistryResult.Invalid;
            if (pcs.TryGetValue(pcId, out var pc))
            {
                if (pc.RevokedAt is not null) return RegistryResult.Unauthorized;
                if (pc.PublicKey != publicKey) return RegistryResult.Conflict;
            }
            return Begin("pc:" + pcId, "pc", pcId, publicKey);
        }
    }

    public RegistryResult CompletePc(string pcId, string nonce, string signature, out string? credential)
    {
        lock (gate)
        {
            credential = null;
            if (!ValidId(pcId) || !Consume("pc:" + pcId, "pc", pcId, nonce, signature, out var publicKey))
                return RegistryResult.Unauthorized;
            if (pcs.TryGetValue(pcId, out var existing) && existing.PublicKey != publicKey)
                return RegistryResult.Conflict;
            if (pcs.TryGetValue(pcId, out existing) && existing.RevokedAt is not null)
                return RegistryResult.Unauthorized;
            pcs.TryAdd(pcId, new PcRecord(publicKey!, []));
            Save(path, pcs);
            credential = Issue("pc", pcId, null);
            presence[pcId] = clock.GetUtcNow();
            return RegistryResult.Ok;
        }
    }

    public RegistryResult BeginPhone(string pcId, string phoneId, string publicKey)
    {
        lock (gate)
        {
            if (!ValidId(pcId) || !ValidId(phoneId) || !ValidPublicKey(publicKey)) return RegistryResult.Invalid;
            if (!pcs.TryGetValue(pcId, out var pc) || !pc.Phones.TryGetValue(phoneId, out var key) || key != publicKey ||
                pc.RevokedAt is not null || pc.RevokedPhones.ContainsKey(phoneId))
                return RegistryResult.Unauthorized;
            return Begin("phone:" + pcId + ":" + phoneId, "phone", pcId + ":" + phoneId, publicKey);
        }
    }

    public RegistryResult CompletePhone(string pcId, string phoneId, string nonce, string signature, out string? credential)
    {
        lock (gate)
        {
            credential = null;
            if (!ValidId(pcId) || !ValidId(phoneId) ||
                !Consume("phone:" + pcId + ":" + phoneId, "phone", pcId + ":" + phoneId, nonce, signature, out _) ||
                !pcs.TryGetValue(pcId, out var pc) || pc.RevokedAt is not null ||
                pc.RevokedPhones.ContainsKey(phoneId))
                return RegistryResult.Unauthorized;
            credential = Issue("phone", pcId, phoneId);
            return RegistryResult.Ok;
        }
    }

    public RegistryResult AuthorizePhone(string pcCredential, string phoneId, string publicKey)
    {
        lock (gate)
        {
            if (!TrySession(pcCredential, "pc", out var pcId) || !ValidId(phoneId) || !ValidPublicKey(publicKey))
                return RegistryResult.Unauthorized;
            var pc = pcs[pcId!];
            if (pc.RevokedPhones.ContainsKey(phoneId)) return RegistryResult.Conflict;
            if (pc.Phones.TryGetValue(phoneId, out var old) && old != publicKey) return RegistryResult.Conflict;
            if (!pc.Phones.ContainsKey(phoneId) && pc.Phones.Count >= 32) return RegistryResult.Invalid;
            pc.Phones[phoneId] = publicKey;
            Save(path, pcs);
            return RegistryResult.Ok;
        }
    }

    public RegistryResult RevokePhone(string pcCredential, string phoneId) =>
        RevokePhone(pcCredential, phoneId, out _);

    public RegistryResult RevokePhone(string pcCredential, string phoneId, out string? pcId)
    {
        lock (gate)
        {
            pcId = null;
            if (!TrySession(pcCredential, "pc", out var sessionPcId) || !ValidId(phoneId)) return RegistryResult.Unauthorized;
            pcId = sessionPcId;
            string owner = sessionPcId!;
            var pc = pcs[owner];
            bool existed = pc.Phones.Remove(phoneId);
            bool alreadyRevoked = pc.RevokedPhones.ContainsKey(phoneId);
            if (!existed && !alreadyRevoked) return RegistryResult.NotFound;
            // Tombstones are persisted so the PC's periodic trusted-phone sync
            // cannot silently re-authorize a device the owner revoked.
            pc.RevokedPhones[phoneId] = clock.GetUtcNow();
            Save(path, pcs);
            foreach (string token in sessions.Where(x => x.Value.Kind == "phone" && x.Value.PcId == owner && x.Value.PhoneId == phoneId)
                .Select(x => x.Key).ToArray()) sessions.Remove(token);
            return RegistryResult.Ok;
        }
    }

    public RegistryResult RevokedPhones(string pcCredential, string pcId, out string[] phoneIds)
    {
        lock (gate)
        {
            phoneIds = [];
            if (!TrySession(pcCredential, "pc", out var sessionPcId) || sessionPcId != pcId ||
                !pcs.TryGetValue(pcId, out var pc)) return RegistryResult.Unauthorized;
            phoneIds = pc.RevokedPhones.Keys.Order(StringComparer.Ordinal).ToArray();
            return RegistryResult.Ok;
        }
    }

    public RegistryResult RevokePc(string pcId)
    {
        lock (gate)
        {
            if (!ValidId(pcId) || !pcs.TryGetValue(pcId, out var pc)) return RegistryResult.NotFound;
            if (pc.RevokedAt is not null) return RegistryResult.Ok;
            pc.RevokedAt = clock.GetUtcNow();
            pc.Phones.Clear();
            Save(path, pcs);
            foreach (string token in sessions.Where(x => x.Value.PcId == pcId)
                .Select(x => x.Key).ToArray()) sessions.Remove(token);
            presence.Remove(pcId);
            return RegistryResult.Ok;
        }
    }

    public RegistryResult SetPresence(string credential, bool online)
    {
        lock (gate)
        {
            CleanExpired();
            if (!TrySession(credential, "pc", out var pcId)) return RegistryResult.Unauthorized;
            if (online) presence[pcId!] = clock.GetUtcNow();
            else presence.Remove(pcId!);
            return RegistryResult.Ok;
        }
    }

    public bool IsPcCredential(string? credential)
    {
        lock (gate) return TrySession(credential, "pc", out _);
    }

    public bool IsPcSession(string? credential, string pcId)
    {
        lock (gate) return TrySession(credential, "pc", out var subject) && subject == pcId;
    }

    public bool TryPhoneSession(string? credential, string pcId, out string? phoneId)
    {
        lock (gate)
        {
            phoneId = null;
            if (!TrySession(credential, "phone", out var subject) || subject != pcId) return false;
            phoneId = sessions[Hash(credential!)].PhoneId;
            return phoneId is not null;
        }
    }

    public bool IsOnline(string pcId)
    {
        lock (gate) return presence.TryGetValue(pcId, out var seen) &&
            clock.GetUtcNow() - seen < TimeSpan.FromSeconds(30);
    }

    public RegistryResult CheckPhone(string credential, string pcId, out bool online)
    {
        lock (gate)
        {
            online = false;
            if (!TrySession(credential, "phone", out var sessionPcId) || sessionPcId != pcId) return RegistryResult.Unauthorized;
            online = presence.TryGetValue(pcId, out var seen) && clock.GetUtcNow() - seen < TimeSpan.FromSeconds(30);
            return RegistryResult.Ok;
        }
    }

    public RegistryResult AuthenticatePhone(string credential, string pcId)
    {
        lock (gate)
            return TrySession(credential, "phone", out var sessionPcId) && sessionPcId == pcId
                ? RegistryResult.Ok : RegistryResult.Unauthorized;
    }

    private RegistryResult Begin(string key, string kind, string subject, string publicKey)
    {
        CleanExpired();
        string nonce = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
        challenges[key] = new(kind, subject, publicKey, nonce, clock.GetUtcNow().AddSeconds(60));
        return new(RegistryStatus.Ok, nonce, "remotelink-" + kind + "-enroll-v1\n" + subject + "\n" + nonce);
    }

    private bool Consume(string key, string kind, string subject, string nonce, string signature, out string? publicKey)
    {
        publicKey = null;
        if (!challenges.Remove(key, out var pending) || pending.Kind != kind || pending.Subject != subject ||
            pending.Nonce != nonce || pending.Expires <= clock.GetUtcNow()) return false;
        publicKey = pending.PublicKey;
        return Verify(publicKey, "remotelink-" + kind + "-enroll-v1\n" + subject + "\n" + nonce, signature);
    }

    private string Issue(string kind, string pcId, string? phoneId)
    {
        string token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
        sessions[Hash(token)] = new(kind, pcId, phoneId, clock.GetUtcNow().AddHours(12));
        return token;
    }

    private bool TrySession(string? token, string kind, out string? pcId)
    {
        pcId = null;
        if (token is not { Length: 64 }) return false;
        string hash = Hash(token);
        if (!sessions.TryGetValue(hash, out var session) || session.Expires <= clock.GetUtcNow() || session.Kind != kind)
        { sessions.Remove(hash); return false; }
        if (!pcs.TryGetValue(session.PcId, out var pc) || pc.RevokedAt is not null)
        { sessions.Remove(hash); return false; }
        if (session.PhoneId is not null)
        {
            if (!pc.Phones.ContainsKey(session.PhoneId) ||
                pc.RevokedPhones.ContainsKey(session.PhoneId))
            { sessions.Remove(hash); return false; }
        }
        pcId = session.PcId;
        return true;
    }

    private static bool Verify(string key, string message, string signature)
    {
        if (signature.Length is 0 or > 128) return false;
        try
        {
            using var ecdsa = ECDsa.Create();
            byte[] encoded = Convert.FromBase64String(key);
            ecdsa.ImportSubjectPublicKeyInfo(encoded, out int consumed);
            return consumed == encoded.Length && IsP256(ecdsa) &&
                ecdsa.VerifyData(Encoding.UTF8.GetBytes(message), Convert.FromBase64String(signature), HashAlgorithmName.SHA256,
                    DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        }
        catch (Exception error) when (error is CryptographicException or FormatException) { return false; }
    }

    private static bool ValidPublicKey(string value) => value.Length is > 0 and <= 256 &&
        ConvertPublicKey(value);
    private static bool ConvertPublicKey(string value)
    {
        try
        {
            using var key = ECDsa.Create();
            byte[] encoded = Convert.FromBase64String(value);
            key.ImportSubjectPublicKeyInfo(encoded, out int consumed);
            return consumed == encoded.Length && IsP256(key);
        }
        catch (Exception error) when (error is CryptographicException or FormatException) { return false; }
    }
    private static bool IsP256(ECDsa key) => key.KeySize == 256 &&
        key.ExportParameters(false).Curve.Oid.Value == "1.2.840.10045.3.1.7";
    private static bool ValidId(string value) => value.Length is >= 16 and <= 64 && value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_');
    private static string Hash(string token) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token)));

    private void CleanExpired()
    {
        DateTimeOffset now = clock.GetUtcNow();
        foreach (var key in challenges.Where(item => item.Value.Expires <= now).Select(item => item.Key).ToArray())
            challenges.Remove(key);
        foreach (var key in sessions.Where(item => item.Value.Expires <= now).Select(item => item.Key).ToArray())
            sessions.Remove(key);
        foreach (var key in presence.Where(item => now - item.Value >= TimeSpan.FromSeconds(30)).Select(item => item.Key).ToArray())
            presence.Remove(key);
    }

    private static Dictionary<string, PcRecord> Load(string file)
    {
        try { return File.Exists(file) ? JsonSerializer.Deserialize<Dictionary<string, PcRecord>>(File.ReadAllBytes(file)) ?? [] : []; }
        catch (Exception error) when (error is IOException or JsonException) { throw new InvalidDataException("Remote device registry is corrupt; refusing to start with an empty trust database.", error); }
    }
    private static void Save(string file, Dictionary<string, PcRecord> data)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        string temporary = file + ".tmp";
        File.WriteAllBytes(temporary, JsonSerializer.SerializeToUtf8Bytes(data));
        File.Move(temporary, file, true);
    }

    private sealed record Pending(string Kind, string Subject, string PublicKey, string Nonce, DateTimeOffset Expires);
    private sealed record Session(string Kind, string PcId, string? PhoneId, DateTimeOffset Expires);
    private sealed class PcRecord(string publicKey, Dictionary<string, string> phones,
        Dictionary<string, DateTimeOffset>? revokedPhones = null, DateTimeOffset? revokedAt = null)
    {
        public string PublicKey { get; } = publicKey;
        public Dictionary<string, string> Phones { get; } = phones;
        public Dictionary<string, DateTimeOffset> RevokedPhones { get; } =
            revokedPhones ?? new(StringComparer.OrdinalIgnoreCase);
        public DateTimeOffset? RevokedAt { get; set; } = revokedAt;
    }
}

internal enum RegistryStatus { Ok, Invalid, Unauthorized, Conflict, NotFound }
internal sealed record RegistryResult(RegistryStatus Status, string? Nonce = null, string? Transcript = null)
{
    public static readonly RegistryResult Ok = new(RegistryStatus.Ok);
    public static readonly RegistryResult Invalid = new(RegistryStatus.Invalid);
    public static readonly RegistryResult Unauthorized = new(RegistryStatus.Unauthorized);
    public static readonly RegistryResult Conflict = new(RegistryStatus.Conflict);
    public static readonly RegistryResult NotFound = new(RegistryStatus.NotFound);
}

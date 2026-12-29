using System.Security.Cryptography;
using System.Text;

await RelayChecks.Run();

string root = Path.Combine(Path.GetTempPath(), "remotelink-registry-" + Guid.NewGuid().ToString("N"));
string file = Path.Combine(root, "registry.json");
Directory.CreateDirectory(root);
try
{
    var clock = new TestClock(DateTimeOffset.UtcNow);
    using var pc = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    using var phone = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    using var secondPhone = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    string pcId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
    string phoneId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
    string pcKey = Convert.ToBase64String(pc.ExportSubjectPublicKeyInfo());
    string phoneKey = Convert.ToBase64String(phone.ExportSubjectPublicKeyInfo());
    string secondPhoneId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
    string secondPhoneKey = Convert.ToBase64String(secondPhone.ExportSubjectPublicKeyInfo());

    var registry = new DeviceRegistry(file, clock);
    var enrollment = registry.BeginPc(pcId, pcKey);
    Check(enrollment.Status == RegistryStatus.Ok && enrollment.Nonce is not null, "PC challenge issued");
    Check(registry.CompletePc(pcId, enrollment.Nonce!, Sign(pc, enrollment.Transcript!), out _).Status == RegistryStatus.Ok,
        "PC identity registered by signature");
    Check(registry.CompletePc(pcId, enrollment.Nonce!, Sign(pc, enrollment.Transcript!), out _).Status == RegistryStatus.Unauthorized,
        "PC challenge cannot be replayed");

    registry = new DeviceRegistry(file, clock);
    var pcLogin = registry.BeginPc(pcId, pcKey);
    Check(pcLogin.Status == RegistryStatus.Ok, "PC identity survived service restart");
    Check(registry.CompletePc(pcId, pcLogin.Nonce!, Sign(pc, pcLogin.Transcript!), out var pcCredential).Status == RegistryStatus.Ok,
        "PC authenticated with a fresh signature");
    Check(registry.AuthorizePhone(pcCredential!, phoneId, phoneKey).Status == RegistryStatus.Ok, "PC binds approved phone");
    Check(registry.AuthorizePhone("00", phoneId, phoneKey).Status == RegistryStatus.Unauthorized, "unauthenticated bind rejected");
    Check(registry.AuthorizePhone(pcCredential!, secondPhoneId, secondPhoneKey).Status == RegistryStatus.Ok,
        "PC can authorize multiple phones");
    var expires = registry.BeginPhone(pcId, secondPhoneId, secondPhoneKey);
    clock.Advance(TimeSpan.FromSeconds(61));
    Check(registry.CompletePhone(pcId, secondPhoneId, expires.Nonce!, Sign(secondPhone, expires.Transcript!), out _).Status ==
        RegistryStatus.Unauthorized, "expired challenge rejected");

    var phoneLogin = registry.BeginPhone(pcId, phoneId, phoneKey);
    Check(phoneLogin.Status == RegistryStatus.Ok, "trusted phone receives challenge");
    Check(registry.CompletePhone(pcId, phoneId, phoneLogin.Nonce!, Sign(phone, phoneLogin.Transcript!), out var phoneCredential).Status == RegistryStatus.Ok,
        "phone authenticates using its private key");
    Check(registry.CompletePhone(pcId, phoneId, phoneLogin.Nonce!, Sign(phone, phoneLogin.Transcript!), out _).Status == RegistryStatus.Unauthorized,
        "phone challenge cannot be replayed");
    var tampered = registry.BeginPhone(pcId, phoneId, phoneKey);
    Check(registry.CompletePhone(pcId, phoneId, tampered.Nonce!, Sign(phone, tampered.Transcript + "tampered"), out _) == RegistryResult.Unauthorized,
        "altered authentication transcript rejected");

    Check(registry.SetPresence(pcCredential!, true).Status == RegistryStatus.Ok, "authenticated PC presence accepted");
    Check(registry.CheckPhone(phoneCredential!, pcId, out bool online).Status == RegistryStatus.Ok && online,
        "authorized phone can read PC presence");
    Check(registry.IsPcSession(pcCredential, pcId) && !registry.IsPcSession(pcCredential, phoneId),
        "PC session is bound to its identity");
    Check(registry.TryPhoneSession(phoneCredential, pcId, out var routedPhone) && routedPhone == phoneId &&
        !registry.TryPhoneSession(phoneCredential, secondPhoneId, out _),
        "phone session is bound to its approved PC");
    var mailbox = new ConnectionMailbox(clock);
    var connection = mailbox.Create(pcId, phoneId)!;
    Check(mailbox.Create(pcId, phoneId)?.Id == connection.Id, "repeated Connect taps reuse the pending request");
    Check(mailbox.Pending(pcId).Length == 1 && mailbox.Pending(secondPhoneId).Length == 0,
        "connection request routes only to the selected PC");
    Check(mailbox.Get(pcId, secondPhoneId, connection.Id) is null &&
        !mailbox.Complete(secondPhoneId, connection.Id, "room", "invitation"),
        "another device cannot claim the connection request");
    Check(mailbox.Complete(pcId, connection.Id, "room", "invitation") &&
        mailbox.Get(pcId, phoneId, connection.Id)?.Invitation == "invitation" &&
        !mailbox.Complete(pcId, connection.Id, "other-room", "other-invitation"),
        "completed room can be read only by the requesting phone");
    var retry = mailbox.Create(pcId, phoneId)!;
    Check(retry.Id != connection.Id && retry.RoomId is null && retry.Invitation is null,
        "reconnect never reuses a completed single-use invitation");
    Check(mailbox.Pending(pcId).Length == 1 && mailbox.Create(pcId, phoneId)?.Id == retry.Id,
        "repeated retry taps reuse only the new pending request");
    clock.Advance(TimeSpan.FromSeconds(31));
    Check(registry.CheckPhone(phoneCredential!, pcId, out online).Status == RegistryStatus.Ok && !online,
        "stale PC presence expires");
    clock.Advance(TimeSpan.FromMinutes(2));
    Check(mailbox.Get(pcId, phoneId, connection.Id) is null, "connection request expires");
    Check(registry.SetPresence(pcCredential!, true).Status == RegistryStatus.Ok, "PC heartbeat refreshes presence");
    Check(registry.CheckPhone(phoneCredential!, Convert.ToHexString(RandomNumberGenerator.GetBytes(16)), out _).Status == RegistryStatus.Unauthorized,
        "phone cannot query a different PC");
    Check(registry.RevokePhone(pcCredential!, phoneId).Status == RegistryStatus.Ok, "PC revokes phone");
    Check(registry.RevokePhone(pcCredential!, phoneId).Status == RegistryStatus.Ok,
        "revocation is idempotent");
    Check(registry.AuthorizePhone(pcCredential!, phoneId, phoneKey).Status == RegistryStatus.Conflict,
        "revoked phone cannot be re-added by the trusted-phone sync");
    var revoked = registry.RevokedPhones(pcCredential!, pcId, out var revokedIds);
    Check(revoked.Status == RegistryStatus.Ok && revokedIds.Contains(phoneId),
        "revocation tombstone is visible to the owning PC");
    Check(registry.AuthenticatePhone(phoneCredential!, pcId).Status == RegistryStatus.Unauthorized,
        "phone session is rejected immediately after revocation");
    Check(registry.BeginPhone(pcId, phoneId, phoneKey).Status == RegistryStatus.Unauthorized,
        "revoked phone cannot obtain another challenge");
    Check(registry.SetPresence(pcCredential!, false).Status == RegistryStatus.Ok, "PC offline state accepted");
    clock.Advance(TimeSpan.FromHours(12));
    Check(!registry.IsPcCredential(pcCredential), "PC session credential expires");
    foreach (var gap in new[] { TimeSpan.FromHours(1), TimeSpan.FromHours(24) })
    {
        clock.Advance(gap);
        registry = new DeviceRegistry(file, clock);
        var pcAfterRestart = registry.BeginPc(pcId, pcKey);
        var pcLoginAfterRestart = registry.CompletePc(pcId, pcAfterRestart.Nonce!, Sign(pc, pcAfterRestart.Transcript!),
            out var pcCredentialAfterRestart);
        Check(pcAfterRestart.Status == RegistryStatus.Ok && pcLoginAfterRestart.Status == RegistryStatus.Ok,
            "PC re-authenticates after restart");
        Check(registry.AuthorizePhone(pcCredentialAfterRestart!, phoneId, phoneKey).Status == RegistryStatus.Conflict,
            "revoked phone cannot be re-added after restart");
        var revocationAfterRestart = registry.RevokedPhones(pcCredentialAfterRestart!, pcId, out var revokedAfterRestart);
        Check(revocationAfterRestart.Status == RegistryStatus.Ok && revokedAfterRestart.Contains(phoneId),
            "revocation tombstone persists across restart");
        var remembered = registry.BeginPhone(pcId, secondPhoneId, secondPhoneKey);
        Check(remembered.Status == RegistryStatus.Ok,
            $"approved identity persists after restart and {gap.TotalHours} hours without a new QR");
        Check(registry.CompletePhone(pcId, secondPhoneId, remembered.Nonce!,
            Sign(secondPhone, remembered.Transcript!), out var renewedPhone).Status == RegistryStatus.Ok &&
            registry.AuthenticatePhone(renewedPhone!, pcId).Status == RegistryStatus.Ok,
            "fresh signed challenge establishes a new phone session");
        Check(registry.AuthenticatePhone(phoneCredential!, pcId).Status == RegistryStatus.Unauthorized,
            "old credentials remain unusable after session renewal");
        Check(registry.BeginPhone(pcId, phoneId, phoneKey).Status == RegistryStatus.Unauthorized,
            "revocation persists across restart and elapsed time");
    }
    using var revokedPc = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    string revokedPcId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
    string revokedPcKey = Convert.ToBase64String(revokedPc.ExportSubjectPublicKeyInfo());
    var revokeEnrollment = registry.BeginPc(revokedPcId, revokedPcKey);
    Check(revokeEnrollment.Status == RegistryStatus.Ok &&
        registry.CompletePc(revokedPcId, revokeEnrollment.Nonce!, Sign(revokedPc, revokeEnrollment.Transcript!), out _)
            .Status == RegistryStatus.Ok, "second PC enrolls for revocation test");
    Check(registry.RevokePc(revokedPcId).Status == RegistryStatus.Ok, "operator revokes PC");
    Check(registry.RevokePc(revokedPcId).Status == RegistryStatus.Ok, "PC revocation is idempotent");
    Check(registry.BeginPc(revokedPcId, revokedPcKey).Status == RegistryStatus.Unauthorized,
        "revoked PC cannot authenticate again");
    registry = new DeviceRegistry(file, clock);
    Check(registry.BeginPc(revokedPcId, revokedPcKey).Status == RegistryStatus.Unauthorized,
        "PC revocation persists across restart");

    var transientStore = new MemoryRegistryPersistence();
    var rollbackRegistry = new DeviceRegistry(transientStore, clock);
    using var rollbackPc = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    string rollbackPcId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
    string rollbackPcKey = Convert.ToBase64String(rollbackPc.ExportSubjectPublicKeyInfo());
    var rollbackChallenge = rollbackRegistry.BeginPc(rollbackPcId, rollbackPcKey);
    Check(rollbackRegistry.CompletePc(rollbackPcId, rollbackChallenge.Nonce!,
        Sign(rollbackPc, rollbackChallenge.Transcript!), out var rollbackCredential).Status == RegistryStatus.Ok,
        "pluggable persistent store accepts a valid PC identity");
    transientStore.FailWrites = true;
    bool writeFailed = false;
    try { rollbackRegistry.AuthorizePhone(rollbackCredential!, secondPhoneId, secondPhoneKey); }
    catch (IOException) { writeFailed = true; }
    Check(writeFailed && !rollbackRegistry.IsPersistenceHealthy &&
        rollbackRegistry.BeginPhone(rollbackPcId, secondPhoneId, secondPhoneKey).Status == RegistryStatus.Unauthorized,
        "failed durable write rolls back in-memory authorization");
    transientStore.FailWrites = false;
    Check(rollbackRegistry.IsPersistenceHealthy, "registry health recovers after persistence returns");
    var recoveredRegistry = new DeviceRegistry(transientStore, clock);
    var recoveredPc = recoveredRegistry.BeginPc(rollbackPcId, rollbackPcKey);
    string? recoveredCredential = null;
    var recoveredLogin = recoveredPc.Status == RegistryStatus.Ok
        ? recoveredRegistry.CompletePc(rollbackPcId, recoveredPc.Nonce!, Sign(rollbackPc, recoveredPc.Transcript!),
            out recoveredCredential)
        : RegistryResult.Unauthorized;
    Check(recoveredLogin.Status == RegistryStatus.Ok,
        "pluggable store reloads trusted identity after registry recreation");
    Check(recoveredRegistry.AuthorizePhone(recoveredCredential!, secondPhoneId, secondPhoneKey).Status == RegistryStatus.Ok,
        "durable store accepts an authorized phone after recovery");
    Check(recoveredRegistry.RevokePhone(recoveredCredential!, secondPhoneId).Status == RegistryStatus.Ok,
        "durable store accepts a phone revocation");
    var revocationRecovered = new DeviceRegistry(transientStore, clock);
    var revocationPc = revocationRecovered.BeginPc(rollbackPcId, rollbackPcKey);
    Check(revocationPc.Status == RegistryStatus.Ok &&
        revocationRecovered.CompletePc(rollbackPcId, revocationPc.Nonce!, Sign(rollbackPc, revocationPc.Transcript!),
            out var revocationCredential).Status == RegistryStatus.Ok &&
        revocationRecovered.AuthorizePhone(revocationCredential!, secondPhoneId, secondPhoneKey).Status == RegistryStatus.Conflict,
        "revocation tombstone survives recreation through durable-store abstraction");

    var concurrentStore = new MemoryRegistryPersistence();
    var concurrentRegistry = new DeviceRegistry(concurrentStore, clock);
    using var concurrentPc = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    string concurrentPcId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
    string concurrentPcKey = Convert.ToBase64String(concurrentPc.ExportSubjectPublicKeyInfo());
    var concurrentChallenge = concurrentRegistry.BeginPc(concurrentPcId, concurrentPcKey);
    Check(concurrentRegistry.CompletePc(concurrentPcId, concurrentChallenge.Nonce!,
        Sign(concurrentPc, concurrentChallenge.Transcript!), out var concurrentCredential).Status == RegistryStatus.Ok,
        "concurrent-write test PC authenticates");
    var concurrentPhones = Enumerable.Range(0, 24).Select(_ =>
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        return (Id: Convert.ToHexString(RandomNumberGenerator.GetBytes(16)),
            PublicKey: Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()));
    }).ToArray();
    int acceptedWrites = 0;
    Parallel.ForEach(concurrentPhones, item =>
    {
        if (concurrentRegistry.AuthorizePhone(concurrentCredential!, item.Id, item.PublicKey).Status == RegistryStatus.Ok)
            Interlocked.Increment(ref acceptedWrites);
    });
    Check(acceptedWrites == concurrentPhones.Length, "concurrent phone registry writes are serialized successfully");
    var concurrentlyRecovered = new DeviceRegistry(concurrentStore, clock);
    Check(concurrentPhones.All(item => concurrentlyRecovered.BeginPhone(concurrentPcId, item.Id, item.PublicKey).Status == RegistryStatus.Ok),
        "concurrent registry writes persist without losing approved devices");

    var largerPhoneStore = new MemoryRegistryPersistence();
    var largerPhoneRegistry = new DeviceRegistry(largerPhoneStore, clock);
    using var largerPhonePc = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    string largerPhonePcId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
    string largerPhonePcKey = Convert.ToBase64String(largerPhonePc.ExportSubjectPublicKeyInfo());
    var largerPhoneChallenge = largerPhoneRegistry.BeginPc(largerPhonePcId, largerPhonePcKey);
    Check(largerPhoneRegistry.CompletePc(largerPhonePcId, largerPhoneChallenge.Nonce!,
        Sign(largerPhonePc, largerPhoneChallenge.Transcript!), out var largerPhoneCredential).Status == RegistryStatus.Ok,
        "larger trusted-phone test PC authenticates");
    var largerPhoneKeys = Enumerable.Range(0, 128).Select(_ =>
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        return (Id: Convert.ToHexString(RandomNumberGenerator.GetBytes(16)),
            PublicKey: Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()));
    }).ToArray();
    Check(largerPhoneKeys.Take(35).All(item => largerPhoneRegistry.AuthorizePhone(
        largerPhoneCredential!, item.Id, item.PublicKey).Status == RegistryStatus.Ok),
        "all 35 approved devices from merged Windows stores synchronize");
    Check(largerPhoneKeys.Skip(35).All(item => largerPhoneRegistry.AuthorizePhone(
        largerPhoneCredential!, item.Id, item.PublicKey).Status == RegistryStatus.Ok),
        "phone registry accepts the configured 128 active-device capacity");
    int writesBeforeDuplicate = largerPhoneStore.WriteCount;
    Check(largerPhoneRegistry.AuthorizePhone(largerPhoneCredential!, largerPhoneKeys[0].Id,
        largerPhoneKeys[0].PublicKey).Status == RegistryStatus.Ok,
        "same phone registration is idempotent at the capacity limit");
    Check(largerPhoneStore.WriteCount == writesBeforeDuplicate,
        "repeated phone sync does not rewrite the registry document");
    using var overflowPhone = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    string overflowKey = Convert.ToBase64String(overflowPhone.ExportSubjectPublicKeyInfo());
    Check(largerPhoneRegistry.AuthorizePhone(largerPhoneCredential!,
        Convert.ToHexString(RandomNumberGenerator.GetBytes(16)), overflowKey).Status == RegistryStatus.Invalid,
        "new phone beyond the active-device limit is rejected");
    Check(largerPhoneRegistry.AuthorizePhone(largerPhoneCredential!,
        Convert.ToHexString(RandomNumberGenerator.GetBytes(16)), largerPhoneKeys[0].PublicKey).Status == RegistryStatus.Conflict,
        "one active public key cannot register under multiple phone IDs");

    var replacementPhoneKeys = Enumerable.Range(0, 128).Select(_ =>
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        return (Id: Convert.ToHexString(RandomNumberGenerator.GetBytes(16)),
            PublicKey: Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()));
    }).ToArray();
    for (int index = 0; index < largerPhoneKeys.Length; index++)
    {
        Check(largerPhoneRegistry.RevokePhone(largerPhoneCredential!, largerPhoneKeys[index].Id).Status == RegistryStatus.Ok,
            "phone revocation succeeds while registry records are bounded");
        Check(largerPhoneRegistry.AuthorizePhone(largerPhoneCredential!, replacementPhoneKeys[index].Id,
            replacementPhoneKeys[index].PublicKey).Status == RegistryStatus.Ok,
            "a replacement phone can enroll while lifetime record capacity remains");
    }
    Check(largerPhoneRegistry.RevokePhone(largerPhoneCredential!, replacementPhoneKeys[0].Id).Status == RegistryStatus.Ok,
        "revocation remains available at the lifetime record limit");
    int writesBeforeRepeatedRevocation = largerPhoneStore.WriteCount;
    Check(largerPhoneRegistry.RevokePhone(largerPhoneCredential!, replacementPhoneKeys[0].Id).Status == RegistryStatus.Ok &&
        largerPhoneStore.WriteCount == writesBeforeRepeatedRevocation,
        "repeated revocation is idempotent without rewriting the registry");
    Check(largerPhoneRegistry.AuthorizePhone(largerPhoneCredential!,
        Convert.ToHexString(RandomNumberGenerator.GetBytes(16)), overflowKey).Status == RegistryStatus.Invalid,
        "lifetime phone records remain bounded after repeated revoke-and-replace cycles");
    Console.WriteLine("RemoteRegistryChecks passed.");
}
finally { Directory.Delete(root, true); }

static string Sign(ECDsa key, string value) => Convert.ToBase64String(key.SignData(
    Encoding.UTF8.GetBytes(value), HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation));

static void Check(bool condition, string name)
{
    if (!condition) throw new InvalidOperationException("Failed: " + name);
    Console.WriteLine("PASS " + name);
}

sealed class TestClock(DateTimeOffset utcNow) : TimeProvider
{
    private DateTimeOffset current = utcNow;
    public override DateTimeOffset GetUtcNow() => current;
    public void Advance(TimeSpan amount) => current += amount;
}

sealed class MemoryRegistryPersistence : IDeviceRegistryPersistence
{
    private string document = "{}";
    public bool FailWrites { get; set; }
    public int WriteCount { get; private set; }
    public string Load() => document;
    public void Save(string value)
    {
        if (FailWrites) throw new IOException("Injected persistence failure.");
        document = value;
        WriteCount++;
    }
    public bool CheckAvailability() => !FailWrites;
}

using System.Security.Cryptography;
using System.Text;
using RemoteLink.Companion;
using RemoteLink.Companion.Input;

string path = Path.Combine(Path.GetTempPath(), "remotelink-devices-" + Guid.NewGuid().ToString("N") + ".dat");
try
{
    using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    using var wrongKey = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    var store = new DeviceStore(path);
    string id = store.Add("Test Phone", Convert.ToBase64String(key.ExportSubjectPublicKeyInfo()))!;
    if (id.Length != 32) throw new Exception("Device ID missing.");
    string nonce = store.Challenge(id)!;
    byte[] message = Encoding.UTF8.GetBytes(id + ":" + nonce);
    string wrongSignature = Convert.ToBase64String(wrongKey.SignData(message, HashAlgorithmName.SHA256));
    if (store.Authenticate(id, nonce, wrongSignature)) throw new Exception("Wrong key was accepted.");
    if (store.Authenticate(id, nonce, Convert.ToBase64String(key.SignData(message, HashAlgorithmName.SHA256))))
        throw new Exception("Consumed challenge was reused.");
    nonce = store.Challenge(id)!;
    message = Encoding.UTF8.GetBytes(id + ":" + nonce);
    string signature = Convert.ToBase64String(key.SignData(message, HashAlgorithmName.SHA256));
    if (!store.Authenticate(id, nonce, signature)) throw new Exception("Valid signature was rejected.");
    byte[] encrypted = File.ReadAllBytes(path);
    if (Encoding.UTF8.GetString(encrypted).Contains(id, StringComparison.Ordinal))
        throw new Exception("Device registry was stored as plaintext.");
    var restarted = new DeviceStore(path);
    nonce = restarted.Challenge(id)!;
    signature = Convert.ToBase64String(key.SignData(Encoding.UTF8.GetBytes(id + ":" + nonce), HashAlgorithmName.SHA256));
    if (!restarted.Authenticate(id, nonce, signature)) throw new Exception("Device lost after restart.");
    if (!restarted.Revoke(id)) throw new Exception("Revoke failed.");
    if (new DeviceStore(path).Challenge(id) is not null) throw new Exception("Revoked device reconnected.");
    var pairing = new Pairing();
    var pending = pairing.Request(pairing.Open())!.Value;
    if (!pairing.Approve(pending.Confirmation)) throw new Exception("Approval failed.");
    string session = pairing.Poll(pending.Proof).Session!;
    pairing.AttachDeviceToCurrentSession(session, id);
    var lease = pairing.Connect(session, null, out _)!;
    pairing.RevokeDevice(id);
    if (pairing.IsApproved(session) || !lease.IsCancellationRequested)
        throw new Exception("Revoked device kept its active session.");
    pairing.Release(lease);
    pairing.Pause();
    if (pairing.CreateDeviceSession(id) is not null) throw new Exception("Paused PC accepted a session.");
    pairing.Resume();
    string resumed = pairing.CreateDeviceSession(id)!;
    if (!pairing.IsApproved(resumed)) throw new Exception("Resume did not restore access.");
    var oldLease = pairing.Connect(resumed, null, out _)!;
    string renewed = pairing.CreateDeviceSession(id)!;
    if (!oldLease.IsCancellationRequested) throw new Exception("Renewal left the old connection active.");
    var newLease = pairing.Connect(renewed, null, out bool duplicate);
    if (newLease is null || duplicate) throw new Exception("The old connection blocked the renewed session.");
    pairing.Release(oldLease);
    if (!pairing.IsApproved(renewed)) throw new Exception("The old connection revoked the renewed session.");
    pairing.Release(newLease);
    pairing.Pause();
    if (pairing.IsApproved(resumed)) throw new Exception("Pause left an active session.");
    if (new Pairing(startPaused: true).CreateDeviceSession(id) is not null)
        throw new Exception("Initial paused state accepted a session.");
    var httpPairing = new Pairing();
    string httpSession = httpPairing.CreateDeviceSession("test-phone")!;
    int sent = 0;
    using var fallback = new HttpsControlFallback(httpPairing, _ => { sent++; return true; }, _ => { });
    if (!fallback.Start(httpSession)) throw new Exception("Approved HTTPS control could not start.");
    if (fallback.Receive("wrong-session", """{"v":1,"type":"click","button":"left"}"""u8.ToArray()) is not null)
        throw new Exception("Wrong session controlled the fallback.");
    if (fallback.Receive(httpSession, """{"v":1,"type":"unknown"}"""u8.ToArray()) != InputResult.Invalid)
        throw new Exception("Malformed HTTPS input was accepted.");
    if (fallback.Receive(httpSession, """{"v":1,"type":"move","dx":3,"dy":-2}"""u8.ToArray()) != InputResult.Accepted || sent != 1)
        throw new Exception("Valid HTTPS movement did not use the authorized input pipeline.");
    if (httpPairing.Connect(httpSession, null, out bool alreadyConnected) is not null || !alreadyConnected)
        throw new Exception("WebSocket and HTTPS fallback both acquired input leases.");
    httpPairing.Revoke();
    if (fallback.Receive(httpSession, """{"v":1,"type":"click","button":"left"}"""u8.ToArray()) is not null || sent != 1)
        throw new Exception("Revoked phone retained HTTPS input access.");
    string renewedHttpSession = httpPairing.CreateDeviceSession("test-phone")!;
    if (!fallback.Start(renewedHttpSession)) throw new Exception("Revoked HTTPS lease blocked a fresh session.");
    fallback.Stop(renewedHttpSession);
    if (fallback.Receive(renewedHttpSession, """{"v":1,"type":"click","button":"left"}"""u8.ToArray()) is not null)
        throw new Exception("Disconnected HTTPS control still accepted input.");
    Console.WriteLine("PASS: DPAPI store, signed challenges, replay rejection, restart, revocation, session replacement, pause/resume, authenticated HTTPS control and duplicate-lease rejection.");
}
finally
{
    if (File.Exists(path)) File.Delete(path);
    if (File.Exists(path + ".tmp")) File.Delete(path + ".tmp");
}

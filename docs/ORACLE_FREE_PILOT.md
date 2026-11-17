# RemoteLink zero-cost pilot on Oracle Always Free

This is a **later deployment plan**. Do not run these steps until the local Android-to-Windows HTTPS connection and remembered-phone sign-in have been checked on a real phone. No paid resource is needed for local development. RemoteLink's Windows app and Android PWA remain the only user-installed software; the operator runs this VM.

## VM and network

Create an Oracle Cloud **Always Free** Ubuntu Arm VM in a region near your testers. Start with 1 OCPU, 6 GB RAM and a 50 GB boot volume, within the current A1 free allocation. Assign a public IPv4 address. Record its public and private IPv4 addresses. Capacity is not guaranteed, and Oracle may reclaim idle free instances. Check the account's Always Free label before creating anything.

In the OCI security list or network security group, allow inbound TCP **80** and **443**, UDP and TCP **3478**, TCP **5349**, and UDP **49160–49259**. Restrict SSH **22** to your own IP. Apply the same rules in the VM firewall. TCP 5090 stays on loopback and must never be public. The TURN relay's outbound traffic needs internet access; block access to private and metadata destinations at the VM firewall as well as in the coturn config.

Create a free `YOUR_SUBDOMAIN.duckdns.org` name in DuckDNS. Keep its token private. The provided updater calls DuckDNS over HTTPS every five minutes and lets DuckDNS detect the VM's current public IP. Wait until the hostname resolves to that public IP before requesting a certificate.

## Build on Windows, upload later

From the RemoteLink repository, publish a self-contained Arm build:

```powershell
.\scripts\Build-OraclePilot.ps1
```

Upload the contents of `artifacts/oracle-linux-arm64` and `infra/remote/oracle` to the VM using your SSH file-transfer tool. The build is self-contained so the VM does not need the .NET SDK. The publish may need internet access once to restore the Linux Arm runtime pack. If Oracle provides an x64 Always Free VM instead, run `Build-OraclePilot.ps1 -Runtime linux-x64` and upload that output.

## Configure the VM

The following are **manual commands for the future VM**, not commands to run on Windows. Use a root shell on the VM and substitute the uploaded paths. Keep the environment file out of Git, backups shared with others, and screenshots.

```bash
apt update
apt install -y nginx certbot coturn python3 vnstat
systemctl disable --now coturn || true
useradd --system --home /var/lib/remotelink --shell /usr/sbin/nologin remotelink || true
install -d -m 750 -o remotelink -g remotelink /var/lib/remotelink
install -d -m 755 /opt/remotelink/signaling /opt/remotelink/oracle
install -d -m 700 /etc/remotelink
install -d -m 755 /var/www/letsencrypt
```

Copy the published signaling files to `/opt/remotelink/signaling/`, and the files from `infra/remote/oracle/` to `/opt/remotelink/oracle/`. Set the executable bit on `RemoteLink.Signaling` and the shell scripts. Copy `remote.env.example` to `/etc/remotelink/remote.env`, replace every placeholder, and set mode `0600`. Generate **different** random values for `RemoteLink__ProvisionKey` and `RemoteLink__TurnSecret`, each at least 32 characters. The DuckDNS token belongs only in this protected environment file. All services read it with `EnvironmentFile`; coturn's derived runtime config is created in `/run`, not checked into Git.

```bash
chmod 600 /etc/remotelink/remote.env
chmod 755 /opt/remotelink/signaling/RemoteLink.Signaling
install -m 644 /opt/remotelink/oracle/remotelink-*.service /etc/systemd/system/
install -m 644 /opt/remotelink/oracle/remotelink-*.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now remotelink-duckdns.timer remotelink-monitor.timer
systemctl start remotelink-duckdns.service
```

Check DNS, then configure the temporary HTTP-only Nginx template in `/etc/nginx/sites-available/remotelink.conf`, replacing `YOUR_SUBDOMAIN` with the chosen DuckDNS subdomain. Remove the default Nginx site, link the new one into `sites-enabled`, run `nginx -t`, and reload Nginx. Confirm port 80 works from outside the VM.

Request the free Let's Encrypt certificate using the webroot method, which also supports automatic renewal without stopping Nginx:

```bash
set -a
source /etc/remotelink/remote.env
set +a
certbot certonly --webroot -w /var/www/letsencrypt -d "$TURN_DOMAIN" \
  --email "$CERTBOT_EMAIL" --agree-tos --non-interactive
```

Replace the Nginx site with `nginx-https.conf.template`, substituting the same subdomain in every placeholder. Run `nginx -t` and reload. It proxies HTTPS and WebSocket upgrades to signaling on `127.0.0.1:5090`. Keep the ACME path on port 80 for renewal.

Install `copy-turn-cert.sh` as `/etc/letsencrypt/renewal-hooks/deploy/remotelink-turn.sh`, executable by root, and run it once. This copies the Let's Encrypt key into a restricted coturn-readable file. A TLS private key **must** be stored as a protected file; it cannot be provided only as an environment variable. It is never put in this repository.

```bash
systemctl enable --now remotelink-signaling.service remotelink-turn.service
systemctl enable --now certbot.timer
curl --fail "https://$TURN_DOMAIN/health"
```

The Windows tray's **Remote Service Address** is `https://YOUR_SUBDOMAIN.duckdns.org`. On Android, open the same HTTPS origin, pair once, and install its app shell to the home screen. Saved-phone connection, direct WebRTC, and forced TURN must then be verified on real mobile data before calling this pilot usable.

## Monitoring and limits

`remotelink-monitor.timer` records memory, disk, process state, and `vnstat` network totals every 15 minutes. Read it with `journalctl -u remotelink-monitor.service`. Check `journalctl -u remotelink-signaling.service`, `journalctl -u remotelink-turn.service`, `vnstat -d`, and Oracle's own network metrics. `vnstat` counts the whole VM interface, so it is an approximate upper bound for TURN use, not per-session billing data.

Oracle's current Always Free documentation lists 2 A1 OCPUs, 12 GB RAM and 10 TB monthly outbound transfer for the tenancy, but quotas and eligibility can change. A free VM can be unavailable or reclaimed, and one VM is a single point of failure. DuckDNS and the VM have no product SLA. Let's Encrypt renewal needs working DNS and port 80. TURN can use significant egress as user count grows, and mobile network latency cannot be guaranteed. Keep usage alerts and avoid upgrading the VM or account to paid shapes without explicit approval.

Sources: [Oracle Always Free resources](https://docs.oracle.com/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm), [DuckDNS update API](https://www.duckdns.org/spec.jsp), [Certbot webroot and renewal guide](https://eff-certbot.readthedocs.io/en/stable/using.html), [coturn configuration](https://github.com/coturn/coturn/blob/master/examples/etc/turnserver.conf).

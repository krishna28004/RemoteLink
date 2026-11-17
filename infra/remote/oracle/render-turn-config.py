#!/usr/bin/env python3
"""Create coturn's runtime config in tmpfs from systemd environment variables."""
import ipaddress
import os
from pathlib import Path
import re

domain = os.environ.get("TURN_DOMAIN", "")
secret = os.environ.get("RemoteLink__TurnSecret", "")
private = os.environ.get("TURN_PRIVATE_IP", "")
public = os.environ.get("TURN_PUBLIC_IP", "")
if not re.fullmatch(r"[a-zA-Z0-9-]{1,63}\.duckdns\.org", domain):
    raise SystemExit("TURN_DOMAIN must be a DuckDNS hostname")
if len(secret) < 32 or secret == os.environ.get("RemoteLink__ProvisionKey"):
    raise SystemExit("Set distinct TURN and provisioning secrets")
try:
    ipaddress.IPv4Address(private)
    ipaddress.IPv4Address(public)
except ipaddress.AddressValueError:
    raise SystemExit("Set the VM private and public IPv4 addresses") from None

lines = [
    "realm=" + domain, "listening-ip=" + private, "relay-ip=" + private,
    "external-ip=" + public + "/" + private,
    "listening-port=3478", "tls-listening-port=5349",
    "min-port=49160", "max-port=49259",
    "cert=/etc/coturn/tls/fullchain.pem", "pkey=/etc/coturn/tls/privkey.pem",
    "fingerprint", "use-auth-secret", "static-auth-secret=" + secret,
    "no-cli", "no-multicast-peers", "no-tcp-relay", "user-quota=4",
    "total-quota=80", "max-allocate-lifetime=600",
    "denied-peer-ip=0.0.0.0-0.255.255.255",
    "denied-peer-ip=10.0.0.0-10.255.255.255",
    "denied-peer-ip=100.64.0.0-100.127.255.255",
    "denied-peer-ip=127.0.0.0-127.255.255.255",
    "denied-peer-ip=169.254.0.0-169.254.255.255",
    "denied-peer-ip=172.16.0.0-172.31.255.255",
    "denied-peer-ip=192.168.0.0-192.168.255.255",
    "denied-peer-ip=224.0.0.0-255.255.255.255",
]
target = Path("/run/remotelink/turnserver.conf")
target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
temporary = target.with_suffix(".tmp")
descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(descriptor, "w") as output:
    output.write("\n".join(lines) + "\n")
os.replace(temporary, target)

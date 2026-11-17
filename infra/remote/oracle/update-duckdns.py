#!/usr/bin/env python3
"""Refresh the free DuckDNS A record without putting the token in argv or logs."""
import os
import re
import urllib.parse
import urllib.request

subdomain = os.environ.get("DUCKDNS_SUBDOMAIN", "")
token = os.environ.get("DUCKDNS_TOKEN", "")
if not re.fullmatch(r"[a-zA-Z0-9-]{1,63}", subdomain) or not token:
    raise SystemExit("Set DUCKDNS_SUBDOMAIN and DUCKDNS_TOKEN in the protected environment file")
query = urllib.parse.urlencode({"domains": subdomain, "token": token})
request = urllib.request.Request("https://www.duckdns.org/update?" + query,
                                 headers={"User-Agent": "RemoteLink-DuckDNS/1"})
try:
    with urllib.request.urlopen(request, timeout=10) as response:
        result = response.read(16).decode("ascii", errors="replace").strip()
except Exception:
    raise SystemExit("DuckDNS update failed") from None
if result != "OK":
    raise SystemExit("DuckDNS update failed")
print("DuckDNS update succeeded")

#!/usr/bin/env bash
set -euo pipefail
printf 'RemoteLink resource snapshot %s\n' "$(date -u +%FT%TZ)"
free -m | sed -n '1,2p'
df -h / | tail -n 1
for name in remotelink-signaling remotelink-turn nginx; do
  printf '%s: %s\n' "$name" "$(systemctl is-active "$name" 2>/dev/null || true)"
done
if command -v vnstat >/dev/null 2>&1; then vnstat --oneline; fi

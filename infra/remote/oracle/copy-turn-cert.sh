#!/usr/bin/env bash
set -euo pipefail
set -a
source /etc/remotelink/remote.env
set +a
: "${TURN_DOMAIN:?}"
install -d -m 750 -o root -g turnserver /etc/coturn/tls
install -m 640 -o root -g turnserver "/etc/letsencrypt/live/$TURN_DOMAIN/fullchain.pem" /etc/coturn/tls/fullchain.pem
install -m 640 -o root -g turnserver "/etc/letsencrypt/live/$TURN_DOMAIN/privkey.pem" /etc/coturn/tls/privkey.pem
systemctl try-restart remotelink-turn.service

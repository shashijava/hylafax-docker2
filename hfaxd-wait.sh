#!/bin/bash
echo "[hfaxd-wait] Waiting for spool to be ready..."
MAX_WAIT=30
WAITED=0
until [ -f /var/spool/hylafax/etc/config.ttyIAX0 ] && \
      [ -f /var/spool/hylafax/etc/hosts.hfaxd ]; do
  if [ $WAITED -ge $MAX_WAIT ]; then
    echo "[hfaxd-wait] ERROR: spool never ready after ${MAX_WAIT}s"
    exit 1
  fi
  echo "[hfaxd-wait] Not ready yet... (${WAITED}s)"
  sleep 2
  WAITED=$((WAITED + 2))
done
echo "[hfaxd-wait] Starting hfaxd on port 4559..."
# exec /usr/sbin/hfaxd -d -i 4559
exec /usr/sbin/hfaxd -d -i 4559 -o 49150

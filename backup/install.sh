#!/bin/sh
# Run as root, from a private staging folder with the SHA256 bearer digest.
set -eu
cd "$(dirname "$0")"
conf=/opt/gateway_nginx-public-V1/config/conf/http.d/remote_files-ds.conf
test -f "$conf"
test "$(id -u)" = 0
grep -Eq '^[0-9a-f]{64}$' auth.sha256
install -d -m 0700 /etc/fanpian-backup
if test -e /etc/fanpian-backup/auth.sha256; then
    cmp auth.sha256 /etc/fanpian-backup/auth.sha256
else
    install -m 0600 auth.sha256 /etc/fanpian-backup/auth.sha256
fi
install -D -m 0644 server.py /usr/local/lib/fanpian-backup/server.py
install -m 0644 fanpian-backup.service /etc/systemd/system/fanpian-backup.service
systemctl daemon-reload
systemctl enable fanpian-backup.service
systemctl restart fanpian-backup.service
sleep 1
systemctl is-active fanpian-backup.service
test "$(curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:18769/fanpian-api/v1/list/0)" = 401
if ! grep -q '/fanpian-api/v1/' "$conf"; then
    cp -p "$conf" /etc/fanpian-backup/gateway-before.conf
    python3 - "$conf" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
text = p.read_text()
marker = '    location / {'
assert text.count(marker) == 1
p.write_text(text.replace(marker,Path('location.conf').read_text()+'\n'+marker))
PY
    if ! docker exec gateway-nginx nginx -t || ! docker exec gateway-nginx nginx -s reload; then
        cp -p /etc/fanpian-backup/gateway-before.conf "$conf"
        exit 1
    fi
fi

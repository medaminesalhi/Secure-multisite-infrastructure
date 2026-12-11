#!/usr/bin/env bash
set -euo pipefail
umask 077
D=/var/backups/infra-final/k3s
mkdir -p "$D"
TMP=$(mktemp -d "$D/.tmp.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
base=/var/lib/rancher/k3s/server
# SQLite (single server) and embedded etcd supported; external DB requires its own backup.
if [[ -d "$base/db/etcd/member" ]]; then
  name="infra-final-$(date -u +%Y%m%dT%H%M%S)-$$"
  k3s etcd-snapshot save --name "$name" --etcd-snapshot-dir "$TMP" >&2
elif [[ -f "$base/db/state.db" ]]; then
  python3 - "$base/db/state.db" "$TMP/state.db" <<'PY'
import sqlite3,sys
with sqlite3.connect('file:'+sys.argv[1]+'?mode=ro', uri=True, timeout=60) as src, sqlite3.connect(sys.argv[2]) as dst:
    src.backup(dst)
    assert dst.execute('PRAGMA integrity_check').fetchone()==('ok',)
PY
else
  echo 'Datastore externe ou chemin personnalisé : sauvegarde manuelle requise.' >&2; exit 1
fi
cp "$base/token" "$TMP/server-token"
if [[ -d /etc/rancher/k3s ]]; then cp -a /etc/rancher/k3s "$TMP/config"; fi
k3s kubectl -n student-manager get deployment,service,ingress,configmap -o yaml > "$TMP/student-manager.yaml"
file="$D/$(date -u +%Y%m%dT%H%M%S)-$$.tar.gz"
tar -C "$TMP" -czf "$file" .
(cd "$D"; sha256sum "$(basename "$file")" > "$(basename "$file").sha256")
printf '%s\n' "$file"

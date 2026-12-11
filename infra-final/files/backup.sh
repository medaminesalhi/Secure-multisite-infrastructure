#!/usr/bin/env bash
set -euo pipefail
umask 077
DIR=/var/backups/infra-final/mysql
mkdir -p "$DIR"
exec 9>/run/lock/infra-final-backup.lock
flock -w 120 9
stamp=$(date -u +%Y%m%dT%H%M%S%N)
tmp=$(mktemp "$DIR/.dump.XXXXXX")
trap 'rm -f "$tmp"' EXIT
mysqldump --defaults-extra-file=/etc/infra-final/mysql.cnf --single-transaction --quick --no-tablespaces --set-gtid-purged=OFF --skip-lock-tables --hex-blob infrastructure_db | gzip -c > "$tmp"
gzip -t "$tmp"
file="$DIR/$stamp.sql.gz"
mv "$tmp" "$file"
(cd "$DIR"; sha256sum "$(basename "$file")" > "$(basename "$file").sha256")
# Retention limited to our own files, never the existing backup tree.
find "$DIR" -maxdepth 1 -type f \( -name '*.sql.gz' -o -name '*.sql.gz.sha256' \) -mtime +14 -delete
printf '%s\n' "$file"

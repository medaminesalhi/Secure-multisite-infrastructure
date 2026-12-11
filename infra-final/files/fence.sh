#!/usr/bin/env bash
set -euo pipefail
exec 9>/run/lock/infra-final-fence.lock
flock -w 10 9
state=$(systemctl is-active mysql.service || true)
if [[ "$state" != inactive && "$state" != failed ]]; then echo PRIMARY_NOT_CONFIRMED_DOWN; exit 1; fi
if pgrep -x mysqld >/dev/null; then echo PRIMARY_PROCESS_PRESENT; exit 1; fi
systemctl mask --now mysql.service >/dev/null
[[ $(systemctl is-enabled mysql.service 2>/dev/null || true) == masked ]]
! systemctl is-active --quiet mysql.service
! pgrep -x mysqld >/dev/null
echo FENCED

#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(realpath "$0")")/.."
mkdir -p .state
exec 9>.state/backup.lock
flock -n 9 || exit 0
# Local collection only. Fails safely if VMs are not running.
exec /usr/bin/bash ./finaliser-infra.sh A backup

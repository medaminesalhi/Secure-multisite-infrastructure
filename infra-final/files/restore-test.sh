#!/usr/bin/env bash
set -euo pipefail
umask 077
M=(mysql --defaults-extra-file=/etc/infra-final/mysql.cnf)
file=$1
[[ "$file" == /var/backups/infra-final/mysql/*.sql.gz && -f "$file" ]]
(cd "$(dirname "$file")"; sha256sum -c "$(basename "$file").sha256")
# No change to production schema, no replicated test transactions.
[[ $("${M[@]}" -NBe 'SELECT @@read_only,@@super_read_only') == $'0\t0' ]]
schema="infra_restore_test_$(date +%s)_$$"
"${M[@]}" -e "SET SESSION sql_log_bin=0; CREATE DATABASE \`$schema\`;"
trap '"${M[@]}" -e "SET SESSION sql_log_bin=0; DROP DATABASE \`$schema\`;"' EXIT
{ printf 'SET SESSION sql_log_bin=0;\n'; gzip -dc "$file"; } | "${M[@]}" "$schema"
"${M[@]}" -e "SELECT COUNT(*) AS restored_students FROM \`$schema\`.students;"
echo 'Restauration de test réussie, schéma temporaire supprimé à la sortie.'

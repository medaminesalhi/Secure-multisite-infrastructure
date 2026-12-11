#!/usr/bin/env bash
# Only a reachable A whose MySQL service is confirmed stopped can be fenced.
set -euo pipefail
umask 077
D=/var/lib/infra-final-failover
mkdir -p "$D"
exec 9>"$D/lock"
flock -n 9 || exit 0
M=(mysql --defaults-extra-file=/etc/infra-final/mysql.cnf -NB)
[[ ! -e "$D/attempted" ]] || exit 0
[[ $("${M[@]}" -e 'SELECT @@server_id,@@read_only,@@super_read_only,@@gtid_mode,@@log_bin') == $'2\t1\t1\tON\t1' ]] || exit 0
for i in 1 2 3; do
  if timeout 3 bash -c 'echo >/dev/tcp/10.0.2.8/3306' 2>/dev/null; then exit 0; fi
  sleep 2
done
# Refuse unknown / broken SQL channels or filters. IO failure itself is expected.
status=$("${M[@]}" -e 'SHOW REPLICA STATUS\G')
[[ $(grep -c 'Source_Host:' <<< "$status") == 1 ]]
grep -q 'Source_Host: 10.0.2.8$' <<< "$status"
grep -q 'Replica_SQL_Running: Yes$' <<< "$status"
grep -q 'Auto_Position: 1$' <<< "$status"
grep -q 'Last_SQL_Errno: 0$' <<< "$status"
# One attempt only; operator reviews failures before rearming.
date -u > "$D/attempted"
result=$(ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/infra-final/fence_known_hosts -o IdentitiesOnly=yes -i /etc/infra-final/fence_key infra-final-fence@10.0.2.8)
[[ "$result" == FENCED ]]
"${M[@]}" -e 'STOP REPLICA IO_THREAD;'
received=$("${M[@]}" -e "SELECT REPLACE(RECEIVED_TRANSACTION_SET,CHAR(10),'') FROM performance_schema.replication_connection_status WHERE CHANNEL_NAME=''")
[[ "$received" =~ ^[0-9a-fA-F:,-]*$ ]]
[[ $("${M[@]}" -e "SELECT WAIT_FOR_EXECUTED_GTID_SET('$received',60)") == 0 ]]
[[ $("${M[@]}" -e "SELECT COUNT(*) FROM performance_schema.replication_applier_status_by_worker WHERE LAST_ERROR_NUMBER <> 0") == 0 ]]
"${M[@]}" -e 'STOP REPLICA; SET PERSIST_ONLY skip_replica_start=ON; SET PERSIST super_read_only=OFF; SET PERSIST read_only=OFF;'
date -u > "$D/promoted"
echo 'B promu après fencing A. Réplication asynchrone : perte des transactions non reçues possible.'

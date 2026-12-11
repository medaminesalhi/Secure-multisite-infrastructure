#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
trap 'echo "[ERREUR] Ligne $LINENO — transmettre la sortie ; aucune modification WAN/IPsec ni promotion MySQL." >&2' ERR
cd "$(dirname "$(realpath "$0")")/.."
[[ -f run.sh && -f vault.yml && -f ../Vagrantfile && -f finaliser-infra.sh ]] || { echo 'Extraire finish dans infra-final existant.'; exit 2; }
[[ $EUID -ne 0 ]] || exit 2
pass="$HOME/.config/infra-final/vault.pass"
mkdir -p "$(dirname "$pass")" .state artifacts/A
chmod 700 "$(dirname "$pass")"
if [[ ! -s $pass ]]; then read -rsp 'Mot de passe Vault : ' pw; echo; printf '%s\n' "$pw" > "$pass"; unset pw; fi
chmod 600 "$pass"
ansible-vault view vault.yml --vault-password-file "$pass" >/dev/null
export ANSIBLE_VAULT_PASSWORD_FILE="$pass" ANSIBLE_CONFIG="$PWD/ansible.cfg"
# Respect the already-validated Vault wrapper, without overwriting vault.yml.
if grep -q -- '--ask-vault-pass' run.sh; then
  cp -n run.sh run.sh.before-finish
  sed -i 's|--ask-vault-pass|--vault-password-file "$HOME/.config/infra-final/vault.pass"|g' run.sh
fi
python3 tools/inventory.py A "$(dirname "$PWD")" "$PWD/.state"
monitoring(){
  local dir version file url secret bin hash temp
  dir="$PWD/artifacts/monitoring/exporter"; mkdir -p "$dir"
  version=0.17.2; file="mysqld_exporter-${version}.linux-amd64.tar.gz"
  url="https://github.com/prometheus/mysqld_exporter/releases/download/v${version}"
  (cd "$dir"; curl -fsSL --retry 3 "$url/$file" -o "$file"; curl -fsSL --retry 3 "$url/sha256sums.txt" -o sha256sums.txt; awk -v f="$file" '$2==f || $2=="*"f {print}' sha256sums.txt > selected.sha256; test "$(wc -l < selected.sha256)" -eq 1; sha256sum -c selected.sha256; tar -xzf "$file" "mysqld_exporter-${version}.linux-amd64/mysqld_exporter")
  secret="$HOME/.config/infra-final/exporter-vault.yml"
  if [[ ! -s $secret ]]; then
    temp=$(mktemp "$HOME/.config/infra-final/exporter.XXXXXX")
    openssl rand -hex 24 | tr -d '\n' | ansible-vault encrypt_string --vault-password-file "$pass" --stdin-name exporter_password > "$temp"
    mv "$temp" "$secret"
  fi
  bin="$dir/mysqld_exporter-${version}.linux-amd64/mysqld_exporter"
  hash=$(sha256sum "$bin" | cut -d' ' -f1)
  ./run.sh A mysql-exporter -e "@$secret" -e "exporter_binary=$bin" -e "exporter_sha256=$hash"
  ansible-playbook -i .state/inventory.json finish/local-monitoring.yml
}
backup_timer(){
  local p="$PWD" dir="$HOME/.config/systemd/user"
  mkdir -p "$dir"
  cat > "$dir/infra-site-a-backup.service" <<EOF
[Unit]
Description=Collecte des sauvegardes du site A hors VM
[Service]
Type=oneshot
WorkingDirectory=$p
ExecStart=/usr/bin/bash "$p/finish/backup-local.sh"
UMask=0077
TimeoutStartSec=1800
EOF
  cat > "$dir/infra-site-a-backup.timer" <<'EOF'
[Unit]
Description=Collecte quotidienne des sauvegardes site A
[Timer]
OnCalendar=*-*-* 03:30:00
Persistent=true
[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now infra-site-a-backup.timer
  systemctl --user list-timers infra-site-a-backup.timer --no-pager
}
verify(){
  (cd ..; vagrant ssh k3s-server -c 'sudo k3s kubectl -n monitoring get pods,servicemonitor,prometheusrule; sudo k3s kubectl -n student-manager rollout status deploy/student-manager --timeout=60s')
  (cd ..; vagrant ssh k3s-server -c 'curl -fsS --max-time 10 http://10.0.2.8:9104/metrics | grep "^mysql_up "')
  curl --noproxy '*' -fkSs --max-time 10 https://10.0.2.100/health/ready; echo
  systemctl is-active infra-final-routes.timer
  echo 'Site B volontairement non testé.'
}
case "${1:-all}" in
  all) monitoring; backup_timer; verify;;
  monitoring) monitoring;;
  backup) backup_timer;;
  verify) verify;;
  *) echo 'Usage : finish/finish-a.sh [all|monitoring|backup|verify]'; exit 2;;
esac

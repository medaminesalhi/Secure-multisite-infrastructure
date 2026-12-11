#!/usr/bin/env bash
# Run as normal user from infra-final (existing pack). No automatic promotion.
set -Eeuo pipefail
umask 077
trap 'echo "[ERREUR] Ligne $LINENO : arrêter ici et consulter la sortie. Aucun failover déclenché." >&2' ERR
site=${1:-A}; action=${2:-all}
[[ "$site" == A || "$site" == B ]] || { echo 'Usage: bash finaliser-infra.sh A|B [all|monitoring|backup|replica|verify]'; exit 2; }
[[ -f run.sh && -f vault.yml && -f ../Vagrantfile ]] || { echo 'Se placer dans infra-final avec vault.yml chiffré.'; exit 2; }
[[ $EUID -ne 0 ]] || { echo 'Ne pas lancer le script entier avec sudo.'; exit 2; }
mkdir -p "$HOME/.config/infra-final"; chmod 700 "$HOME/.config/infra-final"
pass="$HOME/.config/infra-final/vault.pass"
if [[ ! -s "$pass" ]]; then
  read -rsp 'Mot de passe Vault (0000) : ' p; echo
  printf '%s\n' "$p" > "$pass"; unset p
fi
chmod 600 "$pass"
ansible-vault view vault.yml --vault-password-file "$pass" >/dev/null
cp -n run.sh run.sh.before-finalisation
sed -i 's|--ask-vault-pass|--vault-password-file "$HOME/.config/infra-final/vault.pass"|g' run.sh
bash -n run.sh
export ANSIBLE_VAULT_PASSWORD_FILE="$pass"
export ANSIBLE_CONFIG="$PWD/ansible.cfg"
run(){ ./run.sh "$site" "$@"; }
backup(){
  run backup
  if [[ "$site" == A ]]; then
    run k3s-backup
    # SSH-based backup of the two existing load balancers. No config changes.
    local play
    play=$(mktemp "$PWD/.state/backup-lb.XXXXXX.yml")
    cat > "$play" <<'YAML'
- name: Sauvegarde des configurations HAProxy et Keepalived
  hosts: lb
  become: true
  gather_facts: false
  tasks:
    - ansible.builtin.tempfile:
        state: directory
        prefix: infra-final-lb-
      register: tmp
    - block:
        - ansible.builtin.command:
            argv: [tar, -czf, "{{ tmp.path }}/configs.tar.gz", -C, /etc, haproxy, keepalived]
        - ansible.builtin.fetch:
            src: "{{ tmp.path }}/configs.tar.gz"
            dest: "{{ artifact_dir }}/{{ inventory_hostname }}-configs-{{ now(utc=true,fmt='%Y%m%dT%H%M%S') }}.tar.gz"
            flat: true
      always:
        - ansible.builtin.file:
            path: "{{ tmp.path }}"
            state: absent
YAML
    if ! ansible-playbook -i .state/inventory.json "$play"; then rm -f "$play"; return 1; fi
    rm -f "$play"
    find artifacts/A -type f -exec chmod 600 {} +
  fi
}
monitoring(){
  [[ "$site" == A ]] || { echo 'Monitoring central uniquement sur A'; return 2; }
  if ! command -v helm >/dev/null; then
    local t h
    t=$(mktemp -d); h=helm-v3.22.1-linux-amd64.tar.gz
    (cd "$t"; curl -fsSL --retry 3 "https://get.helm.sh/$h" -o "$h"; curl -fsSL --retry 3 "https://get.helm.sh/$h.sha256sum" -o "$h.sha256sum"; sha256sum -c "$h.sha256sum"; tar -xzf "$h"; sudo install -m 755 linux-amd64/helm /usr/local/bin/helm)
    rm -rf "$t"
  fi
  sudo systemctl start docker
  docker info >/dev/null || { echo 'Accès Docker indisponible : vérifier le groupe docker.'; return 1; }
  tools/prepare-monitoring.sh 94.5.0 --images
  run monitoring -e "chart_file=$PWD/artifacts/monitoring/kube-prometheus-stack-94.5.0.tgz" -e "image_archive=$PWD/artifacts/monitoring/monitoring-images.tar"
  local dir version filename url secret hash
  dir="$PWD/artifacts/monitoring/exporter"; mkdir -p "$dir"
  version=0.17.2; filename="mysqld_exporter-$version.linux-amd64.tar.gz"
  url="https://github.com/prometheus/mysqld_exporter/releases/download/v$version"
  (cd "$dir"; curl -fsSL --retry 3 "$url/$filename" -o "$filename"; curl -fsSL --retry 3 "$url/sha256sums.txt" -o sha256sums.txt; grep -E "[[:space:]]+\\*?${filename//./\\.}$" sha256sums.txt > selected.sha256; sha256sum -c selected.sha256; tar -xzf "$filename" "mysqld_exporter-$version.linux-amd64/mysqld_exporter")
  secret="$HOME/.config/infra-final/exporter-vault.yml"
  if [[ ! -s "$secret" ]]; then
    local tempsecret
    tempsecret=$(mktemp "$HOME/.config/infra-final/exporter.XXXXXX")
    openssl rand -hex 24 | tr -d '\n' | ansible-vault encrypt_string --vault-password-file "$pass" --stdin-name exporter_password > "$tempsecret"
    mv "$tempsecret" "$secret"
  fi
  chmod 600 "$secret"
  local binary="$dir/mysqld_exporter-$version.linux-amd64/mysqld_exporter"
  hash=$(sha256sum "$binary" | cut -d' ' -f1)
  run mysql-exporter -e "@$secret" -e "exporter_binary=$binary" -e "exporter_sha256=$hash"
  run scrape-config -e '{"mysql_scrape_targets":["10.0.2.8:9104"]}'
  (cd ..; vagrant ssh k3s-server -c 'sudo k3s kubectl -n monitoring get pods,svc -o wide')
}
replica(){
  [[ "$site" == B ]] || { echo 'Refus : A reste Primary'; return 2; }
  run protect
  run replica -e confirm_replica=B
  run state
}
case "$action" in
 all) run check; run state; if [[ "$site" == A ]]; then run routes -e confirm_routes=true --ask-become-pass; backup; monitoring; else replica; backup; fi; run verify ;;
 monitoring) monitoring ;;
 backup) backup ;;
 replica) replica ;;
 verify) run verify ;;
 *) echo 'Action inconnue'; exit 2;;
esac

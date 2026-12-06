#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .vagrant
config="$PWD/.vagrant/site-a-ssh-config"
: > "$config"
chmod 600 "$config"
for vm in mysql-server k3s-server k3s-agent haproxy-master haproxy-backup; do
  vagrant ssh-config "$vm" >> "$config"
done
export ANSIBLE_SSH_ARGS="-F $config -o ControlMaster=auto -o ControlPersist=60s"
case "${1:-}" in
  preflight) play=site-a-preflight;;
  database) play=site-a-database;;
  image) play=site-a-image;;
  app) play=site-a-app;;
  ha) play=site-a-ha;;
  deploy) play=site-a;;
  monitoring) play=site-a-monitoring;;
  backup) play=site-a-backup;;
  collect) play=site-a-collect;;
  k3s-backup) play=site-a-k3s-backup;;
  tls) play=site-a-ha; shift; set -- tls -e site_a_tls=true -e "site_a_tls_pem=$HOME/.local/share/site-a-pki/student.pem" "$@";;
  *) echo 'Usage: bash scripts/site-a.sh {preflight|database|image|app|ha|deploy|monitoring|backup|collect|k3s-backup|tls} [ansible flags]'; exit 2;;
esac
shift
cd ansible
ansible-playbook "playbooks/$play.yml" --ask-vault-pass "$@"

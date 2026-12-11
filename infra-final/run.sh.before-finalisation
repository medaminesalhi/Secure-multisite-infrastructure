#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(realpath "$0")")"
if [[ $# -lt 2 ]]; then echo 'Usage: ./run.sh A|B action [options Ansible]'; exit 2; fi
site=$1; action=$2; shift 2
[[ $site == A || $site == B ]] || exit 2
case "$action" in
  check|state|protect|grant|replica|freeze|promote|rejoin|backup|restore-test|monitoring|mysql-exporter|scrape-config|k3s-backup|failover-key|fence|failover|routes|verify|test-ha|test-pod|site-a) ;;
  *) echo 'Action inconnue'; exit 2;;
esac
command -v ansible-playbook >/dev/null || { echo 'Installer ansible-core (sudo apt install ansible)'; exit 1; }
root=${INFRA_PROJECT_ROOT:-$(dirname "$PWD")}
[[ -f "$root/Vagrantfile" ]] || { echo 'Placer infra-final dans le dossier contenant Vagrantfile'; exit 1; }
mkdir -p .state artifacts/"$site"
python3 tools/inventory.py "$site" "$root" "$PWD/.state"
export ANSIBLE_CONFIG="$PWD/ansible.cfg"
args=()
case "$action" in check|routes|monitoring|scrape-config|k3s-backup|verify|test-ha|test-pod|failover-key|fence) ;; *)
  [[ -f vault.yml ]] || { echo 'Créer vault.yml selon README'; exit 1; }
  grep -q '^\$ANSIBLE_VAULT;' vault.yml || { echo 'Chiffrer vault.yml avec ansible-vault encrypt vault.yml'; exit 1; }
  args+=(--vault-password-file "$HOME/.config/infra-final/vault.pass" -e "@${PWD}/vault.yml");;
esac
ansible-playbook -i .state/inventory.json "playbooks/$action.yml" "${args[@]}" "$@"

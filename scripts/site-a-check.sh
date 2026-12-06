#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
vagrant ssh k3s-server -c 'sudo k3s kubectl get nodes -o wide && sudo k3s kubectl -n student-manager get pods,svc,ingress -o wide && sudo k3s kubectl -n student-manager rollout status deployment/student-manager --timeout=60s && curl -fsS http://10.0.2.100/health/ready'
for vm in haproxy-master haproxy-backup; do
  vagrant ssh "$vm" -c 'systemctl is-active haproxy keepalived && ip -br -4 addr'
done

#!/usr/bin/env bash
# Run on Ubuntu host with Internet, Helm 3 and optionally Docker.
set -euo pipefail
umask 077
cd "$(dirname "$(realpath "$0")")/.."
version=${1:?Usage: tools/prepare-monitoring.sh CHART_VERSION [--images]}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
mkdir -p artifacts/monitoring
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
helm repo update prometheus-community
helm pull prometheus-community/kube-prometheus-stack --version "$version" --destination artifacts/monitoring
chart="artifacts/monitoring/kube-prometheus-stack-$version.tgz"
(cd artifacts/monitoring; sha256sum "$(basename "$chart")" > "$(basename "$chart").sha256")
if [[ ${2:-} == --images ]]; then
  # Images in manifests plus operator-created Prometheus/Alertmanager/reloader images.
  helm template monitoring "$chart" -n monitoring -f templates/monitoring-values.yml > artifacts/monitoring/rendered.yml
  python3 tools/list-images.py artifacts/monitoring/rendered.yml > artifacts/monitoring/images.txt
  mapfile -t images < artifacts/monitoring/images.txt
  ((${#images[@]} > 0))
  for image in "${images[@]}"; do docker pull --platform linux/amd64 "$image"; done
  docker save -o artifacts/monitoring/monitoring-images.tar "${images[@]}"
fi
printf 'Chart: %s/%s\n' "$PWD" "$chart"

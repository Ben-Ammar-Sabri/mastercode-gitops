#!/bin/sh
# Prérequis du monitoring, à lancer une fois par cluster (depuis la racine du
# dépôt), AVANT `kubectl apply -f bootstrap/monitoring.yaml` :
#
#   monitoring/setup.sh
#
# Namespace `monitoring` + Secret `grafana-admin` (utilisateur admin, mot de
# passe aléatoire). Le mot de passe n'est ni affiché ni dans Git ; un Secret
# existant n'est pas modifié. Pour le lire :
#   kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
set -eu

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl -n monitoring get secret grafana-admin >/dev/null 2>&1; then
    kubectl -n monitoring create secret generic grafana-admin \
        --from-literal=admin-user=admin \
        --from-literal=admin-password="$(openssl rand -base64 24)"
fi

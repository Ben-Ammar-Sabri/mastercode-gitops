#!/bin/sh
# Donne à Argo CD l'accès en LECTURE à ce dépôt privé (une fois par cluster) :
#
#   bootstrap/repo-secret.sh <clé privée SSH>
#
# La clé publique correspondante est une « deploy key » du dépôt GitHub, en
# lecture seule. La clé privée ne vit que dans ce Secret (hors Git).
set -eu
KEY=${1:?usage: repo-secret.sh <clé privée SSH>}
kubectl -n argocd create secret generic repo-mastercode-gitops \
    --from-literal=type=git \
    --from-literal=url=git@github.com:Ben-Ammar-Sabri/mastercode-gitops.git \
    --from-file=sshPrivateKey="$KEY" \
    --dry-run=client -o yaml \
  | kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml \
  | kubectl apply -f -

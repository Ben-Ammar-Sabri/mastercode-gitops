#!/bin/sh
# Prérequis de l'environnement minikube, à lancer une fois par cluster
# (depuis la racine du dépôt), AVANT `kubectl apply -k k8s/overlays/minikube` :
#
#   k8s/overlays/minikube/setup.sh .env.k8s.local ~/.dockerhub-pull
#
# 1. Namespace + Secret `supabase` à partir du fichier de secrets (hors Git),
#    + Secret `dockerhub-pull` (identifiant Docker Hub LECTURE SEULE, fichier
#    `user:token`) : le cluster tire les images du repo privé.
# 2. Règle CoreDNS : supabase.mastercode.localhost -> contrôleur Ingress.
#    Le serveur Next.js (dans le pod) valide les sessions via l'URL publique
#    de Supabase, la même que le navigateur ; dans le cluster, ce nom doit
#    donc pointer vers l'Ingress. Sur EKS ce sera un vrai nom DNS.
set -eu
ENV_FILE=${1:?usage: setup.sh <fichier .env> <fichier user:token Docker Hub>}
PULL_FILE=${2:?usage: setup.sh <fichier .env> <fichier user:token Docker Hub>}

kubectl create namespace mastercode --dry-run=client -o yaml | kubectl apply -f -
kubectl -n mastercode create secret generic supabase \
    --from-env-file="$ENV_FILE" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n mastercode create secret docker-registry dockerhub-pull \
    --docker-server=https://index.docker.io/v1/ \
    --docker-username="$(cut -d: -f1 "$PULL_FILE")" \
    --docker-password="$(cut -d: -f2- "$PULL_FILE")" \
    --dry-run=client -o yaml | kubectl apply -f -

RULE='rewrite name exact supabase.mastercode.localhost ingress-nginx-controller.ingress-nginx.svc.cluster.local'
COREFILE=$(kubectl -n kube-system get configmap coredns -o jsonpath='{.data.Corefile}')
if ! printf '%s' "$COREFILE" | grep -qF "$RULE"; then
    NEW=$(printf '%s\n' "$COREFILE" | sed "s|^\(\s*\)ready$|\1ready\n\1$RULE|")
    kubectl -n kube-system create configmap coredns --from-literal=Corefile="$NEW" \
        --dry-run=client -o yaml | kubectl apply -f -
    kubectl -n kube-system rollout restart deployment coredns
    kubectl -n kube-system rollout status deployment coredns --timeout=120s
fi

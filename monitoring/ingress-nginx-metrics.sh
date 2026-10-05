#!/bin/sh
# Active les métriques HTTP du contrôleur ingress-nginx de l'addon minikube
# (option --enable-metrics, désactivée par défaut) : Prometheus les lit sur
# le port 10254 (Service et ServiceMonitor dans monitoring/manifests).
#
#   monitoring/ingress-nginx-metrics.sh
#
# L'addon n'est pas géré par Argo CD : à relancer après `minikube start` ou
# `minikube addons enable ingress`, qui réappliquent le manifest de l'addon.
# Ne fait rien si l'option est déjà là. Le contrôleur redémarre (1 copie) :
# coupure de quelques secondes des URL *.mastercode.localhost.
set -eu
ARG=--enable-metrics=true
if ! kubectl -n ingress-nginx get deployment ingress-nginx-controller \
        -o jsonpath='{.spec.template.spec.containers[0].args}' | grep -qF -- "$ARG"; then
    kubectl -n ingress-nginx patch deployment ingress-nginx-controller --type=json \
        -p "[{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/args/-\",\"value\":\"$ARG\"}]"
    kubectl -n ingress-nginx rollout status deployment ingress-nginx-controller --timeout=180s
fi

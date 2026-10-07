#!/bin/sh
# Démonte ce que Kubernetes a créé lui-même dans AWS, AVANT
# `./tf.sh platform destroy` (dépôt mastercode-infra). Depuis la racine du dépôt :
#
#   bootstrap/eks/session-down.sh
#
# L'ALB (créé par le contrôleur à partir des Ingress) et les volumes EBS
# (créés par le driver à partir des PVC) n'appartiennent pas au state
# Terraform : oubliés, ils restent facturés et bloquent la suppression du VPC.
# 1. Applications supprimées (plus de resynchronisation par Argo CD) ;
# 2. namespaces mastercode et monitoring + Ingress d'Argo CD supprimés : le
#    contrôleur supprime l'ALB, le driver supprime les volumes (et, en mode
#    domaine, external-dns supprime les enregistrements DNS) ;
# 3. vérification dans AWS : aucun ALB, aucun volume, aucun enregistrement
#    external-dns restant ;
# 4. clé de déploiement GitHub de la session supprimée.
set -eu
. "$(dirname "$0")/lib.sh"
write_kubeconfig

echo "== Applications, namespaces, Ingress"
kubectl -n argocd delete application mastercode monitoring --ignore-not-found
kubectl -n argocd delete ingress argocd-server --ignore-not-found
kubectl delete namespace mastercode monitoring --ignore-not-found --timeout=900s

echo "== Vérification AWS"
zone=$(aws route53 list-hosted-zones-by-name --dns-name "$DOMAIN" --max-items 1 \
    --query "HostedZones[?Name=='$DOMAIN.'] | [0].Id" --output text)
vpc=$(aws ec2 describe-vpcs --filters "Name=tag:Name,Values=$CLUSTER" --query 'Vpcs[0].VpcId' --output text)
i=0
while :; do
    albs=$(aws elbv2 describe-load-balancers --query "LoadBalancers[?VpcId=='$vpc'].LoadBalancerName" --output text)
    vols=$(aws ec2 describe-volumes --filters Name=tag-key,Values=ebs.csi.aws.com/cluster --query 'Volumes[].VolumeId' --output text)
    dns=
    if [ "$zone" != "None" ]; then   # mode domaine seulement
        dns=$(aws route53 list-resource-record-sets --hosted-zone-id "$zone" \
            --query "ResourceRecordSets[?Type=='A' || starts_with(Name, 'edns-')].Name" --output text)
    fi
    [ -z "$albs" ] && [ -z "$vols" ] && [ -z "$dns" ] && break
    i=$((i + 15)); [ "$i" -le 600 ] || { echo "encore présents : ALB [$albs] volumes [$vols] DNS [$dns]" >&2; exit 1; }
    sleep 15
done
echo "aucun ALB, volume EBS ni enregistrement DNS restant"

echo "== Clé de déploiement"
for id in $(gh repo deploy-key list --repo "$GITOPS_REPO" --json id,title \
        --jq ".[] | select(.title == \"$DEPLOY_KEY_TITLE\") | .id"); do
    gh repo deploy-key delete "$id" --repo "$GITOPS_REPO"
done

echo "Prêt pour : ./tf.sh platform destroy (dépôt mastercode-infra)"

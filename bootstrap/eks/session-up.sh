#!/bin/sh
# Met en place l'environnement EKS d'une session de démo, APRÈS
# `./tf.sh platform apply` (dépôt mastercode-infra). Depuis la racine du dépôt :
#
#   bootstrap/eks/session-up.sh <fichier .env> <fichier user:token Docker Hub>
#
# 1. kubeconfig de session (~/.kube/mastercode-eks.yaml) ;
# 2. Secrets hors Git : `supabase`, `dockerhub-pull`, `grafana-admin` ;
# 3. Argo CD + clé de déploiement GitHub LECTURE SEULE propre à la session
#    (supprimée par session-down.sh) ;
# 4. Applications : eks-addons (contrôleur d'ALB, stockage) d'abord, puis
#    mastercode et monitoring ;
# 5. Ingress d'Argo CD (port 8080 de l'ALB) et de Grafana (port 3000),
#    réservés à l'IP publique actuelle de cette machine (IP hors Git) ;
# 6. jeton d'API du compte Argo CD `jenkins` (lecture seule) rangé dans le
#    credential Jenkins `argocd-eks-jenkins-token` (pipeline, paramètre EKS) ;
# 7. affiche l'adresse de l'ALB (EKS_URL) et la commande du build Jenkins qui
#    construit l'app pour cette adresse et la déploie.
set -eu
ENV_FILE=${1:?usage: session-up.sh <fichier .env> <fichier user:token Docker Hub>}
PULL_FILE=${2:?usage: session-up.sh <fichier .env> <fichier user:token Docker Hub>}
. "$(dirname "$0")/lib.sh"

echo "== kubeconfig, nœuds"
write_kubeconfig
kubectl wait --for=condition=Ready nodes --all --timeout=600s

echo "== Secrets"
kubectl create namespace mastercode --dry-run=client -o yaml | kubectl apply -f -
kubectl -n mastercode create secret generic supabase \
    --from-env-file="$ENV_FILE" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n mastercode create secret docker-registry dockerhub-pull \
    --docker-server=https://index.docker.io/v1/ \
    --docker-username="$(cut -d: -f1 "$PULL_FILE")" \
    --docker-password="$(cut -d: -f2- "$PULL_FILE")" \
    --dry-run=client -o yaml | kubectl apply -f -
monitoring/setup.sh

echo "== Argo CD"
kubectl apply -k bootstrap/eks/argocd --server-side --force-conflicts
kubectl -n argocd rollout status deployment/argocd-repo-server --timeout=300s
kubectl -n argocd rollout status deployment/argocd-server --timeout=300s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

echo "== Clé de déploiement (lecture seule)"
for id in $(gh repo deploy-key list --repo "$GITOPS_REPO" --json id,title \
        --jq ".[] | select(.title == \"$DEPLOY_KEY_TITLE\") | .id"); do
    gh repo deploy-key delete "$id" --repo "$GITOPS_REPO"
done
KEYDIR=$(mktemp -d)
trap 'rm -rf "$KEYDIR"' EXIT
ssh-keygen -q -t ed25519 -N '' -C "$DEPLOY_KEY_TITLE" -f "$KEYDIR/key"
gh repo deploy-key add "$KEYDIR/key.pub" --repo "$GITOPS_REPO" --title "$DEPLOY_KEY_TITLE"
bootstrap/repo-secret.sh "$KEYDIR/key"

echo "== Applications"
kubectl apply -f bootstrap/eks/addons.yaml
wait_app eks-addons 900
kubectl -n kube-system rollout status deployment/aws-load-balancer-controller --timeout=300s
kubectl apply -f bootstrap/eks/application.yaml -f bootstrap/eks/monitoring.yaml
wait_app monitoring 1800
wait_app mastercode 900

# Créés après les applications : un Ingress dont le Service n'existe pas
# encore bloquerait la construction de tout l'ALB (groupe commun).
echo "== Interfaces d'administration (IP actuelle seulement)"
MY_IP=$(curl -fsS https://checkip.amazonaws.com)
admin_ingress() { # <namespace> <nom> <port de l'ALB> <service> <port> <chemin de santé>
    kubectl apply -f - <<YAML
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: $2
  namespace: $1
  annotations:
    alb.ingress.kubernetes.io/listen-ports: '[{"HTTP": $3}]'
    alb.ingress.kubernetes.io/healthcheck-path: $6
    alb.ingress.kubernetes.io/conditions.$4: '[{"field": "source-ip", "sourceIpConfig": {"values": ["$MY_IP/32"]}}]'
spec:
  ingressClassName: alb
  rules:
    - http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: $4
                port:
                  number: $5
YAML
}
admin_ingress argocd argocd-server 8080 argocd-server 80 /healthz
admin_ingress monitoring grafana 3000 monitoring-grafana 80 /api/health

echo "== Adresse de l'ALB"
i=0
until ALB=$(kubectl -n mastercode get ingress app -o jsonpath='{.status.loadBalancer.ingress[0].hostname}') && [ -n "$ALB" ]; do
    i=$((i + 15)); [ "$i" -le 900 ] || { echo "délai dépassé : adresse de l'ALB" >&2; exit 1; }
    sleep 15
done
echo "$ALB"

# Attend l'ALB (création, DNS public) et Argo CD derrière lui.
echo "== Jeton Argo CD du pipeline"
ARGOCD="http://$ALB:8080"
i=0
until curl -fsS -o /dev/null "$ARGOCD/healthz" 2>/dev/null; do
    i=$((i + 15)); [ "$i" -le 1200 ] || { echo "délai dépassé : $ARGOCD" >&2; exit 1; }
    sleep 15
done
ADMIN_PW=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)
SESSION=$(jq -n --arg p "$ADMIN_PW" '{username: "admin", password: $p}' \
    | curl -fsS -H 'Content-Type: application/json' -d @- "$ARGOCD/api/v1/session" | jq -r .token)
TOKEN=$(curl -fsS -X POST -H 'Content-Type: application/json' -H "Authorization: Bearer $SESSION" \
    -d '{}' "$ARGOCD/api/v1/account/jenkins/token" | jq -r .token)
docker cp "$HOME/.jenkins-auth" jenkins-master:/tmp/auth
docker exec -u root jenkins-master sh -c 'chown jenkins /tmp/auth && chmod 600 /tmp/auth'
docker exec jenkins-master sh -c 'test -s /tmp/cli.jar || curl -so /tmp/cli.jar http://localhost:8080/jnlpJars/jenkins-cli.jar'
jcli() { docker exec -i jenkins-master java -jar /tmp/cli.jar -s http://localhost:8080 -auth @/tmp/auth "$@"; }
jcli delete-credentials system::system::jenkins _ argocd-eks-jenkins-token 2>/dev/null || true
printf '<org.jenkinsci.plugins.plaincredentials.impl.StringCredentialsImpl>
  <scope>GLOBAL</scope>
  <id>argocd-eks-jenkins-token</id>
  <description>Argo CD EKS : compte jenkins (lecture seule), session du %s</description>
  <secret>%s</secret>
</org.jenkinsci.plugins.plaincredentials.impl.StringCredentialsImpl>\n' "$(date +%F)" "$TOKEN" \
    | jcli create-credentials-by-xml system::system::jenkins _
echo "credential Jenkins argocd-eks-jenkins-token mis à jour"

echo "== État"
kubectl -n argocd get applications
kubectl get ingress -A
cat <<MSG

EKS_URL=http://$ALB
  app        : http://$ALB/
  Argo CD    : http://$ALB:8080/   (ton IP seulement)
  Grafana    : http://$ALB:3000/   (ton IP seulement)
Prochaine étape : construire et déployer l'app pour cette adresse :
  jenkins-cli build mastercode-pipeline -s -v -p EKS=true -p EKS_URL=http://$ALB
MSG

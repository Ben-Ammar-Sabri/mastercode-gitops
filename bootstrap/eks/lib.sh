# Réglages et fonctions communs à session-up.sh et session-down.sh (sourcé).
# kubectl local ; AWS CLI en conteneur (profil `mastercode`, ~/.aws en
# lecture seule). Le kubeconfig de la session est séparé de celui de minikube.

CLUSTER=mastercode
REGION=eu-west-3
PROFILE=mastercode
# Mode domaine seulement (stack dns/ appliquée) ; sans domaine, tout passe
# par l'adresse de l'ALB.
DOMAIN=demo.example.com
AWSCLI_IMAGE=amazon/aws-cli:2.37.9@sha256:92de75724b6a746951f0e8b915d86bbccd7cb55aff96cd0cb4f7017272160780
DEPLOY_KEY_TITLE=argocd-eks-session
GITOPS_REPO=Ben-Ammar-Sabri/mastercode-gitops
export KUBECONFIG="$HOME/.kube/mastercode-eks.yaml"

JQ_IMAGE=ghcr.io/jqlang/jq:1.8.1@sha256:4f34c6d23f4b1372ac789752cc955dc67c2ae177eb1b5860b75cdc5091ce6f91

jq() {
    docker run --rm -i "$JQ_IMAGE" "$@"
}

aws() {
    docker run --rm -u "$(id -u):$(id -g)" -e HOME=/aws -v "$HOME/.aws:/aws/.aws:ro" \
        "$AWSCLI_IMAGE" --profile "$PROFILE" --region "$REGION" "$@"
}

# Kubeconfig dont le jeton est fourni par `aws eks get-token`, lui aussi en
# conteneur (aucune clé copiée dans le fichier).
write_kubeconfig() {
    endpoint=$(aws eks describe-cluster --name "$CLUSTER" --query cluster.endpoint --output text)
    ca=$(aws eks describe-cluster --name "$CLUSTER" --query cluster.certificateAuthority.data --output text)
    mkdir -p "$(dirname "$KUBECONFIG")"
    umask 077
    cat > "$KUBECONFIG" <<KUBE
apiVersion: v1
kind: Config
clusters:
  - name: $CLUSTER
    cluster:
      server: $endpoint
      certificate-authority-data: $ca
users:
  - name: $CLUSTER
    user:
      exec:
        apiVersion: client.authentication.k8s.io/v1beta1
        interactiveMode: Never
        command: docker
        args: [run, --rm, -u, "$(id -u):$(id -g)", -e, HOME=/aws, -v, "$HOME/.aws:/aws/.aws:ro",
               $AWSCLI_IMAGE, --profile, $PROFILE, --region, $REGION,
               eks, get-token, --cluster-name, $CLUSTER, --output, json]
contexts:
  - name: $CLUSTER-eks
    context: { cluster: $CLUSTER, user: $CLUSTER }
current-context: $CLUSTER-eks
KUBE
}

# Attend qu'une Application Argo CD soit Synced/Healthy (délai en secondes).
wait_app() {
    i=0
    while [ "$(kubectl -n argocd get application "$1" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null)" != "Synced/Healthy" ]; do
        i=$((i + 10)); [ "$i" -le "$2" ] || { echo "délai dépassé : application $1" >&2; return 1; }
        sleep 10
    done
    echo "application $1 : Synced/Healthy"
}

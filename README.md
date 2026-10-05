# mastercode-gitops

Ce qui doit tourner dans Kubernetes pour [MasterCode](https://github.com/Ben-Ammar-Sabri/MasterCode).
**Argo CD** surveille ce dépôt et applique chaque commit de `main` au cluster.
Le code et le pipeline CI (Jenkins) sont dans le dépôt de l'application ;
Jenkins ne fait qu'écrire ici les nouvelles versions d'images.

```
k8s/base/                 app, Supabase (db, auth, rest, kong, migrate), NetworkPolicies
k8s/overlays/minikube/    environnement local (images, noms d'hôte, URL) + setup.sh
bootstrap/argocd/         installation d'Argo CD v3.5.3 (+ interface via l'Ingress)
bootstrap/application.yaml  Application Argo CD « mastercode »
bootstrap/monitoring.yaml   Application Argo CD « monitoring » (chart Helm kube-prometheus-stack)
monitoring/               réglages du monitoring (values.yaml), manifests/ (métriques
                          ingress-nginx, dashboards), setup.sh, ingress-nginx-metrics.sh
bootstrap/repo-secret.sh  accès d'Argo CD à ce dépôt (clé de déploiement, lecture seule)
```

## Mise en place d'un cluster (une fois)
```bash
k8s/overlays/minikube/setup.sh <.env.k8s.local> <fichier user:token Docker Hub lecture seule>
kubectl apply -k bootstrap/argocd --server-side --force-conflicts
bootstrap/repo-secret.sh <clé privée SSH de la deploy key>
kubectl apply -f bootstrap/application.yaml
monitoring/setup.sh
monitoring/ingress-nginx-metrics.sh   # à relancer après chaque `minikube start`
kubectl apply -f bootstrap/monitoring.yaml
```
Les secrets ne sont jamais dans ce dépôt.

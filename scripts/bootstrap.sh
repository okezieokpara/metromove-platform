#!/usr/bin/env bash
# Creates two kind clusters, installs ArgoCD on the primary and Kyverno on both,
# and registers the secondary with ArgoCD. Local only: creates no cloud resources.
set -euo pipefail
cd "$(dirname "$0")/.."

for c in lagoon aws; do
  kind get clusters | grep -qx "$c" || kind create cluster --config "clusters/kind-$c.yaml"
done

echo ">> ArgoCD on kind-lagoon"
kubectl --context kind-lagoon create namespace argocd --dry-run=client -o yaml | kubectl --context kind-lagoon apply -f -
# Server-side apply: the ApplicationSet CRD is too large for the client-side
# last-applied-configuration annotation (262144-byte limit).
kubectl --context kind-lagoon apply --server-side --force-conflicts -n argocd \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl --context kind-lagoon -n argocd rollout status deploy/argocd-server --timeout=300s

echo ">> Register kind-aws with ArgoCD (internal docker network address)"
AWS_SERVER="https://aws-control-plane:6443"
KCFG=$(kind get kubeconfig --name aws --internal)
CA=$(echo "$KCFG"   | awk '/certificate-authority-data/ {print $2}')
CERT=$(echo "$KCFG" | awk '/client-certificate-data/ {print $2}')
KEY=$(echo "$KCFG"  | awk '/client-key-data/ {print $2}')
cat <<EOF | kubectl --context kind-lagoon apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: cluster-aws
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: cluster
    metromove.io/provider: aws
    metromove.io/role: secondary
type: Opaque
stringData:
  name: aws
  server: ${AWS_SERVER}
  config: |
    {"tlsClientConfig": {"caData": "${CA}", "certData": "${CERT}", "keyData": "${KEY}"}}
EOF

echo ">> Label the in-cluster (lagoon) entry"
cat <<EOF | kubectl --context kind-lagoon apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: cluster-lagoon
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: cluster
    metromove.io/provider: lagoon
    metromove.io/role: primary
    metromove.io/active: "true"   # runs restricted workloads; see make failover
type: Opaque
stringData:
  name: lagoon
  server: https://kubernetes.default.svc
EOF

echo ">> Kyverno on both clusters"
helm repo add kyverno https://kyverno.github.io/kyverno/ >/dev/null 2>&1 || true
helm repo update kyverno >/dev/null   # only this repo, so unrelated local repos cannot break the run
# legacyPolicyCheck: the chart's pre-install Job scans for old kyverno.io policies.
# These clusters are new and our policies use policies.kyverno.io, so skip it; on a
# slow network its image pull also overruns the Job's 120 s deadline.
for c in lagoon aws; do
  # Clear a half-finished release left by an earlier failed run.
  if helm status kyverno -n kyverno --kube-context "kind-$c" >/dev/null 2>&1 &&
     ! helm status kyverno -n kyverno --kube-context "kind-$c" | grep -q 'STATUS: deployed'; then
    helm uninstall kyverno -n kyverno --kube-context "kind-$c" --wait || true
  fi
  helm upgrade --install kyverno kyverno/kyverno -n kyverno --create-namespace \
    --kube-context "kind-$c" \
    --set upgrade.legacyPolicyCheck.enabled=false \
    --wait --timeout 10m
done

echo ">> Preload the demo image into both clusters (slow ghcr.io pulls time out otherwise)"
IMAGE=ghcr.io/stefanprodan/podinfo:6.7.0
if docker pull -q "$IMAGE" >/dev/null; then
  for c in lagoon aws; do
    kind load docker-image "$IMAGE" --name "$c" || echo "   kind load failed on $c; nodes will pull it themselves"
  done
fi

echo "Done. Next: make sync"

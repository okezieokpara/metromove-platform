#!/usr/bin/env bash
# Failover and failback between Lagoon (primary) and AWS (secondary) via ArgoCD.
# Mirrors the Part 1 runbook: declare, promote the AWS replica, sync the
# aws-failover overlay (Kyverno checks the approval and ticket), switch traffic,
# then fail back. Everything is driven by labels on the ArgoCD cluster secrets.
#
#   scripts/failover.sh failover CHG-1234
#   scripts/failover.sh failback
#   scripts/failover.sh status
set -euo pipefail

CTX=kind-lagoon
NS=argocd
k() { kubectl --context "$CTX" -n "$NS" "$@"; }

status() {
  echo ">> Cluster secrets"
  k get secret -l argocd.argoproj.io/secret-type=cluster \
    -o custom-columns='NAME:.metadata.name,ROLE:.metadata.labels.metromove\.io/role,ACTIVE:.metadata.labels.metromove\.io/active,TICKET:.metadata.annotations.metromove\.io/failover-ticket'
  echo ">> ArgoCD Applications"
  k get applications -o custom-columns='NAME:.metadata.name,PATH:.spec.source.path,SYNC:.status.sync.status,HEALTH:.status.health.status'
  for c in lagoon aws; do
    echo ">> kind-$c wallet"
    out=$(kubectl --context "kind-$c" -n wallet get deploy,pvc 2>/dev/null || true)
    if [[ -n "$out" ]]; then echo "$out"; else echo "   (none)"; fi
  done
}

wait_app() { # name
  for _ in $(seq 1 60); do
    k get application "$1" >/dev/null 2>&1 && return 0
    sleep 2
  done
  echo "Application $1 did not appear" >&2; return 1
}

failover() {
  local ticket="${1:-}"
  if [[ -z "$ticket" ]]; then
    echo "Refusing to fail over without a change ticket: make failover TICKET=CHG-1234" >&2
    exit 1
  fi
  echo "1. Declare: failover under ticket $ticket (incident lead decision, logged)."
  echo "2. Promote the AWS database replica (production: RDS promote; nothing to do locally)."
  echo "3. Mark AWS active and record the ticket on its ArgoCD cluster secret."
  k annotate secret cluster-aws --overwrite "metromove.io/failover-ticket=$ticket"
  k label secret cluster-aws --overwrite metromove.io/active=true
  echo "   ArgoCD now creates wallet-service-aws from overlays/aws-failover with the"
  echo "   ticket as an annotation. Kyverno on AWS admits it only because of that."
  wait_app wallet-service-aws
  echo "4. Stand down the primary copy (scaled to 0, PVC kept in Nigeria for failback)."
  k label secret cluster-lagoon --overwrite metromove.io/active=false
  echo "5. Switch traffic to AWS (production: Cloudflare pool change; nothing to do locally)."
  echo
  echo "Watch: make failover-status, or the ArgoCD UI (wallet-service-aws appears)."
}

failback() {
  echo "1. Primary is healthy again; copy changed data back from AWS (production step)."
  echo "2. Bring the primary copy back."
  k label secret cluster-lagoon --overwrite metromove.io/active=true
  sleep 5
  if kubectl --context kind-lagoon -n wallet get deploy wallet-service >/dev/null 2>&1; then
    kubectl --context kind-lagoon -n wallet rollout status deploy/wallet-service --timeout=180s \
      || echo "   wallet-service on Lagoon is not ready yet; check the ArgoCD UI."
  fi
  echo "3. Switch traffic back to Lagoon (production: Cloudflare pool change)."
  echo "4. Remove the AWS copy: ArgoCD deletes wallet-service-aws and prunes its workload and PVC."
  k label secret cluster-aws metromove.io/active- 2>/dev/null || true
  k annotate secret cluster-aws metromove.io/failover-ticket- 2>/dev/null || true
  echo
  echo "Watch: make failover-status, or the ArgoCD UI (wallet-service-aws disappears)."
}

case "${1:-}" in
  failover) failover "${2:-}" ;;
  failback) failback ;;
  status)   status ;;
  *) echo "usage: $0 failover <TICKET> | failback | status" >&2; exit 2 ;;
esac

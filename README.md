# metromove-platform

A small, runnable proof that one GitOps setup can run MetroMove across two providers while keeping restricted (wallet and payment) data in Nigeria.

Two local [kind](https://kind.sigs.k8s.io/) clusters stand in for the providers:

| Cluster | Stands in for | Role |
|---|---|---|
| `kind-lagoon` | Lagoon Cloud (Lagos) | primary, hosts ArgoCD |
| `kind-aws` | AWS | secondary |

## Prerequisites

1. `docker`
2. `kind`
3. `kubectl`
4. `kustomize`
5. `helm`
6. `kyverno` CLI
7. `argocd` CLI (optional)

## Run it

```bash
make up        # create both clusters, install ArgoCD and Kyverno, register clusters
make sync      # apply the ArgoCD project and ApplicationSets
make test      # policy unit tests + manifest validation (same as CI)
make evidence  # write an evidence bundle to ./evidence
make demo-deny # show the policy blocking wallet-service on the secondary (server-side dry run)
make failover TICKET=CHG-1234  # fail wallet-service over to AWS (see below)
make failback  # bring it back to Lagoon
make failover-status  # cluster labels, Applications, wallet on each cluster
make argocd-ui # print the ArgoCD admin password and open the UI on https://localhost:8080
make down      # delete both clusters
```

### Failover and failback demo

Which cluster runs the restricted `wallet-service` is set by labels on the ArgoCD cluster secrets on `kind-lagoon`, so the switch is a GitOps change that ArgoCD carries out and Kyverno checks. It follows the Part 1 runbook.

| Label or annotation on the cluster secret | Normal | Failed over |
|---|---|---|
| `cluster-lagoon` label `metromove.io/active` | `"true"` | `"false"` (wallet scaled to 0, PVC kept) |
| `cluster-aws` label `metromove.io/active` | absent | `"true"` |
| `cluster-aws` annotation `metromove.io/failover-ticket` | absent | the change ticket |

```bash
make failover TICKET=CHG-1234   # refuses to run without TICKET
make failover-status
make failback
```

`make failover` records the ticket on `cluster-aws` and labels it active. The `wallet-service` ApplicationSet then generates `wallet-service-aws` from `apps/wallet-service/overlays/aws-failover` and passes the ticket in as `metromove.io/failover-ticket` (ArgoCD `kustomize.commonAnnotations`). Kyverno on AWS admits the Deployment and PVC only because they carry the approval annotation and that ticket. Lagoon's copy is scaled to 0 and `sample-service-aws` scales to 3 replicas. The database promotion and the Cloudflare traffic switch are printed as steps; there is nothing to switch locally.

`make failback` scales Lagoon back up and waits for it, then removes the AWS label and ticket. ArgoCD deletes `wallet-service-aws`, and its resources finalizer prunes the AWS Deployment and PVC, so no restricted data stays on AWS.

What to watch:

- ArgoCD UI (`make argocd-ui`): `wallet-service-aws` appears with path `overlays/aws-failover`, then disappears on failback. `wallet-service-lagoon` shows replicas 0 while failed over.
- kubectl:

```bash
kubectl --context kind-lagoon -n argocd get applications -w
kubectl --context kind-aws -n wallet get deploy,pods,pvc -w
kubectl --context kind-aws -n wallet get deploy wallet-service -o jsonpath='{.spec.template.metadata.annotations}'
```

ApplicationSet changes apply with `make sync`. The manifests under `apps/` and `kyverno/` are read from GitHub `main`, so push before relying on changes there.

### ArgoCD login

The username is `admin`. ArgoCD generates the password at install and stores it in a secret on `kind-lagoon`; nothing is committed to this repo, and it changes each time the cluster is rebuilt. `make argocd-ui` prints it and starts the port-forward, or by hand:

```bash
kubectl --context kind-lagoon -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
kubectl --context kind-lagoon -n argocd port-forward svc/argocd-server 8080:443
```

Open `https://localhost:8080` and accept the self-signed certificate warning.

## Layout

```
clusters/          kind cluster configs
argocd/            AppProject and ApplicationSets (one setup, both clusters)
apps/
  sample-service/  base + overlays/{lagoon,aws}
  wallet-service/  restricted data example: base + overlays/{lagoon,aws-failover}
kyverno/           residency policy + per-cluster identity (overlays)
tests/             kyverno CLI tests (pass and fail cases)
scripts/           bootstrap, evidence
.github/workflows/ CI evidence job
infra/             optional IaC (not built)
```

## How residency is enforced

- Workloads and PVCs carrying wallet or payment data are labelled `metromove.io/data-class: restricted`.
- Each cluster has a `cluster-identity` ConfigMap (`role: primary` or `role: secondary`), set by the Kyverno overlay for that cluster.
- The `restrict-restricted-data-to-primary` ValidatingPolicy (Kyverno CEL) denies restricted workloads and storage on a `secondary` cluster unless they carry `metromove.io/approved-failover: "true"` and a `metromove.io/failover-ticket` reference.
- The policy also covers Deployments, StatefulSets and Jobs (and CronJobs) through autogen, reading the approval annotations from the pod template. PVCs use a sibling policy, `restrict-restricted-pvc-to-primary`, because autogen needs a Pod-only match.

## Mapping to Part 1 and Part 2

| Repo element | Part 1 section | Part 2 control |
|---|---|---|
| ApplicationSet across both clusters | 2. Kubernetes and delivery | 8.9 Configuration management, 8.32 Change management |
| Residency policy | 3. Data | 5.34 PII, 5.23 Cloud services |
| CI evidence job | | 8.15 Logging, 5.22 Supplier review (evidence) |
| aws-failover overlay | 4. Failover | 5.30 ICT readiness |

## Left out on purpose

- **Standby ArgoCD on the secondary.** Locally there is one ArgoCD, on `kind-lagoon`, managing both clusters. If the primary is lost, nothing manages the secondary. Part 1 adds a standby ArgoCD on EKS reading the same repo, scaled to zero and started by the failover runbook. Left out here to keep the demo to one control point.

## What I would do with more time
- Write the terraform to create the EKS cluster
- Local cluster setup with terraform using multipass

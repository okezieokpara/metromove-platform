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
make demo-deny # show the policy blocking wallet-service on the secondary
make down      # delete both clusters
```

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

- TODO

## What I would do with more time

- TODO

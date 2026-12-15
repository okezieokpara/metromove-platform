# Optional: IaC for Kubernetes on plain VMs

Not built (time cap). Sketch of what would go here:

- Terraform modules for Lagoon VMs across lagos-dc1 and lagos-dc2 (provider stubbed, no real resources)
- k3s or RKE2 install via cloud-init, 3 control-plane nodes split across both DCs
- Same module shape for the AWS side to keep the exit path cheap
- EKS cluster setup

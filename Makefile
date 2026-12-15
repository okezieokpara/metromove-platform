LAGOON := kind-lagoon
AWS    := kind-aws

.PHONY: up sync test evidence demo-deny failover failback failover-status down render argocd-ui
up:
	./scripts/bootstrap.sh

sync:
	kubectl --context $(LAGOON) apply -f argocd/project.yaml
	kubectl --context $(LAGOON) apply -f argocd/applicationsets/

render:
	mkdir -p rendered
	for o in apps/*/overlays/*; do \
	  name=$$(echo $$o | sed 's#apps/##; s#/overlays/#-#'); \
	  kustomize build $$o > rendered/$$name.yaml; \
	done

test: render
	kyverno test tests
	kubeconform -strict -ignore-missing-schemas -summary rendered/*.yaml

evidence:
	./scripts/evidence.sh

demo-deny:
	@echo "Applying wallet-service base (no failover approval) to the secondary. Expect a deny:"
	@kubectl --context $(AWS) create namespace wallet --dry-run=client -o yaml | kubectl --context $(AWS) apply -f - >/dev/null
	-kustomize build apps/wallet-service/base | kubectl --context $(AWS) apply --dry-run=server -f -

# Failover runbook (Part 1, section 4). TICKET is required.
failover:
	@./scripts/failover.sh failover "$(TICKET)"

failback:
	@./scripts/failover.sh failback

failover-status:
	@./scripts/failover.sh status

argocd-ui:
	@echo "ArgoCD: https://localhost:8080  user: admin  password:"
	@kubectl --context $(LAGOON) -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
	kubectl --context $(LAGOON) -n argocd port-forward svc/argocd-server 8080:443

down:
	kind delete cluster --name lagoon
	kind delete cluster --name aws

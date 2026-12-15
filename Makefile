LAGOON := kind-lagoon
AWS    := kind-aws

.PHONY: up sync test evidence demo-deny down render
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
	-kustomize build apps/wallet-service/base | kubectl --context $(AWS) apply -f -

down:
	kind delete cluster --name lagoon
	kind delete cluster --name aws

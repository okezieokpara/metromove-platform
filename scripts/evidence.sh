#!/usr/bin/env bash
# Produces an auditor-friendly evidence bundle for the current commit.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="evidence/$(date -u +%Y%m%dT%H%M%SZ)-$(git rev-parse --short HEAD 2>/dev/null || echo nogit)"
mkdir -p "$OUT"

make render >/dev/null

{
  echo "# Compliance evidence"
  echo
  echo "- Commit: $(git rev-parse HEAD 2>/dev/null || echo n/a)"
  echo "- Generated (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "- Kyverno CLI: $(kyverno version 2>/dev/null | head -1 || echo n/a)"
  echo "- Controls: A.8.9, A.8.32, A.5.34, A.5.23"
  echo
  echo "## Policy file hashes"
  echo '```'
  sha256sum kyverno/base/*.yaml
  echo '```'
} > "$OUT/summary.md"

kyverno test tests --detailed-results > "$OUT/policy-tests.txt" 2>&1 \
  && echo "- Policy tests: PASS" >> "$OUT/summary.md" \
  || { echo "- Policy tests: FAIL" >> "$OUT/summary.md"; FAILED=1; }

kubeconform -strict -ignore-missing-schemas -output json rendered/*.yaml > "$OUT/manifest-validation.json" \
  && echo "- Manifest validation: PASS" >> "$OUT/summary.md" \
  || { echo "- Manifest validation: FAIL" >> "$OUT/summary.md"; FAILED=1; }

# Run the residency policy against what would deploy to the secondary.
kyverno apply kyverno/base/restrict-restricted-data.yaml \
  --resource rendered/sample-service-aws.yaml \
  --resource rendered/wallet-service-aws-failover.yaml \
  --context-file tests/context-secondary.yaml \
  > "$OUT/secondary-residency-check.txt" 2>&1 || FAILED=1

echo "Evidence written to $OUT"
exit "${FAILED:-0}"
